import Synchronization

/// Collects the durations an injected `Backoff` sleep was asked for.
final class Sleeps: Sendable {
    private let recorded = Mutex<[Duration]>([])
    var values: [Duration] { recorded.withLock { $0 } }
    func record(_ duration: Duration) { recorded.withLock { $0.append(duration) } }
}
