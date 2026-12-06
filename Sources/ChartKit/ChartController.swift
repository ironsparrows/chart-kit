import ChartKitCore
import Foundation
public import Observation
import OSLog

/// Owns a chart's market, style and theme, and keeps the engine in step with them.
///
/// Setting a property sends one command to the engine; a change made inside the chart updates the
/// property without sending anything back.
@MainActor @Observable
public final class ChartController {
    /// The symbol on show.
    public var symbol: Symbol {
        didSet { if symbol != oldValue { marketDidChange() } }
    }
    /// The timeframe on show.
    public var timeframe: Timeframe {
        didSet { if timeframe != oldValue { marketDidChange() } }
    }
    /// How the series is drawn.
    public var seriesStyle: SeriesStyle {
        didSet { if seriesStyle != oldValue { send(.setSeriesStyle(seriesStyle)) } }
    }
    /// The chart's look.
    public var theme: ChartTheme {
        didSet { if theme != oldValue { send(.setTheme(theme.resolved(isDark: isDark))) } }
    }
    /// Where the chart is in loading its data.
    public private(set) var phase: ChartPhase = .starting

    /// The indicators on the chart.
    public var indicators: ChartIndicators { ChartIndicators(controller: self) }
    /// The drawings on the chart.
    public var drawings: ChartDrawings { ChartDrawings(controller: self) }
    /// The chart's panes.
    public var panes: ChartPanes { ChartPanes(controller: self) }
    /// The time span on screen.
    public var viewport: ChartViewport { ChartViewport(controller: self) }

    private(set) var indicatorList: [Indicator] = []
    private(set) var drawingList: [Drawing] = []
    private(set) var activeDrawingTool: DrawingTool?
    private(set) var paneList: [Pane] = []
    private(set) var visibleRange: DateInterval?

    let engine: any ChartEngine

    @ObservationIgnored private let dataSources: [any MarketDataSource]
    @ObservationIgnored private let configuration: ChartConfiguration
    @ObservationIgnored private var isDark = false
    @ObservationIgnored private var isApplyingEngineEvent = false
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private let commands: AsyncStream<EngineCommand>
    @ObservationIgnored private let commandContinuation: AsyncStream<EngineCommand>.Continuation
    @ObservationIgnored private let logger = Logger(subsystem: "ChartKit", category: "controller")

    /// Commands queued or running; zero when the engine has caught up.
    private(set) var pendingCommands = 0
    /// Engine events handled so far.
    private(set) var handledEvents = 0

    /// Creates a controller over the Vela chart that reads bars from `dataSources`.
    public convenience init(
        dataSources: [any MarketDataSource],
        symbol: Symbol,
        timeframe: Timeframe,
        seriesStyle: SeriesStyle = .candles,
        theme: ChartTheme = .automatic,
        configuration: ChartConfiguration = .init()
    ) {
        fatalError("Vela engine arrives in Task 10")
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
        tasks.forEach { $0.cancel() }
        commandContinuation.finish()
    }

    // MARK: - Running

    /// Starts the engine and begins applying changes. Calling it again does nothing.
    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        let events = engine.events
        tasks.append(Task { [weak self] in
            for await event in events {
                guard let self else { return }
                handle(event)
            }
        })
        let setup = EngineSetup(
            sources: dataSources, symbol: symbol, timeframe: timeframe, seriesStyle: seriesStyle,
            theme: theme.resolved(isDark: isDark), configuration: configuration)
        do throws(ChartError) {
            try await engine.start(setup)
        } catch {
            phase = .failed(error)
            return
        }
        let commands = commands
        let engine = engine
        tasks.append(Task { [weak self] in
            for await command in commands {
                let failure: ChartError?
                do throws(ChartError) {
                    _ = try await engine.perform(command)
                    failure = nil
                } catch {
                    failure = error
                }
                self?.finish(command, failure: failure)
            }
        })
        isRunning = true
    }

    /// Reloads the bars of the current market.
    public func reload() async {
        send(.setMarket(symbol, timeframe, force: true))
    }

    /// Resends an automatic theme after the system appearance changes.
    func appearanceChanged(isDark: Bool) {
        guard isDark != self.isDark else { return }
        self.isDark = isDark
        if theme == .automatic { send(.setTheme(theme.resolved(isDark: isDark))) }
    }

    // MARK: - Commands

    @ObservationIgnored private var isRunning = false

    private func marketDidChange() {
        send(.setMarket(symbol, timeframe, force: false))
    }

    /// Runs `command` once earlier queued commands have finished, ignoring its reply.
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

    private func run(_ command: EngineCommand) async throws(ChartError) -> EngineReply {
        guard isRunning else {
            throw ChartError(code: .notStarted, message: "The chart has not started.")
        }
        while pendingCommands > 0 { await Task.yield() }
        return try await engine.perform(command)
    }

    private func send(_ command: EngineCommand) {
        guard isRunning, !isApplyingEngineEvent else { return }
        pendingCommands += 1
        commandContinuation.yield(command)
    }

    private func finish(_ command: EngineCommand, failure: ChartError?) {
        pendingCommands -= 1
        guard let failure else { return }
        if failure.code == .webContentFailed {
            phase = .failed(failure)
        } else {
            logger.error("\(String(describing: command)) failed: \(failure.message)")
        }
    }

    // MARK: - Events

    private func handle(_ event: EngineEvent) {
        isApplyingEngineEvent = true
        defer {
            isApplyingEngineEvent = false
            handledEvents += 1
        }
        switch event {
        case .ready, .loaded: phase = .ready
        case .loading: phase = .loading
        case .noData: phase = .noData
        case .failed(let error): phase = .failed(error)
        case .marketChanged(let symbol, let timeframe):
            self.symbol = symbol
            self.timeframe = timeframe
        case .seriesStyleChanged(let style): seriesStyle = style
        case .stateChanged: break
        case .share(let item): configuration.share(item)
        case .indicatorsChanged(let list): indicatorList = list
        case .drawingsChanged(let list): drawingList = list
        case .drawingToolChanged(let tool): activeDrawingTool = tool
        case .panesChanged(let list): paneList = list
        case .visibleRangeChanged(let range): visibleRange = range
        }
    }
}
