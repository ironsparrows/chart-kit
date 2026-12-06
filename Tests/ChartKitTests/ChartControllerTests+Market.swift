import ChartKit
import Testing

@testable import ChartKit

extension ChartControllerTests {
    @Suite("Market") @MainActor struct Market {
        @Test func `setting the timeframe sends one market change`() async {
            let (controller, engine) = await ChartControllerTests.started()
            controller.timeframe = .fourHours
            await engine.settle()
            #expect(engine.commands == [.setMarket("BINANCE:BTCUSDT", .fourHours, force: false)])
        }

        @Test func `setting the same value sends nothing`() async {
            let (controller, engine) = await ChartControllerTests.started()
            controller.timeframe = .oneHour
            await engine.settle()
            #expect(engine.commands.isEmpty)
        }

        @Test func `a change made in the chart updates state without echo`() async {
            let (controller, engine) = await ChartControllerTests.started()
            engine.emit(.marketChanged("BINANCE:ETHUSDT", .oneDay))
            await engine.settle()
            #expect(controller.symbol == "BINANCE:ETHUSDT")
            #expect(controller.timeframe == .oneDay)
            #expect(engine.commands.isEmpty)
        }

        @Test func `commands arrive in the order they were set`() async {
            let (controller, engine) = await ChartControllerTests.started()
            controller.timeframe = .oneDay
            controller.seriesStyle = .line
            controller.symbol = "BINANCE:ETHUSDT"
            await engine.settle()
            #expect(
                engine.commands == [
                    .setMarket("BINANCE:BTCUSDT", .oneDay, force: false), .setSeriesStyle(.line),
                    .setMarket("BINANCE:ETHUSDT", .oneDay, force: false),
                ])
        }

        @Test(arguments: [(EngineEvent.loading, ChartPhase.loading), (.ready, .ready), (.noData, .noData)])
        func `engine events set the phase`(event: EngineEvent, phase: ChartPhase) async {
            let (controller, engine) = await ChartControllerTests.started()
            engine.emit(event)
            await engine.settle()
            #expect(controller.phase == phase)
        }

        @Test func `reload forces the current market`() async {
            let (controller, engine) = await ChartControllerTests.started()
            await controller.reload()
            await engine.settle()
            #expect(engine.commands == [.setMarket("BINANCE:BTCUSDT", .oneHour, force: true)])
        }

        @Test func `appearance changes resend an automatic theme only`() async {
            let (automatic, automaticEngine) = await ChartControllerTests.started()
            automatic.appearanceChanged(isDark: true)
            await automaticEngine.settle()
            #expect(automaticEngine.commands == [.setTheme(.builtIn("dark"))])

            let (fixed, fixedEngine) = await ChartControllerTests.started(theme: .light)
            fixed.appearanceChanged(isDark: true)
            await fixedEngine.settle()
            #expect(fixedEngine.commands.isEmpty)
        }

        @Test func `a web content failure while running fails the phase`() async {
            let (controller, engine) = await ChartControllerTests.started()
            let error = ChartError(code: .webContentFailed, message: "gone")
            engine.performError = error
            controller.seriesStyle = .area
            await engine.settle()
            #expect(controller.phase == .failed(error))
        }

        @Test func `starting twice starts the engine once`() async {
            let (controller, engine) = await ChartControllerTests.started()
            await controller.start()
            #expect(engine.setup?.symbol == "BINANCE:BTCUSDT")
        }
    }
}
