/// Doubling delays, 1 s up to a cap of 30 s, with an injectable sleep so tests never wait.
package struct Backoff: Sendable {
    package var initial: Duration
    package var maximum: Duration
    package var sleep: @Sendable (Duration) async throws -> Void

    package init(
        initial: Duration = .seconds(1),
        maximum: Duration = .seconds(30),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.initial = initial
        self.maximum = maximum
        self.sleep = sleep
    }

    /// 1, 2, 4 … 30 s on the real clock.
    package static var standard: Backoff { Backoff() }

    /// The delay before retry number `attempt`, counting from 0.
    package func delay(forAttempt attempt: Int) -> Duration {
        var delay = initial
        for _ in 0..<max(attempt, 0) {
            delay *= 2
            if delay >= maximum { return maximum }
        }
        return min(delay, maximum)
    }

    /// Sleeps for `delay(forAttempt:)`. Throws `CancellationError` when cancelled.
    package func wait(forAttempt attempt: Int) async throws {
        try await sleep(delay(forAttempt: attempt))
    }
}
