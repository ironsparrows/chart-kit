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
            let descriptor = IndicatorDescriptor(kind: .sma, title: "SMA", allowsMultiple: true, isBeta: false)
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

        @Test func `a command waits for queued commands`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            controller.timeframe = .oneDay
            try await controller.indicators.remove("a")
            #expect(
                engine.commands == [
                    .setMarket("BINANCE:BTCUSDT", .oneDay, force: false), .removeIndicator("a"),
                ])
        }
    }
}
