import Foundation
import Testing
import WebKit
@testable import ChartKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension VelaEngineTests {
    // MARK: - Screenshots

    @Test func `the screenshot button shares a PNG of the chart`() async throws {
        let shared = SharedItems()
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(
            ChartController(
                dataSource: source, symbol: "MEM:DEMO", timeframe: .fourHours,
                configuration: ChartConfiguration(share: { shared.items.append($0) })))
        await controller.start()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)

        try await engine.debugClickScreenshotButton()
        try await until { !shared.items.isEmpty }
        let item = try #require(shared.items.first)
        #expect(item.image.width > 0 && item.image.height > 0)
        #expect(item.suggestedName == "DEMO 4h")
    }

    @Test func `a screenshot is an image of the chart`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }

        let image = try await controller.screenshot()
        #expect(image.width > 0 && image.height > 0)
    }

    @Test func `a screenshot of a stopped chart fails as not started`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }

        controller.engine.stop()
        let error = await #expect(throws: ChartError.self) { try await controller.screenshot() }
        #expect(error?.code == .notStarted)
    }

    // MARK: - Clipboard

    @Test func `copy then paste of a drawing goes through the system clipboard`() async throws {
        let clipboard = try await ClipboardChart(test: self)
        defer { clipboard.releasePasteboard() }

        try await clipboard.copy()
        #expect(clipboard.pasteboard.plainText == clipboard.pasteboard.chartDrawings)
        try await clipboard.paste()
        try await until { clipboard.controller.drawings.all.count == 2 }
        let pasted = try #require(clipboard.controller.drawings.all.first { $0.id != clipboard.drawing })
        #expect(pasted.tool == .trendLine)
        #expect(pasted.anchors == clipboard.anchors)
    }

    @Test func `text copied elsewhere is never read`() async throws {
        let clipboard = try await ClipboardChart(test: self)
        defer { clipboard.releasePasteboard() }
        try await clipboard.copy()
        let copied = try #require(clipboard.pasteboard.chartDrawings)

        // The very text the chart wrote, but as plain text only, as another app would copy it.
        clipboard.pasteboard.placePlainText(copied)
        try await clipboard.paste()
        clipboard.pasteboard.chartDrawings = copied
        try await clipboard.paste()
        try await until { clipboard.controller.drawings.all.count == 2 }
        try await untilPageMessagesHandled(clipboard.controller)
        #expect(clipboard.controller.drawings.all.count == 2)
    }

    @Test func `malformed copied drawings paste nothing and leave undo working`() async throws {
        let clipboard = try await ClipboardChart(test: self)
        defer { clipboard.releasePasteboard() }

        clipboard.pasteboard.chartDrawings = #"""
            {"kind":"chartkit.drawings","drawings":[42,null,"x",[],{"type":7},{"anchors":[]},\#
            {"type":"trendline","anchors":"x"}]}
            """#
        try await clipboard.paste()
        try await untilPageMessagesHandled(clipboard.controller)
        // Each add is an undo step of its own, so undo takes back only the second.
        let drawings = clipboard.controller.drawings
        let first = try await drawings.add(.horizontalLine, at: [clipboard.anchors[0]])
        try await drawings.add(.horizontalLine, at: [clipboard.anchors[1]])
        try await until { drawings.all.count == 3 }
        try await drawings.undo()
        try await until { drawings.all.count == 2 }
        try await untilPageMessagesHandled(clipboard.controller)
        #expect(Set(drawings.all.map(\.id)) == [clipboard.drawing, first])
    }

    @Test func `a drawing copied on one symbol pastes onto another`() async throws {
        let clipboard = try await ClipboardChart(test: self)
        defer { clipboard.releasePasteboard() }
        try await clipboard.copy()

        clipboard.controller.symbol = "MEM:OTHER"
        try await until { clipboard.controller.phase == .ready && clipboard.controller.drawings.all.isEmpty }
        try await clipboard.paste()
        try await until { clipboard.controller.drawings.all.count == 1 }
        #expect(clipboard.controller.symbol == "MEM:OTHER")
        #expect(clipboard.controller.drawings.all.first?.anchors == clipboard.anchors)
    }

    @Test func `the clipboard still works after a snapshot is restored`() async throws {
        let clipboard = try await ClipboardChart(test: self)
        defer { clipboard.releasePasteboard() }
        let snapshot = try await clipboard.controller.snapshot()
        try await clipboard.controller.restore(snapshot)
        try await untilPageMessagesHandled(clipboard.controller)

        try await clipboard.copy()
        try await clipboard.paste()
        try await until { clipboard.controller.drawings.all.count == 2 }
    }

    // MARK: - Icons

    @Test func `a symbol icon is served through the bundle scheme`() async throws {
        let iconURL = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(iconURL, with: .init(contentType: "image/png", body: .onePixelPNG))
        let directory = FileManager.default.temporaryDirectory.appending(
            path: "VelaEngineIcons-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let icons = IconCache(session: StubURLProtocol.session(), directory: directory)
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        source.listedSymbols = [SymbolInfo(symbol: "MEM:DEMO", name: "Demo", iconURL: iconURL)]
        let controller = chart(
            ChartController(
                engine: VelaEngine(icons: icons), dataSources: [source], symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let webView = try #require(controller.engine.platformView as? WKWebView)

        var icon: String?
        try await until {
            icon = try await webView.callAsyncJavaScript(
                "return chartkit.debug.workspace.chart.data.symbolIcon('MEM:DEMO') ?? null", contentWorld: .page)
                as? String
            return icon != nil
        }
        let hash = try #require(await icons.register(iconURL))
        #expect(icon == "chartkit://icons/\(hash)")

        // Vela loads icons as anonymous cross-origin images, so they can be drawn into a screenshot.
        let width = try await webView.callAsyncJavaScript(
            """
            const image = new Image();
            image.crossOrigin = 'anonymous';
            image.src = icon;
            await image.decode();
            return image.naturalWidth;
            """, arguments: ["icon": try #require(icon)], contentWorld: .page)
        #expect(width as? Int == 1)
        #expect(StubURLProtocol.requests(to: iconURL) == 1)
    }
}

/// The share items a chart handed to its configuration.
@MainActor private final class SharedItems {
    var items: [ChartShareItem] = []
}

/// A ready chart on a pasteboard of its own, holding one trend line.
@MainActor private struct ClipboardChart {
    let pasteboard = PlatformPasteboard.withUniqueName()
    let controller: ChartController
    let drawing: Drawing.ID
    let anchors: [ChartPoint]
    private let webView: WKWebView

    init(test: VelaEngineTests) async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = test.chart(
            ChartController(
                engine: VelaEngine(pasteboard: pasteboard), dataSources: [MemorySource(name: "mem", bars: bars)],
                symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let anchors = [ChartPoint(time: bars[250].time, price: 120), ChartPoint(time: bars[290].time, price: 130)]
        drawing = try await controller.drawings.add(.trendLine, at: anchors)
        try await until { controller.drawings.all.count == 1 }
        webView = try #require(controller.engine.platformView as? WKWebView)
        self.controller = controller
        self.anchors = anchors
    }

    /// Copies the trend line, as Vela's shortcut does, and waits until it is on the pasteboard.
    func copy() async throws {
        _ = try await webView.callAsyncJavaScript(
            "chartkit.debug.workspace.chart.drawings.copyToClipboard([id])", arguments: ["id": drawing.rawValue],
            contentWorld: .page)
        try await until { pasteboard.chartDrawings?.contains("trendline") == true }
    }

    /// Pastes, as Vela's shortcut does.
    func paste() async throws {
        _ = try await webView.callAsyncJavaScript(
            "chartkit.debug.workspace.chart.drawings.paste()", contentWorld: .page)
    }

    func releasePasteboard() {
        #if canImport(UIKit)
        UIPasteboard.remove(withName: pasteboard.name)
        #else
        pasteboard.releaseGlobally()
        #endif
    }
}

private extension PlatformPasteboard {
    /// The plain text on the pasteboard.
    var plainText: String? {
        #if canImport(UIKit)
        string
        #else
        string(forType: .string)
        #endif
    }

    /// Replaces the pasteboard's contents with plain text alone.
    func placePlainText(_ text: String) {
        #if canImport(UIKit)
        string = text
        #else
        clearContents()
        setString(text, forType: .string)
        #endif
    }
}
