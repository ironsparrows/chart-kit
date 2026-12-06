/// Doubling delays, 1 s up to a cap of 30 s, with an injectable sleep so tests never wait.
struct Backoff: Sendable {
    private var initial: Duration
    private var maximum: Duration
    private var sleep: @Sendable (Duration) async throws -> Void

    init(
        initial: Duration = .seconds(1),
        maximum: Duration = .seconds(30),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.initial = initial
        self.maximum = maximum
        self.sleep = sleep
    }

    /// 1, 2, 4 … 30 s on the real clock.
    static var standard: Backoff { Backoff() }

    /// The delay before retry number `attempt`, counting from 0.
    func delay(forAttempt attempt: Int) -> Duration {
        var delay = initial
        for _ in 0..<max(attempt, 0) {
            delay *= 2
            if delay >= maximum { return maximum }
        }
        return min(delay, maximum)
    }

    /// Sleeps for `delay(forAttempt:)`. Throws `CancellationError` when cancelled.
    func wait(forAttempt attempt: Int) async throws {
        try await sleep(delay(forAttempt: attempt))
    }
}
