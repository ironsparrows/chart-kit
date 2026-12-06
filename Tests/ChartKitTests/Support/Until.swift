import Foundation

/// Thrown by `until` when its condition never held.
struct UntilTimedOut: Error {}

/// Polls `condition` every 20 ms until it holds, throwing `UntilTimedOut` after `timeout`.
func until(timeout: Duration = .seconds(30), _ condition: () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while try await !condition() {
        guard ContinuousClock.now < deadline else { throw UntilTimedOut() }
        try await Task.sleep(for: .milliseconds(20))
    }
}
