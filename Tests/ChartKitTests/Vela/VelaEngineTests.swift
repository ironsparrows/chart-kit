import Foundation
import Testing
import WebKit
@testable import ChartKit

@Suite("Vela engine", .timeLimit(.minutes(1)))
@MainActor struct VelaEngineTests {
    @Test func `the chart loads history from Swift`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 3_000))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        #expect(source.requests.first?.range.limit == 500)
        #expect(source.requests.first?.symbol == "MEM:DEMO")
        #expect(source.requests.first?.timeframe == .oneHour)
    }

    @Test func `two sources share one chart and switching needs no reload`() async throws {
        let a = MemorySource(name: "a", bars: .hourly(count: 200)), b = MemorySource(name: "b", bars: .hourly(count: 200))
        let controller = chart(ChartController(dataSources: [a, b], symbol: "A:X", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let view = controller.engine.platformView
        let webView = try #require(view as? WKWebView)
        _ = try await webView.callAsyncJavaScript("window.marker = 'kept'", contentWorld: .page)

        controller.symbol = "B:X"
        try await until { b.requests.contains { $0.symbol == "B:X" } }
        try await until { controller.phase == .ready }

        #expect(controller.engine.platformView === view)
        #expect(try await webView.callAsyncJavaScript("return window.marker", contentWorld: .page) as? String == "kept")
        #expect(controller.symbol == "B:X")
    }

    @Test func `a bare symbol loads from the first source`() async throws {
        let first = MemorySource(name: "first", bars: .hourly(count: 50)), second = MemorySource(name: "second")
        let controller = chart(ChartController(dataSources: [first, second], symbol: "DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        #expect(first.requests.first?.symbol == "FIRST:DEMO")
        #expect(second.requests.isEmpty)
    }

    @Test func `an unavailable timeframe ends loading`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 10))
        source.error = MarketDataError.timeframeUnavailable(finest: .oneDay, suggested: .oneDay)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        // Vela asks again at the suggested timeframe, which the source cannot serve either, and reports the switch
        // after that load ends.
        try await until { source.requests.count == 2 && controller.timeframe == .oneDay }
        try await untilPageMessagesHandled(controller)
        #expect(source.requests.map(\.timeframe) == [.oneHour, .oneDay])
        // An unavailable timeframe is no failure: Vela shows its own notice over the empty chart.
        #expect(controller.phase == .ready)
    }

    @Test func `a source error is reported`() async throws {
        let source = MemorySource(name: "mem")
        source.error = URLError(.notConnectedToInternet)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()
        let failure = try #require(await failures.next())
        #expect(failure.source == "mem")
        #expect(failure.symbol == "MEM:DEMO")
        #expect(failure.timeframe == .oneHour)
        #expect((failure.error as? URLError)?.code == .notConnectedToInternet)
    }

    @Test func `the Vela mark is visible on the chart`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let webView = try #require(controller.engine.platformView as? WKWebView)
        let visible = try await webView.callAsyncJavaScript(
            """
            return [...document.querySelectorAll('.vela-attribution')].some((mark) => {
                const box = mark.getBoundingClientRect(), style = getComputedStyle(mark);
                return box.width > 0 && box.height > 0 && style.display !== 'none' && style.visibility !== 'hidden'
                    && Number(style.opacity) > 0 && /vela/i.test(mark.getAttribute('aria-label'));
            });
            """, contentWorld: .page)
        #expect(visible as? Bool == true)
    }

    @Test func `reloading starts the chart again in the same view`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let view = controller.engine.platformView
        let firstLoads = source.requests.count

        await controller.reload()
        try await until { controller.phase == .ready && source.requests.count > firstLoads }
        #expect(source.requests[firstLoads].range.limit == 500)
        #expect(controller.engine.platformView === view)
    }

    @Test func `the engine names itself and its Vela version`() {
        let engine = VelaEngine()
        #expect(engine.name == "vela")
        #expect(VelaEngine.version == "0.11.1")
    }

    @Test func `the visible range reaches the controller`() async throws {
        let bars = [Bar].hourly(count: 200)
        let source = MemorySource(name: "mem", bars: bars)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        try await until { controller.visibleRange != nil }
        let range = try #require(controller.visibleRange)
        #expect(range.duration > 0)
        #expect(range.intersects(DateInterval(start: bars[0].time, end: bars[199].time)))
    }

    @Test func `pushed live bars reach the chart`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 200))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)
        let webView = try #require(engine.platformView as? WKWebView)
        var id: Int?
        while id == nil {
            id = try await webView.callAsyncJavaScript(
                "return [...chartkit.debug.subscriptions.keys()][0] ?? null", contentWorld: .page) as? Int
            if id == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        _ = try await webView.callAsyncJavaScript(
            "chartkit.debug.workspace.chart.on('bar', (bar) => { window.lastBar = bar })", contentWorld: .page)

        let forming = [Bar].hourly(count: 1)[0].time
        try await engine.push([(id: try #require(id), bars: [Bar(time: forming, open: 1, high: 500, low: 1, close: 499, volume: 9)])])

        let close = try await webView.callAsyncJavaScript("return window.lastBar?.close ?? null", contentWorld: .page)
        #expect(close as? Double == 499)
    }

    @Test func `releasing the controller releases the engine and its web view`() async throws {
        weak var engine: (any ChartEngine)?
        weak var webView: PlatformView?
        do {
            let source = MemorySource(name: "mem", bars: .hourly(count: 100))
            let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
            await controller.start()
            try await until { controller.phase == .ready }
            engine = controller.engine
            webView = controller.engine.platformView
        }
        try await until(timeout: .seconds(5)) { engine == nil && webView == nil }
    }

    @Test func `releasing the controller cancels a slow history request`() async throws {
        weak var engine: (any ChartEngine)?
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        source.holdsRequests = true
        do {
            let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
            await controller.start()
            try await until { !source.requests.isEmpty }
            engine = controller.engine
        }
        try await until(timeout: .seconds(5)) { engine == nil }
    }

    /// Gives the chart a size, as a view on screen would have.
    func chart(_ controller: ChartController) -> ChartController {
        controller.engine.platformView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        return controller
    }

    /// Waits until the controller has handled every message the page posted before this call: the page posts a tap
    /// after them, and messages arrive in the order the page posted them.
    func untilPageMessagesHandled(_ controller: ChartController) async throws {
        var taps = controller.taps().makeAsyncIterator()
        let webView = try #require(controller.engine.platformView as? WKWebView)
        _ = try await webView.callAsyncJavaScript(
            "chartkit.post({ kind: 'tap', time: null, price: null, paneId: null })", contentWorld: .page)
        _ = await taps.next()
    }
}
