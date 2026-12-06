import ChartKitCore
import Foundation
import Testing
import WebKit
@testable import ChartKit

extension VelaEngineTests {
    @Test func `adding RSI returns an id and the list shows it with Vela's schema`() async throws {
        let controller = try await readyChart()
        let id = try await controller.indicators.add(.rsi())
        let rsi = try await indicator(id, in: controller)
        #expect(rsi.kind == .rsi)
        #expect(rsi.inputs["length"] == .int(14))
        let overbought = try #require(rsi.schema.first { $0.key == "overbought" })
        #expect(overbought.kind == .double)
        #expect(overbought.defaultValue == .double(70))
        #expect(overbought.range == 0...100)

        let catalog = try await controller.indicators.catalog()
        let descriptor = try #require(catalog.first { $0.kind == .rsi })
        #expect(descriptor.inputs.first { $0.key == "overbought" } == overbought)
    }

    @Test(arguments: IndicatorFactory.allCases)
    func `each typed factory's inputs are accepted by Vela`(factory: IndicatorFactory) async throws {
        let spec = factory.spec
        let controller = try await readyChart()
        let id = try await controller.indicators.add(spec)
        let added = try await indicator(id, in: controller)
        #expect(added.kind == spec.kind)
        // Vela keeps a value under a key it does not declare, so the keys are checked against its schema too.
        #expect(Set(spec.inputs.keys).isSubset(of: added.schema.map(\.key)))
        #expect(added.inputs.filter { spec.inputs.keys.contains($0.key) } == spec.inputs)
    }

    @Test func `a drawing added from Swift appears in the list and can be removed`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await readyChart(bars: bars)
        let anchors = [ChartPoint(time: bars[250].time, price: 120), ChartPoint(time: bars[290].time, price: 130)]
        let id = try await controller.drawings.add(.trendLine, at: anchors)
        try await until { controller.drawings.all.contains { $0.id == id } }
        let drawing = try #require(controller.drawings.all.first { $0.id == id })
        #expect(drawing.tool == .trendLine)
        #expect(drawing.pane == .price)
        #expect(drawing.anchors == anchors)
        #expect(!drawing.isLocked)
        #expect(drawing.isVisible)

        try await controller.drawings.remove(id)
        try await until { controller.drawings.all.isEmpty }
    }

    @Test func `beginning a drawing sets the active tool`() async throws {
        let controller = try await readyChart()
        try await controller.drawings.begin(.trendLine)
        try await until { controller.drawings.activeTool == .trendLine }
        try await controller.drawings.cancel()
        try await until { controller.drawings.activeTool == nil }
    }

    @Test func `the catalog lists at least sma, ema, rsi, macd, bollinger-bands and vwap`() async throws {
        let controller = try await readyChart()
        let kinds = Set(try await controller.indicators.catalog().map(\.kind))
        #expect(kinds.isSuperset(of: [.sma, .ema, .rsi, .macd, .bollingerBands, .vwap]))
    }

    @Test func `showing a range moves the visible range`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await readyChart(bars: bars)
        try await until { controller.visibleRange != nil }
        let target = DateInterval(start: bars[100].time, end: bars[150].time)
        try await controller.viewport.show(target)
        try await until { controller.visibleRange == target }
    }

    @Test func `removing a study pane removes its indicator`() async throws {
        let controller = try await readyChart()
        let id = try await controller.indicators.add(.rsi())
        try await until { controller.panes.all.contains { $0.kind == .study && $0.indicators.contains(id) } }
        let pane = try #require(controller.panes.all.first { $0.indicators.contains(id) })

        try await controller.panes.remove(pane.id)
        try await until {
            !controller.indicators.all.contains { $0.id == id } && !controller.panes.all.contains { $0.id == pane.id }
        }
    }

    @Test func `indicator changes reach Vela`() async throws {
        let controller = try await readyChart()
        let id = try await controller.indicators.add(.sma())

        try await controller.indicators.update(id, inputs: ["length": .int(50)])
        try await until { controller.indicators.all.first { $0.id == id }?.inputs["length"] == .int(50) }
        try await controller.indicators.setVisible(id, false)
        try await until { controller.indicators.all.first { $0.id == id }?.isVisible == false }
        try await controller.indicators.move(id, to: .newPane)
        try await until { controller.panes.all.contains { $0.kind == .study && $0.indicators.contains(id) } }
        try await controller.indicators.move(id, to: .pane(.price))
        try await until { controller.indicators.all.first { $0.id == id }?.pane == .price }
        try await controller.indicators.remove(id)
        try await until { !controller.indicators.all.contains { $0.id == id } }
    }

    @Test func `drawing changes reach Vela and can be undone`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await readyChart(bars: bars)
        let first = [ChartPoint(time: bars[250].time, price: 120), ChartPoint(time: bars[290].time, price: 130)]
        let moved = [ChartPoint(time: bars[260].time, price: 110), ChartPoint(time: bars[280].time, price: 115)]
        let id = try await controller.drawings.add(.trendLine, at: first)
        func drawing() -> Drawing? { controller.drawings.all.first { $0.id == id } }

        try await controller.drawings.move(id, to: moved)
        try await until { drawing()?.anchors == moved }
        try await controller.drawings.undo()
        try await until { drawing()?.anchors == first }
        try await controller.drawings.redo()
        try await until { drawing()?.anchors == moved }
        try await controller.drawings.setLocked(id, true)
        try await until { drawing()?.isLocked == true }
        try await controller.drawings.setVisible(id, false)
        try await until { drawing()?.isVisible == false }
        try await controller.drawings.removeAll()
        try await until { controller.drawings.all.isEmpty }
    }

    @Test func `pane changes reach Vela`() async throws {
        let controller = try await readyChart()
        let rsi = try await controller.indicators.add(.rsi()), macd = try await controller.indicators.add(.macd())
        func pane(of id: Indicator.ID) -> Pane? { controller.panes.all.first { $0.indicators.contains(id) } }
        try await until { pane(of: rsi)?.kind == .study && pane(of: macd)?.kind == .study }
        let rsiPane = try #require(pane(of: rsi)).id, macdPane = try #require(pane(of: macd)).id

        try await controller.panes.setCollapsed(rsiPane, true)
        try await until { pane(of: rsi)?.isCollapsed == true }
        try await controller.panes.setHeightWeight(macdPane, 2)
        try await until { pane(of: macd)?.heightWeight == 2 }
        try await controller.panes.move(macdPane, .up)
        try await until { controller.panes.all.map(\.id) == [.price, macdPane, rsiPane] }
    }

    @Test func `presets and scrolling to the latest bar move the visible range`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await readyChart(bars: bars)
        try await controller.viewport.show(DateInterval(start: bars[10].time, end: bars[60].time))
        try await until { controller.visibleRange?.end == bars[60].time }

        try await controller.viewport.scrollToLatest()
        try await until { controller.visibleRange?.end == bars[299].time }
        try await controller.viewport.show(.oneDay)
        try await until { controller.visibleRange?.start == bars[275].time && controller.visibleRange?.end == bars[299].time }
    }

    @Test func `scrolling to the latest bar keeps the visible width when the newest bar is old`() async throws {
        let bars = [Bar].hourly(count: 300, ending: Date().addingTimeInterval(-7 * 86_400))
        let controller = try await readyChart(bars: bars)
        try await controller.viewport.show(DateInterval(start: bars[10].time, end: bars[60].time))
        try await until { controller.visibleRange?.end == bars[60].time }

        try await controller.viewport.scrollToLatest()
        try await until { controller.visibleRange == DateInterval(start: bars[249].time, end: bars[299].time) }
    }

    @Test func `hollow candles draw outlined bodies until the style changes`() async throws {
        let controller = try await readyChart(style: .hollowCandles)
        var look = try await candleLook(in: controller)
        #expect(look.style == "candles")
        #expect(look.body == false)
        #expect(look.border == true)

        controller.seriesStyle = .candles
        try await until { controller.pendingCommands == 0 }
        look = try await candleLook(in: controller)
        #expect(look.body == true)
        #expect(look.border == false)

        controller.seriesStyle = .area
        try await until { controller.pendingCommands == 0 }
        #expect(try await candleLook(in: controller).style == "area")
    }

    @Test func `hollow candles fill again after a style is picked in the chart`() async throws {
        let controller = try await readyChart(style: .hollowCandles)
        let webView = try #require(controller.engine.platformView as? WKWebView)
        _ = try await webView.callAsyncJavaScript(
            """
            const renderer = chartkit.debug.workspace.chart.renderer;
            renderer.set('priceStyle', 'bars');
            renderer.set('priceStyle', 'candles');
            """, contentWorld: .page)
        try await until { controller.seriesStyle == .candles }
        let look = try await candleLook(in: controller)
        #expect(look.body == true)
        #expect(look.border == false)
    }

    @Test func `candles keep the candle look set in the chart`() async throws {
        let controller = try await readyChart()
        let webView = try #require(controller.engine.platformView as? WKWebView)
        _ = try await webView.callAsyncJavaScript(
            "chartkit.debug.workspace.chart.renderer.applyConfig({candles: {bodyVisible: true, borderVisible: true}})",
            contentWorld: .page)

        controller.seriesStyle = .hollowCandles
        try await until { controller.pendingCommands == 0 }
        var look = try await candleLook(in: controller)
        #expect(look.body == false)
        #expect(look.border == true)

        controller.seriesStyle = .candles
        try await until { controller.pendingCommands == 0 }
        look = try await candleLook(in: controller)
        #expect(look.body == true)
        #expect(look.border == true)
    }

    @Test func `the theme and scrolling reach Vela without an error`() async throws {
        let controller = try await readyChart()
        let engine = try #require(controller.engine as? VelaEngine)
        #expect(try await engine.perform(.setTheme(.builtIn("light"))) == EngineReply.none)
        #expect(try await engine.perform(.scroll(bars: -20)) == EngineReply.none)
    }

    @Test(arguments: CommandMistake.allCases)
    func `a command naming nothing on the chart is an engine error`(mistake: CommandMistake) async throws {
        let controller = try await readyChart()
        let engine = try #require(controller.engine as? VelaEngine)
        let error = await #expect(throws: ChartError.self) { try await engine.perform(mistake.command) }
        #expect(error?.code == .engine)
        #expect(error?.message.hasSuffix(mistake.message) == true, "\(error?.message ?? "")")
    }

    /// A started chart over `bars`, painted and ready.
    private func readyChart(
        bars: [Bar] = .hourly(count: 300), style: SeriesStyle = .candles
    ) async throws -> ChartController {
        let source = MemorySource(name: "mem", bars: bars)
        let controller = chart(
            ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour, seriesStyle: style))
        await controller.start()
        try await until { controller.phase == .ready }
        return controller
    }

    /// Vela's price style and whether its candles draw bodies and borders.
    private func candleLook(in controller: ChartController) async throws -> (style: String?, body: Bool?, border: Bool?) {
        let webView = try #require(controller.engine.platformView as? WKWebView)
        let look = try #require(
            try await webView.callAsyncJavaScript(
                """
                const renderer = chartkit.debug.workspace.chart.renderer;
                const { bodyVisible, borderVisible } = renderer.getConfig().candles;
                return { style: renderer.get('priceStyle'), body: bodyVisible, border: borderVisible };
                """, contentWorld: .page) as? [String: Any])
        return (look["style"] as? String, look["body"] as? Bool, look["border"] as? Bool)
    }

    /// Waits until the indicator `id` is in the controller's list, and returns it.
    private func indicator(_ id: Indicator.ID, in controller: ChartController) async throws -> Indicator {
        try await until { controller.indicators.all.contains { $0.id == id } }
        return try #require(controller.indicators.all.first { $0.id == id })
    }
}

/// Each typed indicator factory, with inputs that differ from Vela's defaults.
nonisolated enum IndicatorFactory: CaseIterable, Sendable {
    case sma, ema, rsi, macd, bollingerBands, vwap, volume

    @MainActor var spec: IndicatorSpec {
        switch self {
        case .sma: .sma(length: 21, source: .high)
        case .ema: .ema(length: 34, source: .low)
        case .rsi: .rsi(length: 7, source: .hl2)
        case .macd: .macd(fast: 8, slow: 21, signal: 5)
        case .bollingerBands: .bollingerBands(length: 30, deviations: 2.5)
        case .vwap: .vwap
        case .volume: .volume
        }
    }
}

/// A command that names something the chart does not have, and the error the page throws for it.
nonisolated enum CommandMistake: CaseIterable, Sendable {
    case unknownIndicator, unknownIndicatorKind, unknownDrawing, unknownTool, unknownPane, pricePane

    @MainActor var command: EngineCommand {
        switch self {
        case .unknownIndicator: .removeIndicator("nope")
        case .unknownIndicatorKind: .addIndicator(.named("nope"))
        case .unknownDrawing: .removeDrawing("nope")
        case .unknownTool: .beginDrawing("nope")
        case .unknownPane: .setPaneCollapsed("nope", true)
        case .pricePane: .removePane(.price)
        }
    }

    var message: String {
        switch self {
        case .unknownIndicator: "No indicator nope"
        case .unknownIndicatorKind: "Unknown indicator nope"
        case .unknownDrawing: "No drawing nope"
        case .unknownTool: "Unknown drawing tool nope"
        case .unknownPane: "No pane nope"
        case .pricePane: "The price pane cannot be removed."
        }
    }
}
