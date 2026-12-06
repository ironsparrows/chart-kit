import Synchronization

/// Collects the durations an injected `Backoff` sleep was asked for.
package final class Sleeps: Sendable {
    package init() {}
    private let recorded = Mutex<[Duration]>([])
    package var values: [Duration] { recorded.withLock { $0 } }
    package func record(_ duration: Duration) { recorded.withLock { $0.append(duration) } }
}
