import ChartKitCore
import ChartKitTestSupport
import Foundation
import Testing
@testable import ChartKit

@Suite("Live bars", .timeLimit(.minutes(1)))
@MainActor struct LiveBarsTests {
    private let source = MemorySource(name: "mem")
    private let clock = ManualFrameClock()
    private let pushes = Recorder<[Batch]>()
    private let failures = Recorder<any Error>()

    @Test func `a burst becomes one push with the newest bar`() async throws {
        let live = liveBars()
        subscribe(live, id: 1)
        try await until { source.liveContinuation != nil }

        let updates = (1...50).map { bar(close: 100 + Double($0)) }
        for update in updates { source.liveContinuation?.yield(update) }
        try await until { live.pendingBars[1] == [updates[49]] }
        #expect(pushes.values.isEmpty)

        clock.tick()
        try await until { !pushes.values.isEmpty }
        #expect(pushes.values == [[Batch(id: 1, bars: [updates[49]])]])
    }

    @Test func `every subscription's bars share one push per frame`() async throws {
        let live = liveBars()
        subscribe(live, id: 2, symbol: "MEM:B")
        subscribe(live, id: 1, symbol: "MEM:A")
        try await until { source.liveSymbols.count == 2 }

        let a = bar(close: 101), b = bar(close: 202), later = bar(close: 203, hours: 1)
        source.liveContinuation(for: "MEM:B")?.yield(later)
        source.liveContinuation(for: "MEM:B")?.yield(b)
        source.liveContinuation(for: "MEM:A")?.yield(a)
        try await until { live.pendingBars == [1: [a], 2: [b, later]] }

        clock.tick()
        try await until { !pushes.values.isEmpty }
        #expect(pushes.values == [[Batch(id: 1, bars: [a]), Batch(id: 2, bars: [b, later])]])
    }

    @Test func `no frame is requested while nothing is pending`() async throws {
        let live = liveBars()
        subscribe(live, id: 1)
        try await until { source.liveContinuation != nil }
        #expect(clock.waitingActions == 0)

        source.liveContinuation?.yield(bar(close: 101))
        try await until { clock.waitingActions == 1 }
        clock.tick()
        try await until { pushes.values.count == 1 }
        #expect(clock.waitingActions == 0)
    }

    @Test func `unsubscribing cancels the stream`() async throws {
        let live = liveBars()
        subscribe(live, id: 1)
        try await until { source.liveContinuation != nil }

        live.unsubscribe(id: 1)
        #expect(live.activeIDs.isEmpty)
        try await until { source.liveTerminations == 1 }
    }

    @Test func `a replaced subscription's bars are dropped`() async throws {
        let live = liveBars()
        subscribe(live, id: 1, symbol: "MEM:A")
        try await until { source.liveSymbols.count == 1 }

        source.liveContinuation(for: "MEM:A")?.yield(bar(close: 101))
        source.liveContinuation(for: "MEM:A")?.yield(bar(close: 102, hours: 1))
        subscribe(live, id: 1, symbol: "MEM:B")
        try await until { source.liveSymbols.count == 2 }
        let b = bar(close: 201, hours: 2)
        source.liveContinuation(for: "MEM:B")?.yield(b)
        try await until { live.pendingBars[1]?.contains(b) == true }

        clock.tick()
        try await until { !pushes.values.isEmpty }
        #expect(pushes.values == [[Batch(id: 1, bars: [b])]])
    }

    @Test func `unsubscribing drops waiting bars and reports nothing`() async throws {
        let live = liveBars()
        subscribe(live, id: 1)
        try await until { source.liveContinuation != nil }
        let waiting = bar(close: 101)
        source.liveContinuation?.yield(waiting)
        try await until { live.pendingBars[1] == [waiting] }

        live.unsubscribe(id: 1)
        #expect(live.pendingBars.isEmpty)
        try await until { source.liveTerminations == 1 }
        await Task.yield()
        clock.tick()
        await Task.yield()

        #expect(pushes.values.isEmpty)
        #expect(failures.values.isEmpty)
    }

    @Test func `cancelling all subscriptions ends every stream`() async throws {
        let live = liveBars()
        subscribe(live, id: 1, symbol: "MEM:A")
        subscribe(live, id: 2, symbol: "MEM:B")
        try await until { source.liveSymbols.count == 2 }

        live.cancelAll()
        #expect(live.activeIDs.isEmpty)
        try await until { source.liveTerminations == 2 }
    }

    @Test func `a stream that throws is reported and resubscribed`() async throws {
        let sleeps = Sleeps()
        let live = liveBars(backoff: Backoff(initial: .milliseconds(5)) { sleeps.record($0) })
        subscribe(live, id: 1)
        try await until { source.liveContinuation != nil }

        source.liveContinuation?.finish(throwing: URLError(.networkConnectionLost))
        try await until { source.liveSymbols.count == 2 }
        #expect(failures.values.count == 1)
        #expect((failures.values.first as? URLError)?.code == .networkConnectionLost)
        #expect(sleeps.values == [.milliseconds(5)])
        #expect(live.activeIDs == [1])
    }

    @Test func `a stream that finishes is reported and resubscribed`() async throws {
        let live = liveBars()
        subscribe(live, id: 1, symbol: "MEM:DEMO")
        try await until { source.liveContinuation != nil }

        source.liveContinuation?.finish()
        try await until { source.liveSymbols.count == 2 }
        #expect(failures.values.count == 1)
        #expect(failures.values.first?.localizedDescription == "The live stream for MEM:DEMO ended.")
    }

    @Test func `retries wait longer each time until a bar arrives`() async throws {
        let sleeps = Sleeps()
        let live = liveBars(backoff: Backoff { sleeps.record($0) })
        subscribe(live, id: 1)
        try await until { source.liveSymbols.count == 1 }

        source.liveContinuation?.finish(throwing: URLError(.timedOut))
        try await until { source.liveSymbols.count == 2 }
        source.liveContinuation?.finish(throwing: URLError(.timedOut))
        try await until { source.liveSymbols.count == 3 }
        source.liveContinuation?.yield(bar(close: 101))
        source.liveContinuation?.finish(throwing: URLError(.timedOut))
        try await until { source.liveSymbols.count == 4 }

        #expect(sleeps.values == [.seconds(1), .seconds(2), .seconds(1)])
    }

    @Test func `a cancelled subscription is not resubscribed`() async throws {
        let gate = Gate()
        let live = liveBars(backoff: Backoff { _ in await gate.wait() })
        subscribe(live, id: 1)
        try await until { source.liveContinuation != nil }

        source.liveContinuation?.finish(throwing: URLError(.networkConnectionLost))
        try await until { gate.waiters == 1 }
        live.unsubscribe(id: 1)
        gate.open()
        // A resubscription would open a second stream right after the backoff returns.
        try await Task.sleep(for: .milliseconds(100))

        #expect(source.liveSymbols.count == 1)
        #expect(failures.values.count == 1)
        #expect(live.activeIDs.isEmpty)
    }

    @Test func `releasing the coordinator ends its streams`() async throws {
        var live: LiveBars? = liveBars()
        subscribe(try #require(live), id: 1)
        try await until { source.liveContinuation != nil }

        live = nil
        try await until { source.liveTerminations == 1 }
    }

    // MARK: - Helpers

    private func liveBars(backoff: Backoff = Backoff { _ in }) -> LiveBars {
        let pushes = pushes
        return LiveBars(
            push: { batches in pushes.append(batches.map { Batch(id: $0.id, bars: $0.bars) }) },
            clock: clock, backoff: backoff)
    }

    private func subscribe(_ live: LiveBars, id: Int, symbol: Symbol = "MEM:DEMO") {
        let failures = failures
        live.subscribe(id: id, source: source, symbol: symbol, timeframe: .oneHour) { failures.append($0) }
    }

    /// A bar opening `hours` after a fixed hour, closing at `close`.
    private func bar(close: Double, hours: Double = 0) -> Bar {
        Bar(
            time: Date(timeIntervalSince1970: 1_800_000_000 + hours * 3_600), open: 100, high: max(100, close), low: 99,
            close: close, volume: 1)
    }
}

/// One subscription's bars in a push.
private struct Batch: Equatable {
    let id: Int
    let bars: [Bar]
}

/// A frame clock that only ticks when the test says so.
private final class ManualFrameClock: FrameClock {
    private var actions: [() -> Void] = []

    var waitingActions: Int { actions.count }

    func onNextFrame(_ action: @escaping () -> Void) {
        actions.append(action)
    }

    func tick() {
        let due = actions
        actions = []
        for action in due { action() }
    }
}

private final class Recorder<Value> {
    private(set) var values: [Value] = []

    func append(_ value: Value) {
        values.append(value)
    }
}

/// Suspends callers until it opens, ignoring cancellation as a slow sleep would.
private final class Gate {
    private var continuations: [CheckedContinuation<Void, Never>] = []

    var waiters: Int { continuations.count }

    func wait() async {
        await withCheckedContinuation { continuations.append($0) }
    }

    func open() {
        let waiting = continuations
        continuations = []
        for continuation in waiting { continuation.resume() }
    }
}
