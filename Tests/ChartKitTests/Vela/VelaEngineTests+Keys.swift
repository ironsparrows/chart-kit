import Foundation
import Testing
import WebKit
@testable import ChartKit

extension VelaEngineTests {
    nonisolated static let drawingTools: [DrawingTool] = [
        .trendLine, .ray, .extendedLine, .horizontalLine, .verticalLine, .rectangle, .ellipse, .arrow, .polyline,
        .freehand, .text, .callout, .fibRetracement, .fibExtension, .position,
    ]

    nonisolated static let presets: [VisibleRangePreset] = [
        .oneDay, .oneWeek, .oneMonth, .threeMonths, .sixMonths, .oneYear, .fiveYears, .yearToDate, .all,
    ]

    @Test func `every drawing tool is one Vela knows`() async throws {
        let webView = try await keysChart()
        for tool in Self.drawingTools {
            let known = try await webView.callAsyncJavaScript(
                "return Vela.getDrawingType(tool) != null", arguments: ["tool": tool.rawValue], contentWorld: .page)
            #expect(known as? Bool == true, "\(tool.rawValue)")
        }
    }

    @Test func `every visible range preset brings the newest bar into view`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = chart(
            ChartController(dataSource: MemorySource(name: "mem", bars: bars), symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let narrow = DateInterval(start: bars[10].time, end: bars[20].time)

        for preset in Self.presets {
            try await controller.viewport.show(narrow)
            try await until { controller.visibleRange?.end == narrow.end }
            try await controller.viewport.show(preset)
            // Vela turns a preset it does not know into an empty range, which never ends at the newest bar.
            try await until { controller.visibleRange?.end == bars[299].time }
        }
    }

    /// The web view of a started chart, ready.
    private func keysChart() async throws -> WKWebView {
        let controller = chart(
            ChartController(
                dataSource: MemorySource(name: "mem", bars: .hourly(count: 100)), symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        return try #require(controller.engine.platformView as? WKWebView)
    }
}
