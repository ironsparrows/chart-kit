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

        @Test func `retrying the market forces a load of the current one`() async {
            let (controller, engine) = await ChartControllerTests.started()
            controller.reloadMarket()
            await engine.settle()
            #expect(engine.commands == [.setMarket("BINANCE:BTCUSDT", .oneHour, force: true)])
            #expect(engine.startCount == 1)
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

        #if os(macOS)
        @Test func `two data sources whose names differ only in case are refused`() async {
            await #expect(processExitsWith: .failure) {
                await MainActor.run {
                    _ = ChartController(
                        engine: RecordingEngine(), dataSources: [MemorySource(name: "mem"), MemorySource(name: "MEM")],
                        symbol: "MEM:X", timeframe: .oneHour)
                }
            }
        }
        #endif

        @Test(arguments: [
            (EngineEvent.loading, ChartPhase.loading), (.loaded, .ready), (.ready, .ready), (.noData, .noData),
        ])
        func `engine events set the phase`(event: EngineEvent, phase: ChartPhase) async {
            let (controller, engine) = await ChartControllerTests.started()
            engine.emit(event)
            await engine.settle()
            #expect(controller.phase == phase)
        }

        nonisolated static let gone = ChartError(code: .webContentFailed, message: "gone")

        @Test(arguments: [(EngineEvent.noData, ChartPhase.noData), (.failed(gone), .failed(gone))])
        func `ready does not undo the end of a load`(end: EngineEvent, phase: ChartPhase) async {
            let (controller, engine) = await ChartControllerTests.started()
            engine.emit(.loading)
            engine.emit(end)
            engine.emit(.ready)
            await engine.settle()
            #expect(controller.phase == phase)
        }

        @Test func `every load moves the phase`() async {
            let (controller, engine) = await ChartControllerTests.started()
            engine.emit(.loading)
            engine.emit(.ready)
            engine.emit(.loaded)
            engine.emit(.loading)
            engine.emit(.noData)
            await engine.settle()
            #expect(controller.phase == .noData)

            engine.emit(.loading)
            engine.emit(.loaded)
            await engine.settle()
            #expect(controller.phase == .ready)
        }

        @Test func `appearance changes resend an automatic theme only`() async {
            let (automatic, automaticEngine) = await ChartControllerTests.started()
            automatic.appearanceChanged(isDark: true)
            await automaticEngine.settle()
            #expect(automaticEngine.commands == [.setTheme(.dark)])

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

        @Test func `preparing alone starts the engine`() async throws {
            let engine = RecordingEngine()
            let controller = ChartController(engine: engine, symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            controller.prepare()
            try await until { engine.startCount == 1 }
        }

        @Test func `preparing then starting starts the engine once`() async throws {
            let engine = RecordingEngine()
            let controller = ChartController(engine: engine, symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            controller.prepare()
            controller.prepare()
            await controller.start()
            try await until { engine.startCount >= 1 }
            try await Task.sleep(for: .milliseconds(100))
            #expect(engine.startCount == 1)
        }

        @Test func `starting twice starts the engine once`() async {
            let (controller, engine) = await ChartControllerTests.started()
            await controller.start()
            #expect(engine.startCount == 1)
        }

        @Test func `changes made while the engine starts are sent after it starts`() async {
            let engine = RecordingEngine()
            engine.holdsStart = true
            let controller = ChartController(engine: engine, symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            engine.controller = controller
            let starting = Task { await controller.start() }
            while engine.startCount == 0 { await Task.yield() }
            controller.timeframe = .fourHours
            controller.appearanceChanged(isDark: true)
            #expect(engine.commands.isEmpty)
            engine.releaseStart()
            await starting.value
            await engine.settle()
            #expect(engine.commands == [.setMarket("BINANCE:BTCUSDT", .fourHours, force: false), .setTheme(.dark)])
        }

        @Test func `a failed start sets the phase and the next start retries`() async {
            let engine = RecordingEngine()
            let error = ChartError(code: .webContentFailed, message: "no bundle")
            engine.startError = error
            let controller = ChartController(engine: engine, symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            engine.controller = controller
            await controller.start()
            controller.timeframe = .oneDay
            #expect(controller.phase == .failed(error))
            #expect(controller.pendingCommands == 0)
            engine.startError = nil
            await controller.start()
            controller.timeframe = .oneWeek
            await engine.settle()
            #expect(engine.startCount == 2)
            #expect(engine.commands == [.setMarket("BINANCE:BTCUSDT", .oneWeek, force: false)])
        }
    }
}
