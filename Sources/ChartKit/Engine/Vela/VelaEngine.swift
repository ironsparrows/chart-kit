import Foundation
import OSLog
import WebKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Runs Vela in a locked-down web view and answers its data requests from the app's sources.
///
/// One web view serves the engine's whole life: `stop` and a later `start` reload the page in it. When the system
/// kills the web content process, the engine reloads the page and restores the last state the chart reported,
/// unless it already did so less than `restartSpacing` before.
@MainActor
final class VelaEngine: ChartEngine {
    nonisolated static let name = "vela"
    /// The version of the bundled Vela.
    nonisolated static let version: String = {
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
    /// The chart's state as the page last reported it, which a restart after the web content process dies
    /// restores.
    private(set) var lastState: ChartSnapshot?
    /// How long after an automatic restart a death of the web content process fails the chart instead of
    /// restarting it again, so a page that keeps crashing is not reloaded forever: 30 seconds. `ChartController`'s
    /// `reload()` recovers a chart that failed this way.
    var restartSpacing: Duration = .seconds(30)
    #if DEBUG
    /// The script errors the page reported.
    private(set) var debugScriptErrors: [String] = []
    /// The messages the engine dropped because the page of another start posted them.
    private(set) var debugStaleMessages: [VelaBridge.Inbound] = []
    #endif

    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let host: WebViewHost
    /// Where the chart's copied drawings go, as text.
    private let pasteboard: PlatformPasteboard
    /// The symbol icons the page may load.
    private let icons: IconCache
    private let logger = Logger(subsystem: "ChartKit", category: "vela")
    private var sources: [any MarketDataSource] = []
    private var openURL: (@MainActor @Sendable (URL) -> Void)?
    /// Where the engine is in its life.
    private var lifecycle = Lifecycle.stopped
    /// Whether page messages are handled; a stopped engine drops them.
    private var isRunning: Bool { lifecycle.session != nil }
    /// The id of the latest start, so a start that something overtook can tell. The start's page stamps it on every
    /// message as its session.
    private var latestStart = 0
    /// The markets whose history failed since the current load began: a load of one that ends without bars ends in
    /// no data.
    private var failedMarkets: Set<Market> = []
    /// Source calls answering page requests, cancelled when the engine stops.
    private var sourceCalls: [Int: Task<(reply: String, failure: (any Error)?), Never>] = [:]
    private var nextSourceCall = 0

    /// Creates an engine that copies drawings to `pasteboard` and serves symbol icons through `icons`, which by
    /// default keeps them in the app's own caches folder.
    init(
        pasteboard: PlatformPasteboard = .general, icons: IconCache = IconCache(directory: IconCache.defaultDirectory)
    ) {
        (events, continuation) = AsyncStream.makeStream()
        self.pasteboard = pasteboard
        self.icons = icons
        weak var engine: VelaEngine?
        host = WebViewHost(
            icons: icons,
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
        lifecycle.restart?.cancel()
        host.teardown()
        continuation.finish()
    }

    // MARK: - Lifetime

    @discardableResult
    func start(_ setup: EngineSetup) async throws(ChartError) -> Bool {
        sources = setup.sources
        openURL = setup.configuration.openURL
        var setup = setup
        setup.symbol = routed(setup.symbol)
        lastState = setup.snapshot
        lifecycle.restart?.cancel()
        latestStart += 1
        let id = latestStart
        lifecycle = .starting(id: id, pageLoaded: false, restart: nil)
        let restored = try await Self.launch(setup, start: id, restartedAt: nil, host: host) { [weak self] in self }
        // A restart after the web content process dies must not try a snapshot the chart could not apply.
        if !restored, lastState == setup.snapshot { lastState = nil }
        return restored
    }

    func stop() {
        lifecycle.restart?.cancel()
        lifecycle = .stopped
        cancelSourceWork()
        host.cancelLoad()
    }

    /// Ends the live streams and the source calls in flight.
    private func cancelSourceWork() {
        liveBars.cancelAll()
        for call in sourceCalls.values { call.cancel() }
        sourceCalls = [:]
    }

    /// Loads the page and starts the chart with `setup` as start `id`, and returns whether the page restored
    /// `setup.snapshot`. Holds the engine only between steps, so releasing it during a restart frees it.
    ///
    /// Throws when the start fails, or when a stop, a later start or the end of the web content process overtook
    /// it; the end of the web content process throws `ChartError.Code.webContentFailed`.
    private static func launch(
        _ setup: EngineSetup, start id: Int, restartedAt: ContinuousClock.Instant?, host: WebViewHost,
        engine: () -> VelaEngine?
    ) async throws(ChartError) -> Bool {
        do {
            try await host.load()
            try current(engine()).pageLoaded(start: id)
            let reply = try await host.call(.start, json: VelaBridge.startJSON(setup, session: id, debug: isDebug))
            let restored = try restored(by: reply)
            try current(engine()).show(setup, start: id, restartedAt: restartedAt)
            return restored
        } catch {
            throw engine()?.failStart(id, with: error) ?? error
        }
    }

    /// Whether the page restored its snapshot, read from its `reply` to `chartkit.start`.
    private static func restored(by reply: String?) throws(ChartError) -> Bool {
        do {
            return try VelaBridge.decodeStartReply(reply)
        } catch {
            throw ChartError(code: .engine, message: "The chart's reply to its start is malformed: \(error)")
        }
    }

    private static func current(_ engine: VelaEngine?) throws(ChartError) -> VelaEngine {
        guard let engine else { throw ChartError(code: .notStarted, message: "The chart was released.") }
        return engine
    }

    /// Lets start `id` handle page messages now that its page has loaded. Its page stamps them with `id`, so a
    /// message from a page an earlier start loaded is dropped.
    private func pageLoaded(start id: Int) throws(ChartError) {
        guard case .starting(id, false, let restart) = lifecycle else { throw overtaken }
        lifecycle = .starting(id: id, pageLoaded: true, restart: restart)
    }

    /// Puts the chart that start `id` began on show.
    private func show(_ setup: EngineSetup, start id: Int, restartedAt: ContinuousClock.Instant?) throws(ChartError) {
        guard case .starting(id, true, _) = lifecycle else { throw overtaken }
        lifecycle = .shown(ShownChart(start: id, setup: setup, restartedAt: restartedAt))
    }

    private var overtaken: ChartError {
        ChartError(code: .notStarted, message: "The chart stopped or started again before it was shown.")
    }

    /// Ends start `id`, which failed with `error`, and returns the failure to report: the end of the web content
    /// process when that overtook the start, else `error`.
    private func failStart(_ id: Int, with error: ChartError) -> ChartError {
        switch lifecycle {
        case .starting(id, _, _):
            lifecycle = .stopped
            return error
        case .ended:
            return ChartError(code: .webContentFailed, message: "The chart's web content process ended.")
        case .stopped, .starting, .shown:
            return error
        }
    }

    /// Restarts the chart on show, unless it was itself restarted less than `restartSpacing` ago; then the chart
    /// fails. A death while the chart starts fails that start, which a restart reports.
    private func webContentTerminated() {
        cancelSourceWork()
        switch lifecycle {
        case .stopped, .ended:
            return
        case .starting(_, _, let restart):
            lifecycle = .ended(restart: restart)
        case .shown(let shown):
            if let restartedAt = shown.restartedAt, ContinuousClock.now - restartedAt < restartSpacing {
                lifecycle = .ended(restart: nil)
                continuation.yield(
                    .failed(
                        ChartError(
                            code: .webContentFailed,
                            message: "The chart's web content process ended again soon after a restart.")))
            } else {
                restart(shown.setup)
            }
        }
    }

    /// Reloads the page and restores the chart's last state. Reports `.loading`, then the restored chart's own
    /// events, or one `.failed` when the restart fails.
    private func restart(_ setup: EngineSetup) {
        var setup = setup
        setup.snapshot = lastState
        latestStart += 1
        let id = latestStart
        let restartedAt = ContinuousClock.now
        let engine = { [weak self] in self }
        continuation.yield(.loading)
        let task = Task { [host, continuation] in
            do throws(ChartError) {
                _ = try await Self.launch(setup, start: id, restartedAt: restartedAt, host: host, engine: engine)
            } catch {
                guard !Task.isCancelled else { return }
                continuation.yield(.failed(error))
            }
        }
        lifecycle = .starting(id: id, pageLoaded: false, restart: task)
    }

    // MARK: - While it runs

    /// Runs `command` once a restart in progress has finished, so it reaches the restored chart. Throws
    /// `ChartError.Code.notStarted` while no chart is on show.
    func perform(_ command: EngineCommand) async throws(ChartError) -> EngineReply {
        while let restart = lifecycle.restartUnderWay { await restart.value }
        guard case .shown = lifecycle else { throw ChartError(code: .notStarted, message: "The chart is not on show.") }
        let reply = try await host.call(.perform, json: VelaBridge.performJSON(routed(command)))
        if case .setTheme(let theme) = command, case .shown(var shown) = lifecycle {
            shown.setup.theme = theme
            lifecycle = .shown(shown)
        }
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

    /// Handles a message from the current start's page. Malformed messages, and messages from a page an earlier start
    /// loaded, which can outlive it and keep posting, are dropped with a `nil` reply.
    private func receive(_ json: String, reply: @escaping @MainActor (String?) -> Void) {
        guard let current = lifecycle.session else { return reply(nil) }
        let message: (session: Int?, inbound: VelaBridge.Inbound)
        do {
            message = try VelaBridge.decodeInbound(json)
        } catch {
            logger.error("Dropped a page message: \(String(describing: error), privacy: .public)")
            return reply(nil)
        }
        guard message.session == current else {
            #if DEBUG
            debugStaleMessages.append(message.inbound)
            #endif
            return reply(nil)
        }
        handle(message.inbound, in: current, reply: reply)
    }

    /// Folds an event into `events` at once, so events keep the page's order, and replies `nil`. A data request
    /// is answered through `reply` once its source has, without holding up the messages after it.
    private func handle(
        _ message: VelaBridge.Inbound, in session: Int, reply: @escaping @MainActor (String?) -> Void
    ) {
        switch message {
        case .bars(let request): return respond(reply, in: session) { await self.barsReply(for: request, in: session) }
        case .symbols(let name): return respond(reply, in: session) { await self.symbolsReply(from: name) }
        case .symbolInfo(let symbol): return respond(reply, in: session) { await self.symbolInfoReply(for: symbol) }
        case .subscribe(let id, let symbol, let timeframe): subscribe(id: id, symbol: symbol, timeframe: timeframe)
        case .unsubscribe(let id): liveBars.unsubscribe(id: id)
        case .loadStarted:
            failedMarkets = []
            continuation.yield(.loading)
        case .loadEnded(let symbol, let timeframe, let barCount):
            loadEnded(Market(symbol, timeframe), barCount: barCount)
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
        case .scriptError(let text):
            logger.error("Chart script error: \(text, privacy: .public)")
            #if DEBUG
            debugScriptErrors.append(text)
            #endif
        case .stateChanged(let snapshot):
            lastState = snapshot
            continuation.yield(.stateChanged)
        case .share(let png, let symbol, let timeframe):
            guard let image = VelaBridge.image(png: png) else {
                logger.error("The chart's screenshot is not a PNG.")
                break
            }
            continuation.yield(
                .share(ChartShareItem(image: image, suggestedName: "\(symbol.ticker) \(timeframe.abbreviation)")))
        case .readClipboard: return reply(VelaBridge.clipboardJSON(pasteboard.chartDrawings))
        case .writeClipboard(let text): pasteboard.chartDrawings = text
        }
        reply(nil)
    }

    /// Replies to a data request of `session` from a task of its own. A task that begins after that session ended
    /// replies `nil` without asking the source, so `stop` and a new start leave no source call behind.
    private func respond(
        _ reply: @escaping @MainActor (String?) -> Void, in session: Int,
        with answer: @escaping @MainActor () async -> String
    ) {
        Task {
            guard lifecycle.session == session else { return reply(nil) }
            reply(await answer())
        }
    }

    /// Fetches history off the main actor. A thrown error goes to `events` while `session` lasts; an unavailable
    /// timeframe does not.
    private func barsReply(for request: BarRequest, in session: Int) async -> String {
        guard let source = source(named: request.symbol.source) else { return unknownSource(request.symbol.source) }
        let (reply, failure) = await answer { VelaBridge.encodeBars(try await source.bars(for: request)) }
        if let failure, lifecycle.session == session {
            reportHistoryFailure(
                DataSourceFailure(
                    source: source.name, symbol: request.symbol, timeframe: request.timeframe, error: failure))
        }
        return reply
    }

    /// Reports that a market's history could not be had, and keeps the market so that a load of it that ends
    /// without bars ends in no data.
    private func reportHistoryFailure(_ failure: DataSourceFailure) {
        failedMarkets.insert(Market(failure.symbol, failure.timeframe))
        continuation.yield(.dataSourceFailed(failure))
    }

    /// Reports the end of a load of `market`. A load that painted no bars ends in no data when the market's history
    /// failed since the load began, or when its source is not one of the chart's, which is reported as a failure
    /// too; otherwise it leaves an empty chart.
    private func loadEnded(_ market: Market, barCount: Int) {
        if barCount == 0, source(named: market.symbol.source) == nil {
            // Vela reports a market change only once the market loads, which one no source serves never does, so a
            // restore or a start onto it would leave the old market in the controller.
            continuation.yield(.marketChanged(market.symbol, market.timeframe))
            let name = market.symbol.source ?? ""
            reportHistoryFailure(
                DataSourceFailure(
                    source: name, symbol: market.symbol, timeframe: market.timeframe, error: UnknownSource(name: name)))
        }
        continuation.yield(barCount == 0 && failedMarkets.contains(market) ? .noData : .loaded)
    }

    /// Lists a source's symbols, with the `chartkit:` address of each icon the cache accepts, which registering it
    /// lets the page load.
    private func symbolsReply(from name: String) async -> String {
        guard let source = source(named: name) else { return unknownSource(name) }
        let (reply, failure) = await answer { [icons] in
            let symbols = try await source.symbols()
            var addresses: [URL: URL] = [:]
            for url in Set(symbols.compactMap(\.iconURL)) {
                guard let hash = await icons.register(url) else { continue }
                addresses[url] = BundleSchemeHandler.iconURL(forHash: hash)
            }
            return VelaBridge.symbolsJSON(symbols, icons: addresses)
        }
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
        VelaBridge.errorJSON(UnknownSource(name: name ?? "").localizedDescription)
    }

    #if DEBUG
    // MARK: - Debug

    /// Handles `json` as if the current start's page had posted it.
    func debugReceive(_ json: String, reply: @escaping @MainActor (String?) -> Void) {
        guard let session = lifecycle.session, let message = try? VelaBridge.decodeInbound(json).inbound else {
            return reply(nil)
        }
        handle(message, in: session, reply: reply)
    }

    /// The newest bar the chart holds, or `nil` before any has loaded.
    func debugLastBar() async throws -> Bar? {
        let reply = try await host.call(.perform, json: VelaBridge.debugLastBarJSON())
        return try VelaBridge.decodeDebugLastBar(reply ?? "")
    }

    /// The number of bars the chart holds.
    func debugBarCount() async throws -> Int {
        let reply = try await host.call(.perform, json: VelaBridge.debugBarCountJSON())
        return try VelaBridge.decodeDebugBarCount(reply ?? "")
    }

    /// Clicks the screenshot button in the chart's topbar, as the user would.
    func debugClickScreenshotButton() async throws(ChartError) {
        _ = try await host.call(.perform, json: VelaBridge.debugClickScreenshotJSON())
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

// MARK: - Lifecycle

/// Where a `VelaEngine` is in its life.
private enum Lifecycle {
    /// Not started, stopped, or failed to start.
    case stopped
    /// Start `id` loads the page or, once `pageLoaded`, runs `chartkit.start`. `restart` is the task of an automatic
    /// restart, which commands wait for.
    case starting(id: Int, pageLoaded: Bool, restart: Task<Void, Never>?)
    case shown(ShownChart)
    /// The web content process died and no restart followed. `restart` is the task of an automatic restart the
    /// death overtook, which reports the failure unless a stop or a new start cancels it first.
    case ended(restart: Task<Void, Never>?)

    /// The id of the start whose page messages are handled: from the moment its page has loaded until the engine
    /// stops, starts again or the web content process dies.
    var session: Int? {
        switch self {
        case .starting(let id, true, _): id
        case .shown(let shown): shown.start
        case .starting, .stopped, .ended: nil
        }
    }

    /// The automatic restart under way, if any, which commands wait for.
    var restartUnderWay: Task<Void, Never>? {
        if case .starting(_, _, let restart) = self { restart } else { nil }
    }

    /// The automatic restart that has not reported yet: under way, or failing because the web content process died
    /// during it. A stop or a new start cancels it, so it reports nothing into the next start.
    var restart: Task<Void, Never>? {
        switch self {
        case .starting(_, _, let restart), .ended(let restart): restart
        case .stopped, .shown: nil
        }
    }
}

/// A symbol at a timeframe.
private struct Market: Hashable {
    let symbol: Symbol
    let timeframe: Timeframe

    init(_ symbol: Symbol, _ timeframe: Timeframe) {
        self.symbol = symbol
        self.timeframe = timeframe
    }
}

/// Reported for a market whose source is not one of the chart's data sources.
private struct UnknownSource: LocalizedError {
    let name: String

    var errorDescription: String? { "No data source is named \(name)." }
}

/// A chart on show.
private struct ShownChart {
    /// The id of the start that showed it.
    let start: Int
    /// The setup a restart starts from, with the theme the chart was last given.
    var setup: EngineSetup
    /// When the automatic restart that showed the chart began, if one did.
    let restartedAt: ContinuousClock.Instant?
}
