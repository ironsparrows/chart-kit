/// Delivers each element to every stream handed out, so several consumers can listen at once.
@MainActor
final class EventBroadcast<Element: Sendable> {
    private var continuations: [Int: AsyncStream<Element>.Continuation] = [:]
    private var nextID = 0
    private let buffering: AsyncStream<Element>.Continuation.BufferingPolicy

    /// Creates a broadcast whose streams each keep at most the newest `limit` elements their consumer has not read.
    init(keepingNewest limit: Int) {
        precondition(limit > 0, "A broadcast must keep at least one element.")
        buffering = .bufferingNewest(limit)
    }

    /// How many streams are still listening.
    var subscriberCount: Int { continuations.count }

    /// A new stream that receives everything yielded from now on. A consumer that falls behind loses the oldest
    /// elements it has not read.
    func stream() -> AsyncStream<Element> {
        let id = nextID
        nextID += 1
        let (stream, continuation) = AsyncStream<Element>.makeStream(bufferingPolicy: buffering)
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.continuations[id] = nil }
        }
        return stream
    }

    /// Sends `element` to every listening stream.
    func yield(_ element: Element) {
        for continuation in continuations.values { continuation.yield(element) }
    }

    /// Ends every stream and forgets them.
    func finish() {
        let finished = continuations
        continuations = [:]
        for continuation in finished.values { continuation.finish() }
    }
}
