import Foundation
import OSLog
import WebKit

/// Runs Vela in a locked-down web view and answers its data requests from the app's sources.
///
/// One web view serves the engine's whole life: `stop` and a later `start` reload the page in it.
@MainActor
final class VelaEngine: ChartEngine {
    static let name = "vela"
    /// The version of the bundled Vela.
    static let version: String = {
        guard let url = Bundle.module.url(forResource: "VERSION", withExtension: nil, subdirectory: "Web"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "unknown" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    var name: String { Self.name }
    var platformView: PlatformView { host.webView }
    let events: AsyncStream<EngineEvent>
    /// The live streams the page subscribed to.
    let liveBars: LiveBars

    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let host: WebViewHost
    private let logger = Logger(subsystem: "ChartKit", category: "vela")
    private var sources: [any MarketDataSource] = []
    private var openURL: (@MainActor @Sendable (URL) -> Void)?
    /// Whether page messages are handled; a stopped engine drops them.
    private var isRunning = false
    /// Source calls answering page requests, cancelled when the engine stops.
    private var sourceCalls: [Int: Task<(reply: String, failure: (any Error)?), Never>] = [:]
    private var nextSourceCall = 0

    init() {
        (events, continuation) = AsyncStream.makeStream()
        weak var engine: VelaEngine?
        host = WebViewHost(
            onMessage: { message, reply in
                guard let engine else { return reply(nil) }
                engine.receive(message, reply: reply)
            },
            onOpenURL: { engine?.openURL?($0) },
            onTerminate: { engine?.webContentTerminated() })
        liveBars = LiveBars(push: { await engine?.pushLive($0) })
        engine = self
    }

    isolated deinit {
        host.teardown()
        continuation.finish()
    }

    // MARK: - Lifetime

    func start(_ setup: EngineSetup) async throws(ChartError) {
        sources = setup.sources
        openURL = setup.configuration.openURL
        do {
            try await host.load()
            // The page posts nothing before `chartkit.start`, so a late message from the previous page is dropped.
            isRunning = true
            var setup = setup
            setup.symbol = routed(setup.symbol)
            _ = try await host.call(.start, json: VelaBridge.startJSON(setup, debug: Self.isDebug))
        } catch {
            isRunning = false
            throw error
        }
    }

    func stop() {
        isRunning = false
        liveBars.cancelAll()
        for call in sourceCalls.values { call.cancel() }
        sourceCalls = [:]
        host.webView.stopLoading()
    }

    // MARK: - While it runs

    func perform(_ command: EngineCommand) async throws(ChartError) -> EngineReply {
        let reply = try await host.call(.perform, json: VelaBridge.performJSON(routed(command)))
        do {
            return try VelaBridge.decodeReply(reply, to: command)
        } catch {
            throw ChartError(code: .engine, message: "The chart's reply to \(command) is malformed: \(error)")
        }
    }

    /// Sends batches of live bars to the page, each to the subscription with its `id`.
    func push(_ batches: [(id: Int, bars: [Bar])]) async throws(ChartError) {
        _ = try await host.call(.push, json: VelaBridge.pushJSON(batches))
    }

    private func pushLive(_ batches: [(id: Int, bars: [Bar])]) async {
        guard isRunning else { return }
        do {
            try await push(batches)
        } catch {
            logger.error("Live bars did not reach the chart: \(error.message, privacy: .public)")
        }
    }

    // MARK: - Page messages

    /// Folds an event into `events` at once, so events keep the page's order, and replies `nil`. A data request
    /// is answered through `reply` once its source has, without holding up the messages after it. Malformed
    /// messages are logged and dropped.
    private func receive(_ json: String, reply: @escaping @MainActor (String?) -> Void) {
        guard isRunning else { return reply(nil) }
        let message: VelaBridge.Inbound
        do {
            message = try VelaBridge.decodeInbound(json)
        } catch {
            logger.error("Dropped a page message: \(String(describing: error), privacy: .public)")
            return reply(nil)
        }
        switch message {
        case .bars(let request):
            Task { reply(await barsReply(for: request)) }
            return
        case .symbols(let name):
            Task { reply(await symbolsReply(from: name)) }
            return
        case .symbolInfo(let symbol):
            Task { reply(await symbolInfoReply(for: symbol)) }
            return
        case .subscribe(let id, let symbol, let timeframe): subscribe(id: id, symbol: symbol, timeframe: timeframe)
        case .unsubscribe(let id): liveBars.unsubscribe(id: id)
        case .loadStarted: continuation.yield(.loading)
        case .loadEnded(let barCount): continuation.yield(.loaded(barCount: barCount))
        case .ready: continuation.yield(.ready)
        case .marketChanged(let symbol, let timeframe): continuation.yield(.marketChanged(symbol, timeframe))
        case .seriesStyleChanged(let style): continuation.yield(.seriesStyleChanged(style))
        case .visibleRangeChanged(let range): continuation.yield(.visibleRangeChanged(range))
        case .crosshair(let crosshair): continuation.yield(.crosshair(crosshair))
        case .tap(let tap): continuation.yield(.tap(tap))
        case .indicatorsChanged(let list): continuation.yield(.indicatorsChanged(list))
        case .drawingsChanged(let list): continuation.yield(.drawingsChanged(list))
        case .panesChanged(let list): continuation.yield(.panesChanged(list))
        case .drawingToolChanged(let tool): continuation.yield(.drawingToolChanged(tool))
        case .scriptError(let text): logger.error("Chart script error: \(text, privacy: .public)")
        }
        reply(nil)
    }

    /// Fetches history off the main actor. A thrown error goes to `events`; an unavailable timeframe does not.
    private func barsReply(for request: BarRequest) async -> String {
        guard let source = source(named: request.symbol.source) else { return unknownSource(request.symbol.source) }
        let (reply, failure) = await answer { VelaBridge.encodeBars(try await source.bars(for: request)) }
        if let failure, isRunning {
            continuation.yield(
                .dataSourceFailed(
                    DataSourceFailure(
                        source: source.name, symbol: request.symbol, timeframe: request.timeframe, error: failure)))
        }
        return reply
    }

    private func symbolsReply(from name: String) async -> String {
        guard let source = source(named: name) else { return unknownSource(name) }
        let (reply, failure) = await answer { VelaBridge.symbolsJSON(try await source.symbols()) }
        if let failure { logger.error("\(source.name, privacy: .public) symbols failed: \(String(describing: failure))") }
        return reply
    }

    private func symbolInfoReply(for symbol: Symbol) async -> String {
        guard let source = source(named: symbol.source) else { return unknownSource(symbol.source) }
        let (reply, failure) = await answer { VelaBridge.symbolInfoReplyJSON(try await source.symbolInfo(for: symbol)) }
        if let failure { logger.error("\(symbol, privacy: .public) info failed: \(String(describing: failure))") }
        return reply
    }

    /// Runs a source call in a task that `stop` cancels, so a slow source cannot outlive the chart.
    private func answer(
        _ call: @escaping @Sendable () async throws -> String
    ) async -> (reply: String, failure: (any Error)?) {
        let id = nextSourceCall
        nextSourceCall += 1
        let task = Task { await Self.reply(call) }
        sourceCalls[id] = task
        defer { sourceCalls[id] = nil }
        return await task.value
    }

    /// Runs a source call and encodes its answer off the main actor. `MarketDataError.timeframeUnavailable`
    /// becomes Vela's unavailable reply; any other error becomes an error reply and is returned too, unless the
    /// call was cancelled.
    @concurrent
    private nonisolated static func reply(
        _ answer: @Sendable () async throws -> String
    ) async -> (reply: String, failure: (any Error)?) {
        do {
            return (try await answer(), nil)
        } catch MarketDataError.timeframeUnavailable(let finest, let suggested) {
            return (VelaBridge.unavailableJSON(finest: finest, suggested: suggested), nil)
        } catch {
            return (VelaBridge.errorJSON(error.localizedDescription), Task.isCancelled ? nil : error)
        }
    }

    // MARK: - Live bars

    private func subscribe(id: Int, symbol: Symbol, timeframe: Timeframe) {
        guard let source = source(named: symbol.source) else {
            logger.error("No data source is named \(symbol.source ?? "", privacy: .public); \(symbol) streams nothing.")
            return
        }
        liveBars.subscribe(id: id, source: source, symbol: symbol, timeframe: timeframe) { [weak self] error in
            guard let self, isRunning else { return }
            continuation.yield(
                .dataSourceFailed(DataSourceFailure(source: source.name, symbol: symbol, timeframe: timeframe, error: error)))
        }
    }

    // MARK: - Sources

    /// Source names match case-insensitively; a symbol without a source belongs to the first one.
    private func source(named name: String?) -> (any MarketDataSource)? {
        guard let name else { return sources.first }
        return sources.first { $0.name.uppercased() == name.uppercased() }
    }

    /// `symbol`, scoped to the first source when it names none, so Vela asks that source for it.
    private func routed(_ symbol: Symbol) -> Symbol {
        guard symbol.source == nil, let first = sources.first else { return symbol }
        return Symbol(symbol.ticker, source: first.name)
    }

    /// `command` with its market's symbol routed.
    private func routed(_ command: EngineCommand) -> EngineCommand {
        guard case .setMarket(let symbol, let timeframe, let force) = command else { return command }
        return .setMarket(routed(symbol), timeframe, force: force)
    }

    private func unknownSource(_ name: String?) -> String {
        VelaBridge.errorJSON("No data source is named \(name ?? "").")
    }

    private func webContentTerminated() {
        isRunning = false
        liveBars.cancelAll()
        continuation.yield(.failed(ChartError(code: .webContentFailed, message: "The chart's web content process ended.")))
    }

    #if DEBUG
    // MARK: - Debug

    /// The newest bar the chart holds, or `nil` before any has loaded.
    func debugLastBar() async throws -> Bar? {
        let reply = try await host.call(.perform, json: VelaBridge.debugLastBarJSON())
        return try VelaBridge.decodeDebugLastBar(reply ?? "")
    }
    #endif

    private static var isDebug: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}
