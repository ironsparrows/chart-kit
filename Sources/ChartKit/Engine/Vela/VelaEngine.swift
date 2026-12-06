import ChartKitCore
import Foundation
import OSLog
import WebKit

/// Runs Vela in a locked-down web view and answers its data requests from the app's sources.
///
/// One web view serves the engine's whole life: `stop` and a later `start` reload the page in it.
final class VelaEngine: ChartEngine {
    static let name = "vela"
    /// The version of the bundled Vela.
    static let version: String = {
        guard let url = Bundle.module.url(forResource: "VERSION", withExtension: nil, subdirectory: "Resources"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "unknown" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    var name: String { Self.name }
    var platformView: PlatformView { host.webView }
    let events: AsyncStream<EngineEvent>

    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let host: WebViewHost
    private let logger = Logger(subsystem: "ChartKit", category: "vela")
    private var sources: [any MarketDataSource] = []
    private var openURL: (@MainActor @Sendable (URL) -> Void)?
    /// Whether page messages are handled; a stopped engine drops them.
    private var isRunning = false

    init() {
        (events, continuation) = AsyncStream.makeStream()
        weak var engine: VelaEngine?
        host = WebViewHost(
            onMessage: { await engine?.receive($0) },
            onOpenURL: { engine?.openURL?($0) },
            onTerminate: { engine?.webContentTerminated() })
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
        host.webView.stopLoading()
    }

    // MARK: - While it runs

    func perform(_ command: EngineCommand) async throws(ChartError) -> EngineReply {
        switch command {
        case .setMarket(let symbol, let timeframe, let force):
            _ = try await host.call(.perform, json: VelaBridge.setMarketJSON(routed(symbol), timeframe, force: force))
            return .none
        default:
            throw ChartError(code: .unsupported, message: "The Vela engine does not run \(command).")
        }
    }

    /// Sends batches of live bars to the page, each to the subscription with its `id`.
    func push(_ batches: [(id: Int, bars: [Bar])]) async throws(ChartError) {
        _ = try await host.call(.push, json: VelaBridge.pushJSON(batches))
    }

    // MARK: - Page messages

    /// Answers a data request with its reply, or folds an event into `events`. Malformed messages are logged
    /// and dropped.
    private func receive(_ json: String) async -> String? {
        guard isRunning else { return nil }
        let message: VelaBridge.Inbound
        do {
            message = try VelaBridge.decodeInbound(json)
        } catch {
            logger.error("Dropped a page message: \(String(describing: error), privacy: .public)")
            return nil
        }
        switch message {
        case .bars(let request): return await barsReply(for: request)
        case .symbols(let name): return await symbolsReply(from: name)
        case .symbolInfo(let symbol): return await symbolInfoReply(for: symbol)
        case .subscribe, .unsubscribe: return nil
        case .loadStarted: continuation.yield(.loading)
        case .loadEnded(let barCount): continuation.yield(.loaded(barCount: barCount))
        case .ready: continuation.yield(.ready)
        case .marketChanged(let symbol, let timeframe): continuation.yield(.marketChanged(symbol, timeframe))
        case .seriesStyleChanged(let style): continuation.yield(.seriesStyleChanged(style))
        case .visibleRangeChanged(let range): continuation.yield(.visibleRangeChanged(range))
        case .crosshair(let crosshair): continuation.yield(.crosshair(crosshair))
        case .tap(let tap): continuation.yield(.tap(tap))
        case .scriptError(let text): logger.error("Chart script error: \(text, privacy: .public)")
        }
        return nil
    }

    /// Fetches history off the main actor. A thrown error goes to `events`; an unavailable timeframe does not.
    private func barsReply(for request: BarRequest) async -> String {
        guard let source = source(named: request.symbol.source) else { return unknownSource(request.symbol.source) }
        let (reply, failure) = await Self.reply { VelaBridge.encodeBars(try await source.bars(for: request)) }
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
        let (reply, failure) = await Self.reply { VelaBridge.symbolsJSON(try await source.symbols()) }
        if let failure { logger.error("\(source.name, privacy: .public) symbols failed: \(String(describing: failure))") }
        return reply
    }

    private func symbolInfoReply(for symbol: Symbol) async -> String {
        guard let source = source(named: symbol.source) else { return unknownSource(symbol.source) }
        let (reply, failure) = await Self.reply { VelaBridge.symbolInfoReplyJSON(try await source.symbolInfo(for: symbol)) }
        if let failure { logger.error("\(symbol, privacy: .public) info failed: \(String(describing: failure))") }
        return reply
    }

    /// Runs a source call and encodes its answer off the main actor. `MarketDataError.timeframeUnavailable`
    /// becomes Vela's unavailable reply; any other error becomes an error reply and is returned too.
    @concurrent
    private nonisolated static func reply(
        _ answer: @Sendable () async throws -> String
    ) async -> (reply: String, failure: (any Error)?) {
        do {
            return (try await answer(), nil)
        } catch MarketDataError.timeframeUnavailable(let finest, let suggested) {
            return (VelaBridge.unavailableJSON(finest: finest, suggested: suggested), nil)
        } catch {
            return (VelaBridge.errorJSON(error.localizedDescription), error)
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

    private func unknownSource(_ name: String?) -> String {
        VelaBridge.errorJSON("No data source is named \(name ?? "").")
    }

    private func webContentTerminated() {
        isRunning = false
        continuation.yield(.failed(ChartError(code: .webContentFailed, message: "The chart's web content process ended.")))
    }

    private static var isDebug: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}
