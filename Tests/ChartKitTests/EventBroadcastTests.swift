import Testing

@testable import ChartKit

@Suite("Event broadcast", .timeLimit(.minutes(1)))
@MainActor struct EventBroadcastTests {
    @Test func `two consumers both receive every element`() async {
        let broadcast = EventBroadcast<Int>()
        let first = broadcast.stream()
        let second = broadcast.stream()
        broadcast.yield(1)
        broadcast.yield(2)
        broadcast.finish()
        var a: [Int] = []
        var b: [Int] = []
        for await value in first { a.append(value) }
        for await value in second { b.append(value) }
        #expect(a == [1, 2])
        #expect(b == [1, 2])
    }

    @Test func `a cancelled consumer is removed`() async {
        let broadcast = EventBroadcast<Int>()
        let stream = broadcast.stream()
        let task = Task { for await _ in stream {} }
        #expect(broadcast.subscriberCount == 1)
        task.cancel()
        await task.value
        while broadcast.subscriberCount > 0 { await Task.yield() }
        #expect(broadcast.subscriberCount == 0)
    }

    @Test func `finishing removes every consumer`() {
        let broadcast = EventBroadcast<Int>()
        _ = broadcast.stream()
        _ = broadcast.stream()
        broadcast.finish()
        #expect(broadcast.subscriberCount == 0)
    }
}
