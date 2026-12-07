public import CoreGraphics
public import Foundation
public import Observation
import OSLog

/// Owns a chart's market, style and theme, and keeps the engine in step with them.
///
/// Setting a property sends one command to the engine; a change made inside the chart updates the
/// property without sending anything back.
@MainActor @Observable
public final class ChartController {
    /// The symbol on show.
    ///
    /// Setting it switches the chart to the new market. Commands sent after it wait until that market's first load
    /// ends, so a slow data source holds them up. Setting `symbol` and then `timeframe` loads two markets: the new
    /// symbol at the old timeframe, then at the new one.
    public var symbol: Symbol {
        didSet { if symbol != oldValue { marketDidChange() } }
    }
    /// The timeframe on show.
    ///
    /// Setting it switches the chart to the new market, as setting `symbol` does.
    public var timeframe: Timeframe {
        didSet { if timeframe != oldValue { marketDidChange() } }
    }
    /// How the series is drawn.
    public var seriesStyle: SeriesStyle {
        didSet { if seriesStyle != oldValue { send(.setSeriesStyle(seriesStyle)) } }
    }
    /// The chart's look.
    ///
    /// A theme the user picks in the chart's own settings dialog is not reported, so this keeps the last theme set
    /// here.
    public var theme: ChartTheme {
        didSet { if theme != oldValue { send(.setTheme(theme.resolved(isDark: isDark))) } }
    }
    /// Where the chart is in loading its data.
    public private(set) var phase: ChartPhase = .starting
    /// Whether the chart started from a snapshot found in the configured state store.
    ///
    /// A saved snapshot the chart cannot restore leaves this `false`: the chart starts fresh with
    /// `ChartConfiguration.initialIndicators`, and the store keeps a copy of that snapshot through
    /// `ChartStateStore.backUp()` before the chart saves over it.
    public private(set) var restoredFromStore = false

    /// The indicators on the chart.
    public var indicators: ChartIndicators { ChartIndicators(controller: self) }
    /// The drawings on the chart.
    public var drawings: ChartDrawings { ChartDrawings(controller: self) }
    /// The chart's panes.
    public var panes: ChartPanes { ChartPanes(controller: self) }
    /// The chart's visible time span, once bars are loaded.
    public private(set) var visibleRange: DateInterval?

    /// The chart's scroll and zoom.
    public var viewport: ChartViewport { ChartViewport(controller: self) }

    @ObservationIgnored private let crosshairBroadcast = EventBroadcast<Crosshair?>(keepingNewest: 1)
    @ObservationIgnored private let tapBroadcast = EventBroadcast<ChartTap>(keepingNewest: ChartController.eventBuffer)
    @ObservationIgnored private let failureBroadcast = EventBroadcast<DataSourceFailure>(
        keepingNewest: ChartController.eventBuffer)
    /// How many taps or failures a stream keeps for a consumer that has not read them.
    private static let eventBuffer = 100

    private(set) var indicatorList: [Indicator] = []
    private(set) var drawingList: [Drawing] = []
    private(set) var activeDrawingTool: DrawingTool?
    private(set) var paneList: [Pane] = []

    let engine: any ChartEngine

    @ObservationIgnored private let dataSources: [any MarketDataSource]
    @ObservationIgnored private let configuration: ChartConfiguration
    @ObservationIgnored private var isDark = false
    @ObservationIgnored private var isApplyingEngineEvent = false
    /// Where the controller is in its life.
    @ObservationIgnored private var lifecycle = Lifecycle.stopped(.awaitingReady)
    @ObservationIgnored private var lastSnapshot: ChartSnapshot?
    /// The save scheduled after the latest state change.
    @ObservationIgnored private(set) var saveTask: Task<Void, Never>?
    /// The store's copy of a saved snapshot this chart could not restore, which saves wait for. It ends in `false`
    /// when the copy failed, and then the chart saves nothing.
    @ObservationIgnored private var storeBackup: Task<Bool, Never>?
    /// How long the chart waits after the last state change before saving.
    @ObservationIgnored var saveDelay: Duration = .seconds(1)
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private var commands: AsyncStream<QueuedCommand>
    @ObservationIgnored private var commandContinuation: AsyncStream<QueuedCommand>.Continuation
    @ObservationIgnored private var waiters: [Int: CheckedContinuation<Result<EngineReply, ChartError>, Never>] = [:]
    @ObservationIgnored private var nextWaiterID = 0
    @ObservationIgnored private var queueGeneration = 0
    @ObservationIgnored private let logger = Logger(subsystem: "ChartKit", category: "controller")

    /// Commands queued or running; zero when the engine has caught up.
    private(set) var pendingCommands = 0
    /// Engine events handled so far.
    private(set) var handledEvents = 0

    /// Creates a controller over the Vela chart that reads bars from `dataSources`.
    ///
    /// A symbol's source picks the data source whose `name` matches it, ignoring case; a symbol without a source
    /// reads from the first. Source names must differ, ignoring case.
    public convenience init(
        dataSources: [any MarketDataSource],
        symbol: Symbol,
        timeframe: Timeframe,
        seriesStyle: SeriesStyle = .candles,
        theme: ChartTheme = .automatic,
        configuration: ChartConfiguration = .init()
    ) {
        self.init(
            engine: VelaEngine(), dataSources: dataSources, symbol: symbol, timeframe: timeframe,
            seriesStyle: seriesStyle, theme: theme, configuration: configuration)
    }

    /// Creates a controller over the Vela chart that reads bars from one source.
    public convenience init(
        dataSource: some MarketDataSource,
        symbol: Symbol,
        timeframe: Timeframe,
        seriesStyle: SeriesStyle = .candles,
        theme: ChartTheme = .automatic,
        configuration: ChartConfiguration = .init()
    ) {
        self.init(
            dataSources: [dataSource], symbol: symbol, timeframe: timeframe,
            seriesStyle: seriesStyle, theme: theme, configuration: configuration)
    }

    init(
        engine: some ChartEngine,
        dataSources: [any MarketDataSource] = [],
        symbol: Symbol,
        timeframe: Timeframe,
        seriesStyle: SeriesStyle = .candles,
        theme: ChartTheme = .automatic,
        configuration: ChartConfiguration = .init()
    ) {
        let names = dataSources.map { $0.name.uppercased() }
        precondition(Set(names).count == names.count, "Data source names must differ ignoring case: \(names).")
        self.engine = engine
        self.dataSources = dataSources
        self.symbol = symbol
        self.timeframe = timeframe
        self.seriesStyle = seriesStyle
        self.theme = theme
        self.configuration = configuration
        (commands, commandContinuation) = AsyncStream.makeStream()
    }

    isolated deinit {
        engine.stop()
        eventsTask?.cancel()
        drainTask?.cancel()
        saveTask?.cancel()
        commandContinuation.finish()
        crosshairBroadcast.finish()
        tapBroadcast.finish()
        failureBroadcast.finish()
    }

    // MARK: - Streams

    /// The crosshair's position each time it moves; `nil` when it leaves the chart.
    ///
    /// The stream keeps only the latest position, so a consumer that falls behind skips to it.
    public func crosshairMoves() -> AsyncStream<Crosshair?> { crosshairBroadcast.stream() }

    /// Each tap on the chart.
    ///
    /// The stream keeps the latest 100 taps its consumer has not read and drops older ones.
    public func taps() -> AsyncStream<ChartTap> { tapBroadcast.stream() }

    /// Each failure of a data source to deliver bars, and each symbol whose source is not one of the chart's data
    /// sources.
    ///
    /// The stream keeps the latest 100 failures its consumer has not read and drops older ones.
    public func dataSourceErrors() -> AsyncStream<DataSourceFailure> { failureBroadcast.stream() }

    // MARK: - Running

    /// Starts the engine, restoring saved state from the configured store, and begins applying
    /// changes. Calling it again does nothing.
    public func start() async {
        guard case .stopped(let initialIndicators) = lifecycle else { return }
        lifecycle = .booting(initialIndicators)
        var loaded: ChartSnapshot?
        var isUnusable = false
        if let store = configuration.stateStore {
            do {
                loaded = try await store.load()
                if let snapshot = loaded { try validate(snapshot) }
            } catch {
                logger.error("Ignoring saved chart state: \(String(describing: error))")
                loaded = nil
                isUnusable = true
            }
        }
        guard let restored = await boot(snapshot: loaded) else { return }
        restoredFromStore = restored
        if restored {
            lifecycle.initialIndicators = .settled
        } else if loaded != nil || isUnusable {
            backUpStoredState()
        }
        seedInitialIndicatorsIfReady()
    }

    /// Starts the engine and loads the chart's web content without waiting for a view, so the first frame
    /// is ready sooner once the chart appears. Calling it again, or calling `start()` afterwards, does nothing more.
    ///
    /// It returns before the start begins, so a command sent right after it may throw `ChartError.Code.notStarted`.
    /// Await `start()` instead when the next line sends a command.
    public func prepare() {
        Task { await start() }
    }

    /// Restarts the engine from a fresh snapshot of the running chart, or the last one saved, and
    /// loads the current market again. Does nothing while the chart is starting.
    public func reload() async {
        let wasRunning: Bool
        switch lifecycle {
        case .running: wasRunning = true
        case .stopped where isFailed: wasRunning = false
        case .stopped, .booting: return
        }
        lifecycle = .booting(lifecycle.initialIndicators)
        // A busy queue could stall the restart, so only an idle engine is asked. Its queue still drains meanwhile.
        if wasRunning, pendingCommands == 0, let fresh = try? await snapshot() { lastSnapshot = fresh }
        drainTask?.cancel()
        drainTask = nil
        saveTask?.cancel()
        saveTask = nil
        resetQueue()
        engine.stop()
        phase = .starting
        await boot(snapshot: lastSnapshot)
        seedInitialIndicatorsIfReady()
    }

    /// Starts the engine on the current state and `snapshot`, and drains the queue once it runs. Returns whether the
    /// engine restored `snapshot`, or `nil` when the start failed.
    @discardableResult
    private func boot(snapshot: ChartSnapshot?) async -> Bool? {
        lastSnapshot = snapshot
        if eventsTask == nil {
            let events = engine.events
            eventsTask = Task { [weak self] in
                for await event in events {
                    guard let self else { return }
                    handle(event)
                }
            }
        }
        let setup = EngineSetup(
            sources: dataSources, symbol: symbol, timeframe: timeframe, seriesStyle: seriesStyle,
            theme: theme.resolved(isDark: isDark), configuration: configuration, snapshot: snapshot)
        let restored: Bool
        do throws(ChartError) {
            restored = try await engine.start(setup)
        } catch {
            phase = .failed(error)
            resetQueue()
            lifecycle = .stopped(lifecycle.initialIndicators)
            return nil
        }
        // A snapshot the engine could not apply would fail a reload too.
        if !restored, lastSnapshot == snapshot { lastSnapshot = nil }
        let commands = commands
        let generation = queueGeneration
        let engine = engine
        drainTask = Task { [weak self] in
            for await queued in commands {
                let result: Result<EngineReply, ChartError>
                do throws(ChartError) {
                    result = .success(try await engine.perform(queued.command))
                } catch {
                    result = .failure(error)
                }
                self?.finish(queued, result: result, generation: generation)
            }
        }
        lifecycle = .running(lifecycle.initialIndicators)
        return restored
    }

    // MARK: - State

    /// Captures the chart's current state.
    public func snapshot() async throws(ChartError) -> ChartSnapshot {
        try await expect(.snapshot) {
            if case .snapshot(let snapshot) = $0 { snapshot } else { nil }
        }
    }

    /// Replaces the chart's state with `snapshot`.
    ///
    /// Throws `ChartError.Code.incompatibleSnapshot` when another engine produced it or it was
    /// written in a newer format.
    public func restore(_ snapshot: ChartSnapshot) async throws(ChartError) {
        try validate(snapshot)
        try await perform(.restore(snapshot))
    }

    /// An image of the chart as it is drawn now: the image its screenshot button shares.
    ///
    /// Throws `ChartError.Code.engine` when the chart has nothing to show.
    public func screenshot() async throws(ChartError) -> CGImage {
        try await expect(.screenshot) {
            if case .image(let image) = $0 { image } else { nil }
        }
    }

    private func validate(_ snapshot: ChartSnapshot) throws(ChartError) {
        guard snapshot.engine == engine.name else {
            throw ChartError(
                code: .incompatibleSnapshot,
                message: "The snapshot comes from the \(snapshot.engine) engine, not \(engine.name).")
        }
        guard snapshot.format <= ChartSnapshot.currentFormat else {
            throw ChartError(
                code: .incompatibleSnapshot,
                message: "Snapshot format \(snapshot.format) is newer than \(ChartSnapshot.currentFormat).")
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            do {
                let snapshot = try await snapshot()
                guard !Task.isCancelled else { return }
                lastSnapshot = snapshot
                if let storeBackup, await !storeBackup.value { return }
                try await configuration.stateStore?.save(snapshot)
            } catch {
                logger.error("Saving chart state failed: \(String(describing: error))")
            }
        }
    }

    /// Has the store keep a copy of the saved snapshot this chart could not restore, before any save replaces it.
    private func backUpStoredState() {
        guard let store = configuration.stateStore else { return }
        let logger = logger
        storeBackup = Task {
            do {
                try await store.backUp()
                return true
            } catch {
                logger.error("Copying the unrestored chart state failed; nothing is saved: \(String(describing: error))")
                return false
            }
        }
    }

    /// Adds `initialIndicators` once the engine runs and has been ready.
    private func seedInitialIndicatorsIfReady() {
        guard case .running(.due) = lifecycle else { return }
        lifecycle = .running(.settled)
        for spec in configuration.initialIndicators { enqueue(.addIndicator(spec)) }
    }

    /// Resends an automatic theme after the system appearance changes.
    func appearanceChanged(isDark: Bool) {
        guard isDark != self.isDark else { return }
        self.isDark = isDark
        if theme == .automatic { send(.setTheme(theme.resolved(isDark: isDark))) }
    }

    // MARK: - Commands

    private func marketDidChange() {
        send(.setMarket(symbol, timeframe, force: false))
    }

    /// Loads the current market again from its data source, as the Retry button over a chart with no data does.
    func reloadMarket() {
        send(.setMarket(symbol, timeframe, force: true))
    }

    /// Runs `command` after the commands queued before it, ignoring its reply.
    func perform(_ command: EngineCommand) async throws(ChartError) {
        _ = try await run(command)
    }

    /// Runs `command` and unwraps its reply with `extract`, or throws an engine error.
    func expect<Value>(
        _ command: EngineCommand, _ extract: (EngineReply) -> Value?
    ) async throws(ChartError) -> Value {
        let reply = try await run(command)
        guard let value = extract(reply) else {
            throw ChartError(code: .engine, message: "unexpected reply \(reply) to \(command)")
        }
        return value
    }

    /// Queues `command` behind earlier ones and waits for the drain task to deliver its reply.
    private func run(_ command: EngineCommand) async throws(ChartError) -> EngineReply {
        guard lifecycle.isStarted else {
            throw ChartError(code: .notStarted, message: "The chart has not started.")
        }
        let id = nextWaiterID
        nextWaiterID += 1
        let result = await withCheckedContinuation { continuation in
            waiters[id] = continuation
            enqueue(command, waiter: id)
        }
        return try result.get()
    }

    private func send(_ command: EngineCommand) {
        guard lifecycle.isStarted, !isApplyingEngineEvent else { return }
        enqueue(command)
    }

    private func enqueue(_ command: EngineCommand, waiter: Int? = nil) {
        pendingCommands += 1
        commandContinuation.yield(QueuedCommand(command: command, waiter: waiter))
    }

    /// Drops queued commands: a new start sends the current state in its setup instead.
    /// Callers still waiting for a reply get an error.
    private func resetQueue() {
        let abandoned = waiters
        waiters = [:]
        for continuation in abandoned.values {
            continuation.resume(
                returning: .failure(
                    ChartError(code: .engine, message: "The chart restarted before the command ran.")))
        }
        commandContinuation.finish()
        (commands, commandContinuation) = AsyncStream.makeStream()
        queueGeneration += 1
        pendingCommands = 0
    }

    private var isFailed: Bool {
        if case .failed = phase { true } else { false }
    }

    private func finish(_ queued: QueuedCommand, result: Result<EngineReply, ChartError>, generation: Int) {
        if generation == queueGeneration { pendingCommands -= 1 }
        if let id = queued.waiter { waiters.removeValue(forKey: id)?.resume(returning: result) }
        guard case .failure(let failure) = result else { return }
        if failure.code == .webContentFailed {
            phase = .failed(failure)
        } else if queued.waiter == nil {
            logger.error("\(String(describing: queued.command)) failed: \(failure.message)")
        }
    }

    // MARK: - Events

    private func handle(_ event: EngineEvent) {
        isApplyingEngineEvent = true
        defer {
            isApplyingEngineEvent = false
            handledEvents += 1
        }
        phase = phase.after(event)
        switch event {
        case .ready:
            if lifecycle.initialIndicators == .awaitingReady { lifecycle.initialIndicators = .due }
            seedInitialIndicatorsIfReady()
        case .loading, .loaded, .noData, .failed: break
        case .marketChanged(let symbol, let timeframe):
            self.symbol = symbol
            self.timeframe = timeframe
        case .seriesStyleChanged(let style): seriesStyle = style
        case .stateChanged: scheduleSave()
        case .share(let item): configuration.share(item)
        case .indicatorsChanged(let list): indicatorList = list
        case .drawingsChanged(let list): drawingList = list
        case .drawingToolChanged(let tool): activeDrawingTool = tool
        case .panesChanged(let list): paneList = list
        case .visibleRangeChanged(let range): visibleRange = range
        case .crosshair(let crosshair): crosshairBroadcast.yield(crosshair)
        case .tap(let tap): tapBroadcast.yield(tap)
        case .dataSourceFailed(let failure): failureBroadcast.yield(failure)
        }
    }
}

/// Where a `ChartController` is in its life, with where its initial indicators stand.
private enum Lifecycle {
    /// Not started, or its last start failed.
    case stopped(InitialIndicators)
    /// `start()` or `reload()` is starting the engine. Commands queue meanwhile.
    case booting(InitialIndicators)
    /// The engine runs and the queue drains.
    case running(InitialIndicators)

    /// Whether commands are taken: from the moment a start begins until one fails.
    var isStarted: Bool {
        if case .stopped = self { false } else { true }
    }

    var initialIndicators: InitialIndicators {
        get {
            switch self {
            case .stopped(let indicators), .booting(let indicators), .running(let indicators): indicators
            }
        }
        set {
            switch self {
            case .stopped: self = .stopped(newValue)
            case .booting: self = .booting(newValue)
            case .running: self = .running(newValue)
            }
        }
    }
}

/// Where a controller's `ChartConfiguration.initialIndicators` stand.
private enum InitialIndicators {
    /// They go in once the engine reports `.ready`.
    case awaitingReady
    /// The engine reported `.ready` before it ran; they go in once it runs.
    case due
    /// They went in, or the chart restored saved state instead.
    case settled
}

/// A command in the queue, with the caller waiting for its reply if there is one.
private struct QueuedCommand: Sendable {
    let command: EngineCommand
    let waiter: Int?
}

private extension ChartPhase {
    /// The phase the chart moves to when the engine reports `event`.
    ///
    /// Every load moves it: to `.loading` as it begins, then to `.ready` or `.noData` as it ends. The engine's
    /// `.ready` only ends a start or a load under way, since it can follow a load that ended in no data.
    func after(_ event: EngineEvent) -> ChartPhase {
        switch event {
        case .loading: .loading
        case .loaded: .ready
        case .noData: .noData
        case .failed(let error): .failed(error)
        case .ready: self == .starting || self == .loading ? .ready : self
        case .marketChanged, .seriesStyleChanged, .stateChanged, .share, .indicatorsChanged, .drawingsChanged,
            .drawingToolChanged, .panesChanged, .visibleRangeChanged, .crosshair, .tap, .dataSourceFailed:
            self
        }
    }
}
