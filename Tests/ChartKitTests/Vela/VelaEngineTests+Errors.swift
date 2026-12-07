import Foundation
import Testing
import WebKit
@testable import ChartKit

extension VelaEngineTests {
    @Test func `a throwing source leads to no data and an error event`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        source.error = URLError(.notConnectedToInternet)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        let engine = try #require(controller.engine as? VelaEngine)
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()

        let failure = try #require(await failures.next())
        #expect(failure.symbol == "MEM:DEMO")
        #expect((failure.error as? URLError)?.code == .notConnectedToInternet)
        try await untilFirstLoadReported(controller)
        #expect(controller.phase == .noData)
        let reply = await reply(of: engine, to: #"{"kind":"bars","source":"mem","ticker":"DEMO","timeframe":"60"}"#)
        #expect(reply == VelaBridge.errorJSON(URLError(.notConnectedToInternet).localizedDescription))
    }

    @Test func `reload after the source recovers shows the chart`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        source.error = URLError(.notConnectedToInternet)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await untilFirstLoadReported(controller)
        #expect(controller.phase == .noData)

        source.error = nil
        await controller.reload()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)
        #expect(try await engine.debugLastBar() != nil)
    }

    @Test func `retrying a market with no data loads it again without a restart`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        source.error = URLError(.notConnectedToInternet)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        let webView = try #require(controller.engine.platformView as? WKWebView)
        await controller.start()
        try await untilFirstLoadReported(controller)
        #expect(controller.phase == .noData)
        _ = try await webView.callAsyncJavaScript("window.marker = 'kept'", contentWorld: .page)

        source.error = nil
        controller.reloadMarket()
        try await until { controller.phase == .ready }
        #expect(source.requests.count == 2)
        #expect(try await webView.callAsyncJavaScript("return window.marker", contentWorld: .page) as? String == "kept")
        let engine = try #require(controller.engine as? VelaEngine)
        #expect(try await engine.debugLastBar() != nil)
    }

    @Test func `an empty answer without an error is not no data`() async throws {
        let source = MemorySource(name: "mem")
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:A", timeframe: .oneHour))
        let engine = try #require(controller.engine as? VelaEngine)
        await controller.start()
        try await untilFirstLoadReported(controller)
        #expect(controller.phase == .ready)
        #expect(try await engine.debugLastBar() == nil)

        // A later load of an empty market ends the same way.
        controller.symbol = "MEM:B"
        // The switch ends once the load has, and the page posts the end of the load before that.
        try await until { source.requests.contains { $0.symbol == "MEM:B" } && controller.pendingCommands == 0 }
        try await untilPageMessagesHandled(controller)
        #expect(controller.phase == .ready)
        #expect(try await engine.debugLastBar() == nil)
    }

    @Test func `an unknown source name in a symbol leads to no data`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(ChartController(dataSource: source, symbol: "NOPE:DEMO", timeframe: .oneHour))
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()

        let failure = try #require(await failures.next())
        #expect(failure.source == "NOPE")
        #expect(failure.symbol == "NOPE:DEMO")
        #expect(failure.timeframe == .oneHour)
        #expect(failure.message == "No data source is named NOPE.")
        try await until { controller.phase == .noData }
        #expect(source.requests.isEmpty)
    }

    @Test func `a chart that starts on an unknown source is ready and adds its initial indicators`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(
            ChartController(
                dataSource: source, symbol: "NOPE:DEMO", timeframe: .oneHour,
                configuration: ChartConfiguration(initialIndicators: [.rsi()])))
        await controller.start()
        try await untilFirstLoadReported(controller)
        #expect(controller.phase == .noData)

        // Vela shows the indicators it was given once a market has bars.
        controller.symbol = "MEM:DEMO"
        try await until { controller.phase == .ready && controller.pendingCommands == 0 }
        try await until { controller.indicators.all.map(\.kind) == [.rsi] }
    }

    @Test func `a switch to an unknown source leads to no data and leaves the chart working`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()
        try await until { controller.phase == .ready }

        controller.symbol = "NOPE:DEMO"
        let failure = try #require(await failures.next())
        #expect(failure.symbol == "NOPE:DEMO")
        try await until { controller.phase == .noData && controller.pendingCommands == 0 }

        controller.symbol = "MEM:OTHER"
        try await until { controller.phase == .ready && source.requests.contains { $0.symbol == "MEM:OTHER" } }
    }

    @Test func `a snapshot restored onto a source the chart lacks shows its market with no data`() async throws {
        let other = chart(
            ChartController(dataSource: MemorySource(name: "other", bars: .hourly(count: 100)), symbol: "OTHER:X", timeframe: .fourHours))
        await other.start()
        try await until { other.phase == .ready }
        let snapshot = try await other.snapshot()

        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()
        try await until { controller.phase == .ready }

        try await controller.restore(snapshot)
        let failure = try #require(await failures.next())
        #expect(failure.symbol == "OTHER:X")
        try await until { controller.phase == .noData }
        #expect(controller.symbol == "OTHER:X")
        #expect(controller.timeframe == .fourHours)
    }

    @Test func `a stored snapshot on a source the chart lacks starts on its market with no data`() async throws {
        let other = chart(
            ChartController(dataSource: MemorySource(name: "other", bars: .hourly(count: 100)), symbol: "OTHER:X", timeframe: .fourHours))
        await other.start()
        try await until { other.phase == .ready }
        let snapshot = try await other.snapshot()

        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(
            ChartController(
                dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour,
                configuration: ChartConfiguration(stateStore: InMemoryStateStore(stored: snapshot))))
        await controller.start()
        try await until { controller.phase == .noData }
        #expect(controller.restoredFromStore)
        #expect(controller.symbol == "OTHER:X")
        #expect(controller.timeframe == .fourHours)
        #expect(source.requests.isEmpty)
    }

    @Test func `an unhandled promise rejection on the page is reported`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)
        let webView = try #require(engine.platformView as? WKWebView)

        _ = try await webView.callAsyncJavaScript(
            "setTimeout(() => Promise.reject(new Error('boom')))", contentWorld: .page)
        try await until { engine.debugScriptErrors.contains { $0.contains("boom") } }
    }

    /// Waits until the controller has handled Vela's `ready` and the lists posted after it, which follow the end of
    /// the first load.
    private func untilFirstLoadReported(_ controller: ChartController) async throws {
        try await until { !controller.panes.all.isEmpty }
    }

    /// The engine's reply to `json`, handled as if the page had posted it.
    private func reply(of engine: VelaEngine, to json: String) async -> String? {
        await withCheckedContinuation { continuation in
            engine.debugReceive(json) { continuation.resume(returning: $0) }
        }
    }
}
