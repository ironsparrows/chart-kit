import ChartKitCore
import ChartKitTestSupport
import Foundation
import Testing

@testable import MarketData

@Suite
struct ReconnectingWebSocketTests {
    private let url = URL(string: "wss://example.test/ws")!

    @Test
    func `a dropped socket reconnects and resubscribes`() async throws {
        let connector = FakeWebSocketConnector(scripts: [
            .open([.message("a"), .drop]),
            .open([.message("b")]),
        ])
        let stream = reconnectingMessages(
            url: url, connector: connector,
            onOpen: { try await $0.send("subscribe") },
            retry: Backoff { _ in })
        var received: [String] = []
        for try await message in stream {
            received.append(message)
            if received.count == 2 { break }
        }
        #expect(received == ["a", "b"])
        #expect(connector.connections.map(\.sent) == [["subscribe"], ["subscribe"]])
    }

    @Test
    func `ten failures in a row finish the stream`() async throws {
        let connector = FakeWebSocketConnector(scripts: [])
        let sleeps = Sleeps()
        let stream = reconnectingMessages(
            url: url, connector: connector, onOpen: { _ in }, retry: Backoff { sleeps.record($0) })
        await #expect(throws: FakeWebSocketConnector.Failure.self) {
            for try await _ in stream {}
        }
        #expect(connector.connectCount == 10)
        #expect(sleeps.values.map { Int($0.components.seconds) } == [1, 2, 4, 8, 16, 30, 30, 30, 30])
    }

    @Test
    func `a received message resets the failure count`() async throws {
        let rounds = Array(repeating: FakeWebSocketConnector.Script.open([.message("x"), .drop]), count: 12)
        let connector = FakeWebSocketConnector(scripts: rounds)
        let sleeps = Sleeps()
        let stream = reconnectingMessages(
            url: url, connector: connector, onOpen: { _ in }, retry: Backoff { sleeps.record($0) })
        var count = 0
        for try await _ in stream {
            count += 1
            if count == 12 { break }
        }
        #expect(sleeps.values.prefix(11).allSatisfy { $0 == .seconds(1) })
    }

    @Test
    func `cancelling closes the socket`() async throws {
        let connector = FakeWebSocketConnector(scripts: [.open([.message("a")])])
        let task = Task {
            let stream = reconnectingMessages(
                url: url, connector: connector, onOpen: { _ in }, retry: Backoff { _ in })
            for try await _ in stream {}
        }
        while connector.connections.isEmpty { await Task.yield() }
        task.cancel()
        _ = await task.result
        #expect(connector.connections.first?.isClosed == true)
    }

    @Test
    func `cancelling while connecting closes the socket once connect returns`() async throws {
        let connector = FakeWebSocketConnector(scripts: [.open([])], holdsConnect: true)
        let task = Task {
            let stream = reconnectingMessages(
                url: url, connector: connector, onOpen: { _ in }, retry: Backoff { _ in })
            for try await _ in stream {}
        }
        while connector.connectCount == 0 { await Task.yield() }
        task.cancel()
        connector.releaseConnects()
        _ = await task.result
        // The producer winds down after the consumer; wait for it, bounded so a regression fails.
        var spins = 0
        while connector.connections.first?.isClosed != true, spins < 100_000 {
            spins += 1
            await Task.yield()
        }
        #expect(connector.connections.first?.isClosed == true)
    }
}
