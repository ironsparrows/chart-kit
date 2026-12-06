package import Foundation
package import MarketData
import Synchronization

/// A scripted `WebSocketConnector`: each `connect` consumes the next script entry.
///
/// Once the scripts run out every connect fails with `FakeWebSocketConnector.Failure`.
package final class FakeWebSocketConnector: WebSocketConnector {
    /// What one `connect` call does.
    package enum Script: Sendable {
        /// Fails the connect.
        case refuse
        /// Opens a socket that delivers `steps` in order, then waits until closed.
        case open([Step])
    }

    /// One thing a fake socket delivers from `receive()`.
    package enum Step: Sendable {
        case message(String)
        case drop
    }

    /// The error every fake failure throws.
    package struct Failure: Error, Equatable {}

    private struct State {
        var scripts: [Script]
        var connections: [Connection] = []
    }

    private struct Gate {
        var isOpen: Bool
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state: Mutex<State>
    private let gate: Mutex<Gate>

    /// Creates a connector that plays `scripts` in order. With `holdsConnect`, every `connect`
    /// suspends until `releaseConnects()`.
    package init(scripts: [Script], holdsConnect: Bool = false) {
        state = Mutex(State(scripts: scripts))
        gate = Mutex(Gate(isOpen: !holdsConnect))
    }

    /// Lets suspended and future `connect` calls proceed.
    package func releaseConnects() {
        let waiters = gate.withLock { gate in
            gate.isOpen = true
            defer { gate.waiters = [] }
            return gate.waiters
        }
        for waiter in waiters { waiter.resume() }
    }

    /// The sockets opened so far, oldest first.
    package var connections: [Connection] { state.withLock { $0.connections } }

    /// The number of `connect` calls so far, refused ones included.
    package var connectCount: Int { count.withLock { $0 } }
    private let count = Mutex(0)

    package func connect(_ url: URL) async throws -> any WebSocketConnection {
        count.withLock { $0 += 1 }
        await withCheckedContinuation { continuation in
            let isOpen = gate.withLock { gate in
                if !gate.isOpen { gate.waiters.append(continuation) }
                return gate.isOpen
            }
            if isOpen { continuation.resume() }
        }
        let script = state.withLock { $0.scripts.isEmpty ? nil : $0.scripts.removeFirst() }
        guard case .open(let steps)? = script else { throw Failure() }
        let connection = Connection(steps: steps)
        state.withLock { $0.connections.append(connection) }
        return connection
    }

    /// A fake open socket that records what it was sent.
    package final class Connection: WebSocketConnection {
        private struct State {
            var steps: [Step]
            var sent: [String] = []
            var isClosed = false
            var waiter: CheckedContinuation<String, any Error>?
        }

        private let state: Mutex<State>

        init(steps: [Step]) {
            state = Mutex(State(steps: steps))
        }

        /// Texts sent so far.
        package var sent: [String] { state.withLock { $0.sent } }
        /// Whether `close()` was called.
        package var isClosed: Bool { state.withLock { $0.isClosed } }

        package func send(_ text: String) async throws {
            state.withLock { $0.sent.append(text) }
        }

        package func receive() async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                let outcome: Result<String, any Error>? = state.withLock { state in
                    if state.isClosed { return .failure(Failure()) }
                    guard !state.steps.isEmpty else {
                        state.waiter = continuation
                        return nil
                    }
                    switch state.steps.removeFirst() {
                    case .message(let text): return .success(text)
                    case .drop: return .failure(Failure())
                    }
                }
                if let outcome { continuation.resume(with: outcome) }
            }
        }

        package func close() {
            let waiter = state.withLock { state in
                state.isClosed = true
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume(throwing: Failure())
        }
    }
}
