package import Foundation

/// Opens text WebSockets. Sources take one so tests can inject a fake.
package protocol WebSocketConnector: Sendable {
    func connect(_ url: URL) async throws -> any WebSocketConnection
}

/// One open text WebSocket.
package protocol WebSocketConnection: Sendable {
    func send(_ text: String) async throws
    /// The next text message. Throws when the socket drops.
    func receive() async throws -> String
    func close()
}

/// The live connector, backed by `URLSessionWebSocketTask`.
package struct URLSessionWebSocketConnector: WebSocketConnector {
    private let session: URLSession

    package init(session: URLSession = .shared) {
        self.session = session
    }

    package func connect(_ url: URL) async throws -> any WebSocketConnection {
        let task = session.webSocketTask(with: url)
        task.resume()
        return Connection(task: task)
    }

    private struct Connection: WebSocketConnection {
        let task: URLSessionWebSocketTask

        func send(_ text: String) async throws {
            try await task.send(.string(text))
        }

        func receive() async throws -> String {
            switch try await task.receive() {
            case .string(let text): text
            case .data(let data): String(decoding: data, as: UTF8.self)
            @unknown default: throw URLError(.cannotParseResponse)
            }
        }

        func close() {
            task.cancel(with: .goingAway, reason: nil)
        }
    }
}
