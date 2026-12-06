import ChartKit
import Testing

@testable import ChartKit

extension ChartControllerTests {
    @Suite("Panes") @MainActor struct Panes {
        @Test func `each change sends its one command`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            try await controller.panes.move("p", .up)
            try await controller.panes.remove("p")
            try await controller.panes.setCollapsed("p", true)
            try await controller.panes.setHeightWeight("p", 0.3)
            #expect(
                engine.commands == [
                    .movePane("p", .up), .removePane("p"), .setPaneCollapsed("p", true),
                    .setPaneHeightWeight("p", 0.3),
                ])
        }

        @Test func `the list follows the engine`() async {
            let (controller, engine) = await ChartControllerTests.started()
            let pane = Pane(id: .price, kind: .price, isCollapsed: false, heightWeight: 1, indicators: [])
            engine.emit(.panesChanged([pane]))
            await engine.settle()
            #expect(controller.panes.all == [pane])
        }

        @Test func `a command before start throws`() async {
            let controller = ChartController(
                engine: RecordingEngine(), symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            await #expect(throws: ChartError.self) { try await controller.panes.remove("p") }
        }
    }
}
