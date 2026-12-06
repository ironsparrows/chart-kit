import ChartKit
import Foundation
import Testing

@testable import ChartKit

extension ChartControllerTests {
    @Suite("Viewport") @MainActor struct Viewport {
        @Test func `each change sends its one command`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            let range = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 60)
            try await controller.viewport.show(range)
            try await controller.viewport.show(.oneMonth)
            try await controller.viewport.scroll(by: -5)
            try await controller.viewport.scrollToLatest()
            #expect(
                engine.commands == [
                    .showRange(range), .showPreset(.oneMonth), .scroll(bars: -5), .scrollToLatest,
                ])
        }

        @Test func `presets use the chart's labels`() {
            #expect(VisibleRangePreset.yearToDate.rawValue == "YTD")
            #expect(VisibleRangePreset.all.rawValue == "ALL")
        }

        @Test func `the visible range follows the engine`() async {
            let (controller, engine) = await ChartControllerTests.started()
            let range = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 60)
            engine.emit(.visibleRangeChanged(range))
            await engine.settle()
            #expect(controller.viewport.visibleRange == range)
        }
    }
}
