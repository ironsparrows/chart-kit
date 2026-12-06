import Foundation
import Observation
import Testing
import WebKit
@testable import ChartKit

extension VelaEngineTests {
    @Test func `scrolling to the oldest bar loads an older chunk`() async throws {
        let bars = [Bar].hourly(count: 3_000)
        let (controller, source, engine) = try await historyChart(bars)
        #expect(try await engine.debugBarCount() == 500)

        try await showOldest(of: bars, holding: 500, in: controller)
        let shown = try #require(controller.visibleRange)
        let oldest = bars[2_500].time
        try await until { source.requests.contains { $0.range.to == oldest } }
        let request = try #require(source.requests.first { $0.range.to == oldest })
        #expect(request.range.from == nil)
        #expect(request.range.limit != nil)
        try await until { try await engine.debugBarCount() > 500 }
        #expect(controller.phase == .ready)

        // The view stays on the bars it showed.
        try await untilPageMessagesHandled(controller)
        #expect(controller.visibleRange == shown)
        #expect(try await rangeOnPage(in: controller) == shown)
    }

    @Test func `only a scroll back asks for older bars`() async throws {
        let bars = [Bar].hourly(count: 300)
        let (controller, source, _) = try await historyChart(bars)
        try await until { controller.visibleRange != nil }
        let first = try #require(controller.visibleRange)
        let start = try #require(bars.firstIndex { $0.time == first.start })
        // Near the oldest bar, but forward of the first view.
        let forward = start + 10
        try #require(forward <= 299 - forward)
        try await show(bars[forward].time, bars[299].time, in: controller)
        #expect(try await requestedDepth(in: controller) == nil)

        try await show(bars[50].time, bars[250].time, in: controller)
        try await until { source.requests.contains { $0.range.to == bars[0].time } }
        #expect(try await requestedDepth(in: controller) != nil)
    }

    @Test func `a source with nothing older stops being asked`() async throws {
        let bars = [Bar].hourly(count: 600)
        let (controller, source, engine) = try await historyChart(bars)
        try await countHistoryRequests(of: "mem", in: controller)

        try await showOldest(of: bars, holding: 500, in: controller)
        try await until { source.requests.contains { $0.range.to == bars[100].time } }
        try await untilHistoryEnds(in: controller)
        #expect(try await engine.debugBarCount() == 600)
        let asked = try await historyRequests(in: controller)
        #expect(asked > 0)

        try await show(bars[0].time, bars[50].time, in: controller)
        try await show(bars[20].time, bars[70].time, in: controller)
        try await show(bars[0].time, bars[40].time, in: controller)
        #expect(try await historyRequests(in: controller) == asked)
    }

    @Test func `a deepening does not show loading`() async throws {
        let bars = [Bar].hourly(count: 3_000)
        let source = MemorySource(name: "mem", bars: bars)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        let log = PhaseLog(controller)
        await controller.start()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)

        try await showOldest(of: bars, holding: 500, in: controller)
        try await until { try await engine.debugBarCount() > 500 }
        try await untilPageMessagesHandled(controller)

        let phases = log.phases
        let ready = try #require(phases.firstIndex(of: .ready))
        // The first load shows loading, so the log sees it.
        #expect(phases[..<ready].contains(.loading))
        #expect(!phases[ready...].contains(.loading))
        #expect(phases.last == .ready)
    }

    @Test func `a failed deepening keeps the bars and only a later scroll back retries it`() async throws {
        let bars = [Bar].hourly(count: 3_000)
        let (controller, source, engine) = try await historyChart(bars)
        let log = PhaseLog(controller)
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        try await countHistoryRequests(of: "mem", in: controller)
        source.error = URLError(.notConnectedToInternet)

        try await showOldest(of: bars, holding: 500, in: controller)
        let failure = try #require(await failures.next())
        #expect((failure.error as? URLError)?.code == .notConnectedToInternet)
        try await untilHistoryEnds(in: controller)
        #expect(try await engine.debugBarCount() == 500)

        // A move that is not back into history does not retry, so a failure never loops.
        try await show(bars[2_510].time, bars[2_560].time, in: controller)
        #expect(try await historyRequests(in: controller) == 1)

        source.error = nil
        try await show(bars[2_500].time, bars[2_550].time, in: controller)
        try await until { try await engine.debugBarCount() > 500 }
        // One chunk past the bars held, and a bar more, as the failed load already asked for that depth: the failure
        // does not raise the depth the retry asks for.
        try await untilHistoryEnds(in: controller)
        #expect(try await engine.debugBarCount() == 1_001)
        #expect(log.phases == [.ready])
    }

    @Test func `a failed load retries on a scroll back past the oldest bar`() async throws {
        let bars = [Bar].hourly(count: 3_000)
        let (controller, source, engine) = try await historyChart(bars)
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        source.error = URLError(.notConnectedToInternet)
        try await showOldest(of: bars, holding: 500, in: controller)
        _ = try #require(await failures.next())
        try await untilHistoryEnds(in: controller)

        // Vela starts the view at the oldest bar it holds, so only the right edge moves back.
        source.error = nil
        try await show(bars[2_400].time, bars[2_540].time, reportedFrom: bars[2_500].time, in: controller)
        try await until { try await engine.debugBarCount() > 500 }
    }

    @Test(arguments: SymbolSwitch.allCases)
    func `a symbol switch loads the next market at the usual depth`(_ symbolSwitch: SymbolSwitch) async throws {
        let aBars = [Bar].hourly(count: 600), bBars = [Bar].hourly(count: 3_000)
        let a = MemorySource(name: "a", bars: aBars), b = MemorySource(name: "b", bars: bBars)
        let controller = chart(ChartController(dataSources: [a, b], symbol: "A:X", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        let engine = try #require(controller.engine as? VelaEngine)
        try await showOldest(of: aBars, holding: 500, in: controller)
        try await until { a.requests.contains { $0.range.to == aBars[0].time } }
        try await untilHistoryEnds(in: controller)
        #expect(try await engine.debugBarCount() == 600)

        try await switchSymbol(to: "B:X", by: symbolSwitch, in: controller)
        try await until { !b.requests.isEmpty }
        #expect(b.requests.first?.range.limit == 500)
        try await until { try await engine.debugBarCount() == 500 && controller.phase == .ready }
        try await showOldest(of: bBars, holding: 500, in: controller)
        try await until { b.requests.contains { $0.range.to == bBars[2_500].time && $0.range.from == nil } }
        try await until { try await engine.debugBarCount() > 500 }
    }

    @Test func `live bars opened since the history loaded do not cost old bars`() async throws {
        let bars = [Bar].hourly(count: 3_600), history = Array(bars.prefix(3_000))
        let (controller, source, engine) = try await historyChart(history)
        // More live bars than one deepening adds: a depth that left them out would drop the oldest bars instead.
        try await engine.push([(id: try await liveSubscription(in: controller), bars: Array(bars.suffix(600)))])
        try await until { try await engine.debugBarCount() == 1_100 }

        try await showOldest(of: history, holding: 500, in: controller)
        try await until { source.requests.contains { $0.range.to == history[2_500].time } }
        try await until { try await engine.debugBarCount() > 1_100 }
    }

    @Test func `a reload after a deepening loads the usual depth`() async throws {
        let bars = [Bar].hourly(count: 3_000)
        let (controller, source, engine) = try await historyChart(bars)
        try await showOldest(of: bars, holding: 500, in: controller)
        try await until { try await engine.debugBarCount() > 500 }
        try await untilHistoryEnds(in: controller)

        // Vela saves a chart's depth only when its own Bars setting chose one.
        let charts = try #require(try await controller.snapshot().document.workspaceCharts)
        #expect(!charts.isEmpty)
        #expect(charts.allSatisfy { $0["bars"] == nil })

        let asked = source.requests.count
        await controller.reload()
        try await until { controller.phase == .ready && source.requests.count > asked }
        #expect(source.requests[asked].range.limit == 500)
        #expect(try await engine.debugBarCount() == 500)
    }

    // MARK: - Helpers

    /// A chart on one source holding `bars`, once its first load has ended, and the engine that draws it.
    private func historyChart(_ bars: [Bar]) async throws -> (ChartController, MemorySource, VelaEngine) {
        let source = MemorySource(name: "mem", bars: bars)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready }
        return (controller, source, try #require(controller.engine as? VelaEngine))
    }

    /// Shows the 50 hours after the oldest of the `count` newest `bars`, the oldest bar the chart holds.
    private func showOldest(of bars: [Bar], holding count: Int, in controller: ChartController) async throws {
        let oldest = bars.count - count
        try await show(bars[oldest].time, bars[oldest + 50].time, in: controller)
    }

    /// Shows the span from `start` to `end` and waits until the page has reported it, which it does after deciding
    /// whether to load older bars. A span that starts before the oldest bar the chart holds is reported from that bar,
    /// `reportedFrom`.
    private func show(
        _ start: Date, _ end: Date, reportedFrom reportedStart: Date? = nil, in controller: ChartController
    ) async throws {
        try await controller.viewport.show(DateInterval(start: start, end: end))
        let reported = DateInterval(start: reportedStart ?? start, end: end)
        try await until { controller.visibleRange == reported }
    }

    /// Switches the chart to `symbol` the way `symbolSwitch` names.
    private func switchSymbol(
        to symbol: Symbol, by symbolSwitch: SymbolSwitch, in controller: ChartController
    ) async throws {
        switch symbolSwitch {
        case .controller:
            controller.symbol = symbol
        case .symbolSearch:
            _ = try await webView(of: controller).callAsyncJavaScript(
                "chartkit.debug.workspace.active.setSymbol(symbol)", arguments: ["symbol": symbol.description],
                contentWorld: .page)
        }
    }

    /// The span the page shows, read from Vela.
    private func rangeOnPage(in controller: ChartController) async throws -> DateInterval? {
        let range = try await webView(of: controller).callAsyncJavaScript(
            "const range = chartkit.debug.workspace.chart.getVisibleRange(); return range && [range.from, range.to]",
            contentWorld: .page) as? [Double]
        let dates = range?.map { Date(timeIntervalSince1970: $0 / 1_000) }
        return dates.map { DateInterval(start: $0[0], end: $0[1]) }
    }

    /// Waits until Vela has finished the history load under way.
    private func untilHistoryEnds(in controller: ChartController) async throws {
        _ = try await webView(of: controller).callAsyncJavaScript(
            "await chartkit.debug.workspace.chart.historyComplete()", contentWorld: .page)
    }

    /// Counts, from now on, the history requests Vela makes to the provider of `source`.
    private func countHistoryRequests(of source: String, in controller: ChartController) async throws {
        _ = try await webView(of: controller).callAsyncJavaScript(
            """
            const provider = chartkit.debug.workspace.chart.data.providerInstance(source);
            const getBars = provider.getBars;
            window.historyRequests = 0;
            provider.getBars = (...request) => {
                window.historyRequests += 1;
                return getBars.apply(provider, request);
            };
            """, arguments: ["source": source], contentWorld: .page)
    }

    /// The history requests counted since `countHistoryRequests(of:in:)`. The page makes one before it reports the
    /// visible range that asked for it.
    private func historyRequests(in controller: ChartController) async throws -> Int {
        let count = try await webView(of: controller).callAsyncJavaScript(
            "return window.historyRequests", contentWorld: .page)
        return try #require(count as? Int)
    }

    /// The depth the chart last asked Vela for, or `nil` before it asked for older bars.
    private func requestedDepth(in controller: ChartController) async throws -> Int? {
        try await webView(of: controller).callAsyncJavaScript(
            "return chartkit.debug.workspace.chart.market.bars ?? null", contentWorld: .page) as? Int
    }

    /// The id of the chart's live subscription, once it has one.
    private func liveSubscription(in controller: ChartController) async throws -> Int {
        var id: Int?
        try await until {
            id = try await webView(of: controller).callAsyncJavaScript(
                "return [...chartkit.debug.subscriptions.keys()][0] ?? null", contentWorld: .page) as? Int
            return id != nil
        }
        return try #require(id)
    }

    private func webView(of controller: ChartController) throws -> WKWebView {
        try #require(controller.engine.platformView as? WKWebView)
    }
}

/// A way to switch a chart to another symbol.
enum SymbolSwitch: CaseIterable {
    /// The controller's `symbol`.
    case controller
    /// Vela's symbol search, which sets the symbol of its chart cell.
    case symbolSearch
}

/// Every phase a controller has been in since the log began, in order.
@MainActor
private final class PhaseLog {
    private let controller: ChartController
    /// The phases the controller has left, in order.
    private var left: [ChartPhase] = []

    init(_ controller: ChartController) {
        self.controller = controller
        observe()
    }

    /// The phases left, then the current one.
    var phases: [ChartPhase] { left + [controller.phase] }

    private func observe() {
        withObservationTracking {
            _ = controller.phase
        } onChange: { [weak self] in
            // Observation calls this before the change, so the phase read here is the one being left.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.left.append(self.controller.phase)
                self.observe()
            }
        }
    }
}

private extension JSONValue {
    /// The charts of a Vela snapshot document's workspace state, each as its object, or `nil` when the document has
    /// another shape.
    var workspaceCharts: [[String: JSONValue]]? {
        guard case .object(let document) = self, case .object(let workspace) = document["workspace"],
              case .array(let charts) = workspace["charts"]
        else { return nil }
        return charts.compactMap { if case .object(let chart) = $0 { chart } else { nil } }
    }
}
