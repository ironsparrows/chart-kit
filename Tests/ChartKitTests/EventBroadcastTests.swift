import Testing

@testable import ChartKit

@Suite("Event broadcast", .timeLimit(.minutes(1)))
@MainActor struct EventBroadcastTests {
    @Test func `two consumers both receive every element`() async {
        let broadcast = EventBroadcast<Int>(keepingNewest: 10)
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

    @Test(arguments: [(1, [5]), (3, [3, 4, 5])])
    func `a consumer that falls behind keeps only the newest elements`(limit: Int, kept: [Int]) async {
        let broadcast = EventBroadcast<Int>(keepingNewest: limit)
        let stream = broadcast.stream()
        for value in 1...5 { broadcast.yield(value) }
        broadcast.finish()
        var received: [Int] = []
        for await value in stream { received.append(value) }
        #expect(received == kept)
    }

    @Test func `a cancelled consumer is removed`() async {
        let broadcast = EventBroadcast<Int>(keepingNewest: 1)
        let stream = broadcast.stream()
        let task = Task { for await _ in stream {} }
        #expect(broadcast.subscriberCount == 1)
        task.cancel()
        await task.value
        while broadcast.subscriberCount > 0 { await Task.yield() }
        #expect(broadcast.subscriberCount == 0)
    }

    @Test func `finishing removes every consumer`() {
        let broadcast = EventBroadcast<Int>(keepingNewest: 1)
        _ = broadcast.stream()
        _ = broadcast.stream()
        broadcast.finish()
        #expect(broadcast.subscriberCount == 0)
    }
}
