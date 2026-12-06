import Foundation
import Testing
import WebKit
@testable import ChartKit

extension VelaEngineTests {
    @Test func `drawings stay with their symbol`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), symbol: "MEM:A")
        let anchors = trendLine(over: bars)
        _ = try await controller.drawings.add(.trendLine, at: anchors)
        try await until { controller.drawings.all.count == 1 }

        controller.symbol = "MEM:B"
        try await until { controller.drawings.all.isEmpty }
        controller.symbol = "MEM:A"
        try await until { controller.drawings.all.map(\.anchors) == [anchors] }
    }

    @Test func `the snapshot's document holds every symbol's drawings`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), symbol: "MEM:A")
        _ = try await controller.drawings.add(.trendLine, at: trendLine(over: bars))
        try await until { controller.drawings.all.count == 1 }
        controller.symbol = "MEM:B"
        try await until { controller.drawings.all.isEmpty }
        _ = try await controller.drawings.add(.trendLine, at: trendLine(over: bars))
        _ = try await controller.drawings.add(.horizontalLine, at: [ChartPoint(time: bars[280].time, price: 125)])

        let snapshot = try await controller.snapshot()
        #expect(snapshot.engine == "vela")
        #expect(snapshot.engineVersion == VelaEngine.version)
        #expect(drawingCount(in: snapshot, of: "MEM:A") == 1)
        #expect(drawingCount(in: snapshot, of: "MEM:B") == 2)
    }

    @Test func `a snapshot restores the market, indicators and drawings in a fresh chart`() async throws {
        let bars = [Bar].hourly(count: 300)
        let snapshot = try await savedChart(bars: bars, symbol: "MEM:B", timeframe: .fourHours)

        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), symbol: "MEM:C")
        try await controller.restore(snapshot)
        try await until {
            controller.symbol == "MEM:B" && controller.timeframe == .fourHours
                && controller.indicators.all.contains { $0.kind == .rsi } && controller.drawings.all.count == 1
        }
        #expect(controller.drawings.all.first?.anchors == trendLine(over: bars))
    }

    @Test func `a restored chart loads the restored market first`() async throws {
        let bars = [Bar].hourly(count: 300)
        let snapshot = try await savedChart(bars: bars, symbol: "MEM:B", timeframe: .oneHour)

        let source = MemorySource(name: "mem", bars: bars)
        let controller = try await stateChart(
            source, symbol: "MEM:A", configuration: ChartConfiguration(stateStore: InMemoryStateStore(stored: snapshot)))
        #expect(controller.restoredFromStore)
        #expect(source.requests.first?.symbol == "MEM:B")
        try await until { controller.symbol == "MEM:B" && controller.drawings.all.count == 1 }
    }

    @Test func `a restored start is ready only once the restored market has loaded`() async throws {
        let bars = [Bar].hourly(count: 300)
        let snapshot = try await savedChart(bars: bars, symbol: "MEM:B", timeframe: .oneHour)
        let source = MemorySource(name: "mem", bars: bars)
        source.gatesRequests = true
        let engine = VelaEngine()
        engine.platformView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let log = EventLog(engine.events)

        try await engine.start(
            EngineSetup(
                sources: [source], symbol: "MEM:A", timeframe: .oneHour, seriesStyle: .candles,
                theme: .light, configuration: .init(), snapshot: snapshot))
        try await until { source.requests.count == 1 }
        #expect(source.requests.first?.symbol == "MEM:B")
        #expect(log.readyCount == 0)

        source.gatesRequests = false
        source.releaseRequest()
        try await until { log.readyCount == 1 }
    }

    @Test func `a restored chart shows the saved series style`() async throws {
        let bars = [Bar].hourly(count: 300)
        let hollow = try await stateChart(MemorySource(name: "mem", bars: bars), style: .hollowCandles)
        let snapshot = try await hollow.snapshot()

        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), style: .area)
        try await controller.restore(snapshot)
        try await until { controller.seriesStyle == .hollowCandles }
        let webView = try #require(controller.engine.platformView as? WKWebView)
        let look = try #require(
            try await webView.callAsyncJavaScript(
                """
                const renderer = chartkit.debug.workspace.chart.renderer;
                const { bodyVisible, borderVisible } = renderer.getConfig().candles;
                return [renderer.get('priceStyle'), bodyVisible, borderVisible].join(' ');
                """, contentWorld: .page) as? String)
        #expect(look == "candles false true")

        // The look hollow candles replaced was saved with them, so plain candles fill again.
        controller.seriesStyle = .candles
        try await until { controller.pendingCommands == 0 }
        let filled = try await webView.callAsyncJavaScript(
            "return chartkit.debug.workspace.chart.renderer.getConfig().candles.bodyVisible", contentWorld: .page)
        #expect(filled as? Bool == true)
    }

    @Test func `a restored chart keeps the colors of its own theme`() async throws {
        let bars = [Bar].hourly(count: 300)
        let dark = try await stateChart(MemorySource(name: "mem", bars: bars), theme: .dark)
        let snapshot = try await dark.snapshot()
        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), theme: .light)
        let webView = try #require(controller.engine.platformView as? WKWebView)
        let background = "return chartkit.debug.workspace.chart.renderer.getConfig().layout.background"
        let light = try await webView.callAsyncJavaScript(background, contentWorld: .page) as? String

        try await controller.restore(snapshot)
        let restored = try await webView.callAsyncJavaScript(background, contentWorld: .page) as? String
        #expect(restored == light)
    }

    @Test func `a drawing made in the chart reaches the state store`() async throws {
        let bars = [Bar].hourly(count: 300)
        let store = InMemoryStateStore()
        let controller = try await stateChart(
            MemorySource(name: "mem", bars: bars), symbol: "MEM:A", configuration: ChartConfiguration(stateStore: store))
        controller.saveDelay = .zero
        _ = try await controller.drawings.add(.trendLine, at: trendLine(over: bars))
        try await until {
            guard let saved = await store.stored else { return false }
            return drawingCount(in: saved, of: "MEM:A") == 1
        }
    }

    @Test func `a killed web content process comes back on the last state`() async throws {
        let bars = [Bar].hourly(count: 300)
        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), symbol: "MEM:A")
        let engine = try #require(controller.engine as? VelaEngine)
        let webView = try #require(engine.platformView as? WKWebView)
        _ = try await controller.drawings.add(.trendLine, at: trendLine(over: bars))
        try await until { engine.lastState.map { drawingCount(in: $0, of: "MEM:A") } == 1 }
        _ = try await webView.callAsyncJavaScript("window.marker = 'killed'", contentWorld: .page)

        terminateWebContent(of: webView)
        try await until { controller.phase == .loading }
        try await until { controller.phase == .ready }
        #expect(try await webView.callAsyncJavaScript("return window.marker ?? null", contentWorld: .page) is NSNull)
        let drawings = try await webView.callAsyncJavaScript(
            "return chartkit.debug.workspace.chart.drawings.all().length", contentWorld: .page)
        #expect(drawings as? Int == 1)
        #expect(controller.symbol == "MEM:A")
    }

    @Test func `a killed web content process cancels the history requests in flight`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        source.holdsRequests = true
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { source.requests.count == 1 }

        terminateWebContent(of: try #require(controller.engine.platformView as? WKWebView))
        try await until(timeout: .seconds(5)) { source.cancelledRequests == 1 }
    }

    @Test func `a web content process that dies while the chart first loads fails the start until it reloads`() async throws {
        let controller = chart(
            ChartController(dataSource: MemorySource(name: "mem", bars: .hourly(count: 300)), symbol: "MEM:DEMO", timeframe: .oneHour))
        let webView = try #require(controller.engine.platformView as? WKWebView)
        let kill = LoadingTrigger(webView, whenLoading: true) { terminateWebContent(of: webView) }

        await controller.start()
        #expect(kill.hasFired)
        #expect(controller.phase.webContentFailure != nil)

        await controller.reload()
        try await until { controller.phase == .ready }
    }

    @Test func `a web content process that dies during a restart fails the chart once`() async throws {
        let engine = VelaEngine()
        engine.platformView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let webView = try #require(engine.platformView as? WKWebView)
        let log = EventLog(engine.events)
        let setup = EngineSetup(
            sources: [MemorySource(name: "mem", bars: .hourly(count: 300))], symbol: "MEM:DEMO", timeframe: .oneHour,
            seriesStyle: .candles, theme: .light, configuration: .init(), snapshot: nil)
        try await engine.start(setup)
        try await until { log.readyCount == 1 }

        let killAgain = LoadingTrigger(webView, whenLoading: true) { terminateWebContent(of: webView) }
        terminateWebContent(of: webView)
        try await until { killAgain.hasFired && !log.failures.isEmpty }
        // Nothing marks the end of a restart that is done reporting, so a second failure gets time to arrive.
        try await Task.sleep(for: .milliseconds(300))
        #expect(log.failures.map(\.code) == [.webContentFailed])

        try await engine.start(setup)
        try await until { log.readyCount == 2 }
    }

    @Test func `a stop right after a death during a restart reports nothing into the next start`() async throws {
        let engine = VelaEngine()
        engine.platformView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let webView = try #require(engine.platformView as? WKWebView)
        let log = EventLog(engine.events)
        let setup = EngineSetup(
            sources: [MemorySource(name: "mem", bars: .hourly(count: 300))], symbol: "MEM:DEMO", timeframe: .oneHour,
            seriesStyle: .candles, theme: .light, configuration: .init(), snapshot: nil)
        try await engine.start(setup)
        try await until { log.readyCount == 1 }

        let killAgainAndStop = LoadingTrigger(webView, whenLoading: true) {
            terminateWebContent(of: webView)
            engine.stop()
        }
        terminateWebContent(of: webView)
        try await until { killAgainAndStop.hasFired }
        try await engine.start(setup)
        try await until { log.readyCount == 2 }
        // Nothing marks the end of a restart the stop cancelled, so a stray failure gets time to arrive.
        try await Task.sleep(for: .milliseconds(300))
        #expect(log.failures.isEmpty)
    }

    @Test func `a web content process that dies again soon after a restart fails the chart until it reloads`() async throws {
        let controller = try await stateChart(MemorySource(name: "mem", bars: .hourly(count: 300)))
        let webView = try #require(controller.engine.platformView as? WKWebView)
        terminateWebContent(of: webView)
        try await until { controller.phase == .loading }
        try await until { controller.phase == .ready }

        terminateWebContent(of: webView)
        try await until(timeout: .seconds(5)) { controller.phase.webContentFailure != nil }

        await controller.reload()
        try await until { controller.phase == .ready }
    }

    @Test func `a stop while a restart loads the page leaves the engine stopped`() async throws {
        let controller = try await stateChart(MemorySource(name: "mem", bars: .hourly(count: 300)))
        let engine = try #require(controller.engine as? VelaEngine)
        let webView = try #require(engine.platformView as? WKWebView)
        // Stops the engine as the restart's page finishes loading, before the restart goes on.
        let stop = LoadingTrigger(webView, whenLoading: false) { engine.stop() }

        terminateWebContent(of: webView)
        try await until { stop.hasFired }
        // Nothing marks a restart that never goes on, so one that wrongly did gets time to start the page.
        try await Task.sleep(for: .milliseconds(500))
        #expect(controller.phase == .loading)
        let started = try await webView.callAsyncJavaScript(
            "return window.chartkit?.debug !== undefined", contentWorld: .page)
        #expect(started as? Bool == false)
    }

    @Test func `releasing the controller during a restart releases the engine and its web view`() async throws {
        weak var engine: (any ChartEngine)?
        weak var webView: PlatformView?
        do {
            let controller = try await stateChart(MemorySource(name: "mem", bars: .hourly(count: 100)))
            let view = try #require(controller.engine.platformView as? WKWebView)
            engine = controller.engine
            webView = view
            // WebKit need not report the end of a load it was told to stop; this one reports nothing at all.
            let restart = LoadingTrigger(view, whenLoading: true) { view.navigationDelegate = nil }
            terminateWebContent(of: view)
            try await until { restart.hasFired }
        }
        try await until(timeout: .seconds(5)) { engine == nil && webView == nil }
    }

    @Test(arguments: [
        JSONValue.null, .string("corrupt"), .object(["workspace": .null]),
        .object(["workspace": .object(["version": .number(1)]), "theme": .number(42)]),
    ])
    func `a malformed saved snapshot starts a fresh chart on its own market and is kept`(document: JSONValue) async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 300))
        let stored = ChartSnapshot(engine: VelaEngine.name, engineVersion: VelaEngine.version, document: document)
        let store = InMemoryStateStore(stored: stored)
        let controller = try await stateChart(
            source, symbol: "MEM:A", configuration: ChartConfiguration(initialIndicators: [.rsi()], stateStore: store))
        #expect(controller.symbol == "MEM:A")
        #expect(!controller.restoredFromStore)
        #expect(source.requests.first?.symbol == "MEM:A")
        #expect((controller.engine as? VelaEngine)?.debugScriptErrors.count == 1)
        try await until { controller.indicators.all.contains { $0.kind == .rsi } }
        try await until { await store.backup == stored }
    }

    @Test func `a snapshot Vela 0.11.1 saved still restores`() async throws {
        let url = try #require(
            Bundle.module.url(forResource: "vela-0.11.1-snapshot", withExtension: "json", subdirectory: "Fixtures"))
        let saved = try JSONDecoder().decode(ChartSnapshot.self, from: Data(contentsOf: url))
        let bars = [Bar].hourly(count: 300, ending: Date(timeIntervalSince1970: 1_767_222_000))
        let controller = try await stateChart(
            MemorySource(name: "mem", bars: bars), symbol: "MEM:C",
            configuration: ChartConfiguration(stateStore: InMemoryStateStore(stored: saved)))
        #expect(controller.restoredFromStore)
        try await until {
            controller.symbol == "MEM:B" && controller.timeframe == .fourHours && controller.seriesStyle == .line
                && controller.indicators.all.map(\.kind) == [.volume, .rsi, .sma]
                && controller.drawings.all.map(\.tool) == [.trendLine, .rectangle]
        }
        #expect(controller.indicators.all.last?.inputs["length"] == .int(20))

        controller.symbol = "MEM:A"
        try await until { controller.drawings.all.map(\.tool) == [.horizontalLine] }
        #expect(controller.drawings.all.first?.anchors == [ChartPoint(time: bars[280].time, price: 125)])
    }

    @Test func `a web content process that dies after the restart spacing restarts again`() async throws {
        let controller = try await stateChart(MemorySource(name: "mem", bars: .hourly(count: 300)))
        let engine = try #require(controller.engine as? VelaEngine)
        let webView = try #require(engine.platformView as? WKWebView)
        engine.restartSpacing = .zero

        for _ in 1...2 {
            terminateWebContent(of: webView)
            try await until { controller.phase == .loading }
            try await until { controller.phase == .ready }
        }
    }

    @Test func `reloading drops the failure of a request its source answers late`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 300))
        source.gatesRequests = true
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()
        try await until { source.requests.count == 1 }

        await controller.reload()
        try await until { source.requests.count == 2 }
        // The source ignores the cancellation and fails the request it got before the reload.
        source.releaseRequest(throwing: URLError(.badServerResponse))
        source.gatesRequests = false
        source.releaseRequest()
        try await until { controller.phase == .ready && source.liveContinuation != nil }

        source.liveContinuation?.finish(throwing: URLError(.networkConnectionLost))
        let failure = try #require(await failures.next())
        #expect((failure.error as? URLError)?.code == .networkConnectionLost)
    }

    @Test func `the page a reload replaced reaches nothing of the new start`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 300))
        source.gatesRequests = true
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        let engine = try #require(controller.engine as? VelaEngine)
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()
        try await until { source.requests.count == 1 }
        await controller.reload()
        try await until { source.requests.count == 2 }

        // The replaced page gets the late failure, ends its load and goes on posting: the end of the load, a live
        // subscription and `ready`.
        source.releaseRequest(throwing: URLError(.badServerResponse))
        try await until { engine.debugStaleMessages.contains(.ready) }
        #expect(controller.phase == .loading)
        #expect(source.liveSymbols.isEmpty)

        source.gatesRequests = false
        source.releaseRequest()
        try await until { controller.phase == .ready && source.liveContinuation != nil }
        #expect(source.liveSymbols == ["MEM:DEMO"])
        source.liveContinuation?.finish(throwing: URLError(.networkConnectionLost))
        let failure = try #require(await failures.next())
        #expect((failure.error as? URLError)?.code == .networkConnectionLost)
    }

    @Test func `a data request from the page of an earlier start gets no reply and never reaches its source`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = try await stateChart(source)
        await controller.reload()
        let webView = try #require(controller.engine.platformView as? WKWebView)

        let reply = try await webView.callAsyncJavaScript(
            """
            const message = { kind: 'bars', source: 'mem', ticker: 'DEMO', timeframe: '60', limit: 7, session: 1 };
            return await window.webkit.messageHandlers.chartkit.postMessage(JSON.stringify(message));
            """, contentWorld: .page)
        #expect(reply == nil)
        #expect(!source.requests.contains { $0.range.limit == 7 })
    }

    @Test func `a data request whose task begins after a stop never reaches its source`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = try await stateChart(source)
        let engine = try #require(controller.engine as? VelaEngine)
        let asked = source.requests.count
        let replies = Replies()

        engine.debugReceive(#"{"kind":"bars","source":"mem","ticker":"DEMO","timeframe":"60","limit":10}"#) {
            replies.values.append($0)
        }
        engine.stop()
        try await until { !replies.values.isEmpty }
        #expect(replies.values == [nil])
        #expect(source.requests.count == asked)
    }

    /// A started chart over `source`, painted and ready.
    private func stateChart(
        _ source: MemorySource, symbol: Symbol = "MEM:DEMO", style: SeriesStyle = .candles, theme: ChartTheme = .light,
        configuration: ChartConfiguration = .init()
    ) async throws -> ChartController {
        let controller = chart(
            ChartController(
                dataSource: source, symbol: symbol, timeframe: .oneHour, seriesStyle: style, theme: theme,
                configuration: configuration))
        await controller.start()
        try await until { controller.phase == .ready }
        return controller
    }

    /// The snapshot of a chart showing `symbol` and `timeframe`, with an RSI and one trend line.
    private func savedChart(bars: [Bar], symbol: Symbol, timeframe: Timeframe) async throws -> ChartSnapshot {
        let controller = try await stateChart(MemorySource(name: "mem", bars: bars), symbol: symbol)
        controller.timeframe = timeframe
        _ = try await controller.indicators.add(.rsi())
        _ = try await controller.drawings.add(.trendLine, at: trendLine(over: bars))
        try await until { controller.drawings.all.count == 1 }
        return try await controller.snapshot()
    }

    private func trendLine(over bars: [Bar]) -> [ChartPoint] {
        [ChartPoint(time: bars[250].time, price: 120), ChartPoint(time: bars[290].time, price: 130)]
    }

    /// How many drawings `snapshot` keeps for `symbol`.
    private func drawingCount(in snapshot: ChartSnapshot, of symbol: Symbol) -> Int? {
        guard case .object(let document) = snapshot.document,
              case .object(let bySymbol) = document["drawingsBySymbol"],
              case .object(let drawings) = bySymbol[symbol.description],
              case .array(let list) = drawings["drawings"]
        else { return nil }
        return list.count
    }
}

/// Tells the web view's host that its web content process ended, as WebKit does when the system kills it.
@MainActor private func terminateWebContent(of webView: WKWebView) {
    webView.navigationDelegate?.webViewWebContentProcessDidTerminate?(webView)
}

/// Records the events an engine reports.
@MainActor private final class EventLog {
    private(set) var events: [EngineEvent] = []
    private var task: Task<Void, Never>?

    init(_ events: AsyncStream<EngineEvent>) {
        task = Task { [weak self] in
            for await event in events { self?.events.append(event) }
        }
    }

    isolated deinit {
        task?.cancel()
    }

    var readyCount: Int {
        events.count { if case .ready = $0 { true } else { false } }
    }

    var failures: [ChartError] {
        events.compactMap { if case .failed(let error) = $0 { error } else { nil } }
    }
}

/// Runs an action the first time a web view starts or stops loading.
@MainActor private final class LoadingTrigger {
    private(set) var hasFired = false
    private var observation: NSKeyValueObservation?

    /// Runs `action` the first time `webView` starts loading, when `isLoading`, or stops, when not.
    init(_ webView: WKWebView, whenLoading isLoading: Bool, _ action: @escaping @MainActor () -> Void) {
        observation = webView.observe(\.isLoading) { [weak self] webView, _ in
            MainActor.assumeIsolated {
                guard let self, !self.hasFired, webView.isLoading == isLoading else { return }
                self.hasFired = true
                action()
            }
        }
    }

    isolated deinit {
        observation?.invalidate()
    }
}

/// Collects the replies to page messages a test delivers.
@MainActor private final class Replies {
    var values: [String?] = []
}

private extension ChartPhase {
    /// The failure when the chart failed because its web content did.
    var webContentFailure: ChartError? {
        if case .failed(let error) = self, error.code == .webContentFailed { error } else { nil }
    }
}
