import ChartKit
import Foundation
import Testing

@testable import ChartKit

extension ChartControllerTests {
    @Suite("Drawings") @MainActor struct Drawings {
        private let points = [ChartPoint(time: Date(timeIntervalSince1970: 100), price: 5)]

        @Test func `adding returns the engine's id`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            engine.replies = [.id("d-1")]
            let id = try await controller.drawings.add(.trendLine, at: points)
            #expect(id == "d-1")
            #expect(engine.commands == [.addDrawing(.trendLine, points, .price)])
        }

        @Test func `a wrong reply is an engine error`() async throws {
            let (controller, _) = await ChartControllerTests.started()
            await #expect(throws: ChartError.self) {
                try await controller.drawings.add(.ray, at: points)
            }
        }

        @Test func `each change sends its one command`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            try await controller.drawings.begin(.rectangle)
            try await controller.drawings.cancel()
            try await controller.drawings.move("d", to: points)
            try await controller.drawings.setLocked("d", true)
            try await controller.drawings.setVisible("d", false)
            try await controller.drawings.remove("d")
            try await controller.drawings.removeAll()
            try await controller.drawings.undo()
            try await controller.drawings.redo()
            #expect(
                engine.commands == [
                    .beginDrawing("box"), .cancelDrawing, .moveDrawing("d", points),
                    .setDrawingLocked("d", true), .setDrawingVisible("d", false), .removeDrawing("d"),
                    .removeAllDrawings, .undoDrawing, .redoDrawing,
                ])
        }

        @Test func `the list and active tool follow the engine`() async {
            let (controller, engine) = await ChartControllerTests.started()
            let drawing = Drawing(
                id: "d", tool: .horizontalLine, pane: .price, anchors: points, isLocked: false,
                isVisible: true)
            engine.emit(.drawingsChanged([drawing]))
            engine.emit(.drawingToolChanged(.ray))
            await engine.settle()
            #expect(controller.drawings.all == [drawing])
            #expect(controller.drawings.activeTool == .ray)
            #expect(engine.commands.isEmpty)
        }
    }
}
