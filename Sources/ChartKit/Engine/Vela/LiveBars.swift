import ChartKitCore
import Foundation

/// Streams live bars from data sources into the chart, one push per frame.
///
/// Each subscription keeps the newest bar for each open time until the next frame, when the bars of every
/// subscription go out in a single `push`. A push waits for the previous one to finish. A stream that ends or
/// throws is reported to its subscription's `onFailure` and opened again after the backoff's next delay, for as
/// long as the subscription stays active; a bar resets the delay. Releasing the coordinator cancels its streams.
final class LiveBars {
    private let push: @MainActor ([(id: Int, bars: [Bar])]) async -> Void
    private let clock: any FrameClock
    private let backoff: Backoff
    private var subscriptions: [Int: Subscription] = [:]
    private var nextToken = 0
    private var isFrameRequested = false
    private var isPushing = false

    /// Creates a coordinator that hands each frame's bars to `push`, keyed by subscription id.
    init(
        push: @escaping @MainActor ([(id: Int, bars: [Bar])]) async -> Void,
        clock: any FrameClock = ScreenFrameClock(),
        backoff: Backoff = .standard
    ) {
        self.push = push
        self.clock = clock
        self.backoff = backoff
    }

    isolated deinit {
        for subscription in subscriptions.values { subscription.task.cancel() }
    }

    /// The ids of the active subscriptions.
    var activeIDs: Set<Int> { Set(subscriptions.keys) }

    /// The bars waiting for the next frame, oldest first, keyed by subscription id.
    var pendingBars: [Int: [Bar]] {
        subscriptions.compactMapValues { $0.pending.isEmpty ? nil : $0.sortedPending }
    }

    /// Streams `source`'s live bars for `symbol` at `timeframe` under `id`, replacing any subscription with that id.
    func subscribe(
        id: Int, source: any MarketDataSource, symbol: Symbol, timeframe: Timeframe,
        onFailure: @escaping @MainActor (any Error) -> Void
    ) {
        unsubscribe(id: id)
        let token = nextToken
        nextToken += 1
        let backoff = backoff
        let task = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                let failure: any Error
                do {
                    for try await bar in source.liveBars(for: symbol, timeframe: timeframe) {
                        attempt = 0
                        self?.receive(bar, id: id, token: token)
                    }
                    failure = LiveStreamEnded(symbol: symbol)
                } catch {
                    failure = error
                }
                guard !Task.isCancelled else { return }
                onFailure(failure)
                do { try await backoff.wait(forAttempt: attempt) } catch { return }
                attempt += 1
            }
        }
        subscriptions[id] = Subscription(token: token, task: task)
    }

    /// Ends the subscription `id` and drops its waiting bars.
    func unsubscribe(id: Int) {
        subscriptions.removeValue(forKey: id)?.task.cancel()
    }

    /// Ends every subscription.
    func cancelAll() {
        for subscription in subscriptions.values { subscription.task.cancel() }
        subscriptions = [:]
    }

    // MARK: - Frames

    private func receive(_ bar: Bar, id: Int, token: Int) {
        guard subscriptions[id]?.token == token else { return }
        subscriptions[id]?.pending[bar.time] = bar
        requestFrame()
    }

    private func requestFrame() {
        guard !isFrameRequested, !isPushing else { return }
        isFrameRequested = true
        clock.onNextFrame { [weak self] in self?.flush() }
    }

    private func flush() {
        isFrameRequested = false
        var batches: [(id: Int, bars: [Bar])] = []
        for id in subscriptions.keys.sorted() {
            guard let subscription = subscriptions[id], !subscription.pending.isEmpty else { continue }
            batches.append((id: id, bars: subscription.sortedPending))
            subscriptions[id]?.pending = [:]
        }
        guard !batches.isEmpty else { return }
        isPushing = true
        let push = push
        Task { [weak self] in
            await push(batches)
            self?.pushFinished()
        }
    }

    private func pushFinished() {
        isPushing = false
        if subscriptions.values.contains(where: { !$0.pending.isEmpty }) { requestFrame() }
    }
}

private struct Subscription {
    /// Tells this subscription's bars from those of an earlier one with the same id.
    let token: Int
    let task: Task<Void, Never>
    /// The newest bar for each open time since the last push.
    var pending: [Date: Bar] = [:]

    var sortedPending: [Bar] { pending.values.sorted { $0.time < $1.time } }
}

/// Reported when a source's live stream finishes without an error.
private struct LiveStreamEnded: LocalizedError {
    let symbol: Symbol

    var errorDescription: String? { "The live stream for \(symbol) ended." }
}
