import ChartKit
import Testing

@testable import ChartKit

@Suite("Chart controller", .timeLimit(.minutes(1)))
@MainActor struct ChartControllerTests {}

extension ChartControllerTests {
    /// A started controller over a recording engine, with the startup commands cleared.
    static func started(
        theme: ChartTheme = .automatic, engine: RecordingEngine = RecordingEngine(),
        configuration: ChartConfiguration = .init(), clearing: Bool = true
    ) async -> (ChartController, RecordingEngine) {
        let controller = ChartController(
            engine: engine, symbol: "BINANCE:BTCUSDT", timeframe: .oneHour, theme: theme,
            configuration: configuration)
        engine.controller = controller
        await controller.start()
        if clearing { engine.clearCommands() }
        return (controller, engine)
    }
}
