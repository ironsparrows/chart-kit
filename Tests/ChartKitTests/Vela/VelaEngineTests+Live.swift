import ChartKitCore
import Foundation
import Testing
@testable import ChartKit

extension VelaEngineTests {
    @Test func `a live bar updates the forming candle and a new time adds one`() async throws {
        let history = [Bar].hourly(count: 200)
        let source = MemorySource(name: "mem", bars: history)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready && source.liveContinuation != nil }
        let engine = try #require(controller.engine as? VelaEngine)
        let forming = history[199].time, next = forming.addingTimeInterval(3_600)

        for live in [
            Bar(time: forming, open: 149, high: 151, low: 100, close: 101, volume: 11),
            Bar(time: forming, open: 149, high: 151, low: 98, close: 102, volume: 12),
            Bar(time: next, open: 102, high: 104, low: 101, close: 103, volume: 1),
        ] {
            source.liveContinuation?.yield(live)
            try await lastBar(of: engine, becomes: live)
        }
    }

    @Test func `fast symbol switching leaves one live subscription`() async throws {
        let history = [Bar].hourly(count: 200)
        let source = MemorySource(name: "mem", bars: history)
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:START", timeframe: .oneHour))
        await controller.start()
        try await until { controller.phase == .ready && source.openLiveSymbols == ["MEM:START"] }
        let engine = try #require(controller.engine as? VelaEngine)
        var failures = controller.dataSourceErrors().makeAsyncIterator()

        controller.symbol = "MEM:A"
        controller.symbol = "MEM:B"
        controller.symbol = "MEM:C"
        try await until {
            controller.phase == .ready && source.openLiveSymbols == ["MEM:C"] && engine.liveBars.activeIDs.count == 1
        }

        let live = Bar(time: history[199].time, open: 149, high: 151, low: 100, close: 103, volume: 2)
        source.liveContinuation(for: "MEM:C")?.yield(live)
        try await lastBar(of: engine, becomes: live)
        #expect(engine.liveBars.activeIDs.count == 1)

        // Closing the START, A and B streams reported nothing, so this is the first failure delivered.
        source.liveContinuation(for: "MEM:C")?.finish(throwing: URLError(.badServerResponse))
        let failure = try #require(await failures.next())
        #expect(failure.symbol == "MEM:C")
        #expect((failure.error as? URLError)?.code == .badServerResponse)
    }

    @Test func `releasing the controller cancels live subscriptions`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        do {
            let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
            await controller.start()
            try await until { controller.phase == .ready && source.openLiveSymbols == ["MEM:DEMO"] }
        }
        try await until(timeout: .seconds(1)) { source.liveTerminations == 1 && source.openLiveSymbols.isEmpty }
    }

    @Test func `a failing live stream is reported`() async throws {
        let source = MemorySource(name: "mem", bars: .hourly(count: 100))
        let controller = chart(ChartController(dataSource: source, symbol: "MEM:DEMO", timeframe: .oneHour))
        var failures = controller.dataSourceErrors().makeAsyncIterator()
        await controller.start()
        try await until { controller.phase == .ready && source.liveContinuation != nil }

        source.liveContinuation?.finish(throwing: URLError(.networkConnectionLost))
        let failure = try #require(await failures.next())
        #expect(failure.source == "mem")
        #expect(failure.symbol == "MEM:DEMO")
        #expect(failure.timeframe == .oneHour)
        #expect((failure.error as? URLError)?.code == .networkConnectionLost)
    }

    /// Waits until the newest bar the chart holds is `expected`.
    private func lastBar(of engine: VelaEngine, becomes expected: Bar) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while try await engine.debugLastBar() != expected {
            guard ContinuousClock.now < deadline else { throw UntilTimedOut() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
