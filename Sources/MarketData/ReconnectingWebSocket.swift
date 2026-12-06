package import Foundation
package import ChartKitCore

/// Streams text messages from `url`, reconnecting after any failure.
///
/// `onOpen` runs on every new socket, typically to send the subscription again. Delays between
/// attempts follow `retry`. Any message received resets the failure count; the stream finishes
/// with the last error after `maxFailures` failures in a row. Cancelling the consumer closes the
/// socket.
package func reconnectingMessages(
    url: URL,
    connector: some WebSocketConnector,
    onOpen: @escaping @Sendable (any WebSocketConnection) async throws -> Void,
    retry: Backoff = .standard,
    maxFailures: Int = 10
) -> AsyncThrowingStream<String, any Error> {
    AsyncThrowingStream { continuation in
        let task = Task {
            var failures = 0
            while !Task.isCancelled {
                do {
                    let connection = try await connector.connect(url)
                    defer { connection.close() }
                    if Task.isCancelled { break }
                    // `receive()` ignores task cancellation, so cancelling must close the socket.
                    try await withTaskCancellationHandler {
                        try await onOpen(connection)
                        while true {
                            let message = try await connection.receive()
                            failures = 0
                            continuation.yield(message)
                        }
                    } onCancel: {
                        connection.close()
                    }
                } catch {
                    if Task.isCancelled { break }
                    failures += 1
                    if failures >= maxFailures {
                        continuation.finish(throwing: error)
                        return
                    }
                    do { try await retry.wait(forAttempt: failures - 1) } catch { break }
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}
