import ChartKit
import Foundation
import Testing

@testable import ChartKit

extension ChartControllerTests {
    @Suite("Indicators") @MainActor struct Indicators {
        @Test func `adding returns the engine's id`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            engine.replies = [.id("native-2")]
            let id = try await controller.indicators.add(.rsi(length: 21))
            #expect(id == "native-2")
            #expect(
                engine.commands == [
                    .addIndicator(.named(.rsi, inputs: ["length": .int(21), "source": .string("Close")]))
                ])
        }

        @Test func `the list follows the engine`() async {
            let (controller, engine) = await ChartControllerTests.started()
            let rsi = Indicator(
                id: "native-2", kind: .rsi, title: "RSI", inputs: ["length": .int(14)], schema: [],
                isVisible: true, pane: "pane-1")
            engine.emit(.indicatorsChanged([rsi]))
            await engine.settle()
            #expect(controller.indicators.all == [rsi])
            #expect(engine.commands.isEmpty)
        }

        @Test func `the catalog comes from the engine`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            let descriptor = IndicatorDescriptor(
                kind: .sma, title: "SMA", allowsMultiple: true, isBeta: false,
                inputs: [IndicatorInput(key: "length", title: "Length", kind: .int, defaultValue: .int(20), range: 1...5_000)])
            engine.replies = [.catalog([descriptor])]
            #expect(try await controller.indicators.catalog() == [descriptor])
        }

        @Test func `each change sends its one command`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            try await controller.indicators.update("a", inputs: ["length": .int(5)])
            try await controller.indicators.setVisible("a", false)
            try await controller.indicators.move("a", to: .newPane)
            try await controller.indicators.remove("a")
            #expect(
                engine.commands == [
                    .updateIndicator("a", ["length": .int(5)]), .setIndicatorVisible("a", false),
                    .moveIndicator("a", .newPane), .removeIndicator("a"),
                ])
        }

        @Test func `a wrong reply is an engine error`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            engine.replies = [.none]
            await #expect(throws: ChartError.self) { try await controller.indicators.add(.vwap) }
        }

        @Test func `a reply waits for earlier commands and arrives in order`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            engine.isHolding = true
            controller.timeframe = .oneDay
            while engine.commands.isEmpty { await Task.yield() }
            engine.replies = [.none, .id("native-3")]
            let add = Task { try await controller.indicators.add(.vwap) }
            while controller.pendingCommands < 2 { await Task.yield() }
            #expect(engine.commands == [.setMarket("BINANCE:BTCUSDT", .oneDay, force: false)])
            engine.release()
            #expect(try await add.value == "native-3")
            #expect(
                engine.commands == [
                    .setMarket("BINANCE:BTCUSDT", .oneDay, force: false), .addIndicator(.vwap),
                ])
        }

        @Test func `a reload while a reply is awaited throws instead of hanging`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            engine.isHolding = true
            let running = Task { try await controller.indicators.add(.vwap) }
            while engine.commands.isEmpty { await Task.yield() }
            let queued = Task { try await controller.indicators.add(.volume) }
            while controller.pendingCommands < 2 { await Task.yield() }
            await controller.reload()
            engine.release()
            await #expect(throws: ChartError.self) { try await running.value }
            await #expect(throws: ChartError.self) { try await queued.value }
        }
    }
}
