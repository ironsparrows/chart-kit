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
    @Test func `the screenshot button shares a PNG of the chart`() async throws {
        let shared = SharedItems()
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(
            ChartController(
                dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour,
                configuration: ChartConfiguration(share: { shared.items.append($0) })))
        await controller.start()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)

        try await engine.debugClickScreenshotButton()
        try await until { !shared.items.isEmpty }
        let item = try #require(shared.items.first)
        #expect(item.image.width > 0 && item.image.height > 0)
        #expect(item.suggestedName == "DEMO 60")
    }

    @Test func `a screenshot is an image of the chart`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }

        let image = try await controller.screenshot()
        #expect(image.width > 0 && image.height > 0)
    }

    @Test func `copy then paste of a drawing goes through the system clipboard`() async throws {
        let pasteboard = PlatformPasteboard.withUniqueName()
        defer {
            #if canImport(UIKit)
            UIPasteboard.remove(withName: pasteboard.name)
            #else
            pasteboard.releaseGlobally()
            #endif
        }
        let bars = [Bar].hourly(count: 300)
        let source = MemorySource(name: "mem", bars: bars)
        let controller = chart(
            ChartController(
                engine: VelaEngine(pasteboard: pasteboard), dataSources: [source], symbol: "MEM:DEMO",
                timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let anchors = [ChartPoint(time: bars[250].time, price: 120), ChartPoint(time: bars[290].time, price: 130)]
        let id = try await controller.drawings.add(.trendLine, at: anchors)
        let webView = try #require(controller.engine.platformView as? WKWebView)
        func run(_ script: String, arguments: [String: Any] = [:]) async throws {
            _ = try await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page)
        }

        try await run("chartkit.debug.workspace.chart.drawings.copyToClipboard([id])", arguments: ["id": id.rawValue])
        try await until { pasteboard.text?.contains("trendline") == true }
        let copied = try #require(pasteboard.text)

        // Text that holds no drawings pastes nothing; the drawings copied before come back from the clipboard.
        pasteboard.text = "not drawings"
        try await run("chartkit.debug.workspace.chart.drawings.paste()")
        pasteboard.text = copied
        try await run("chartkit.debug.workspace.chart.drawings.paste()")
        try await until { controller.drawings.all.count == 2 }
        try await untilPageMessagesHandled(controller)
        #expect(controller.drawings.all.count == 2)
        let pasted = try #require(controller.drawings.all.first { $0.id != id })
        #expect(pasted.tool == .trendLine)
        #expect(pasted.anchors == anchors)
    }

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
        let hash = await icons.register(iconURL)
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
