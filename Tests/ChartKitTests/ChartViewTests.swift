import ChartKitCore
import SwiftUI
import Testing

@testable import ChartKit

@Suite("Chart view")
struct ChartViewTests {
    #if os(macOS)
    @Test func `the view reuses the controller's platform view across rebuilds`() {
        let engine = RecordingEngine()
        let controller = ChartController(engine: engine, symbol: "MEM:X", timeframe: .oneHour)
        for _ in 0..<2 {
            let host = NSHostingView(rootView: ChartView(controller))
            host.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
            host.layoutSubtreeIfNeeded()
            #expect(Self.contains(engine.platformView, in: host))
        }
    }

    private static func contains(_ target: NSView, in root: NSView) -> Bool {
        root.subviews.contains { $0 === target || contains(target, in: $0) }
    }
    #endif

    @Test func `a color converts to its sRGB components`() {
        let color = ChartColor(Color(.sRGB, red: 0.25, green: 0.5, blue: 0.75, opacity: 0.5))
        #expect(abs(color.red - 0.25) < 0.01)
        #expect(abs(color.green - 0.5) < 0.01)
        #expect(abs(color.blue - 0.75) < 0.01)
        #expect(abs(color.opacity - 0.5) < 0.01)
    }
}
