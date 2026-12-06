import ChartKitCore
import Foundation
import Synchronization

/// A data source that serves bars it holds, records every request, and lets tests inject failures
/// and push live bars.
nonisolated final class MemorySource: MarketDataSource, Sendable {
    let name: String
    private let state: Mutex<State>

    private struct State {
        var bars: [Bar]
        var requests: [BarRequest] = []
        var error: (any Error)?
        var liveContinuation: AsyncThrowingStream<Bar, any Error>.Continuation?
    }

    init(name: String, bars: [Bar] = []) {
        self.name = name
        state = Mutex(State(bars: bars))
    }

    /// Every bars request, in the order it arrived.
    var requests: [BarRequest] { state.withLock { $0.requests } }

    /// Thrown by every bars request while set.
    var error: (any Error)? {
        get { state.withLock { $0.error } }
        set { state.withLock { $0.error = newValue } }
    }

    /// The continuation of the latest live stream: yield bars into it or finish it with an error.
    var liveContinuation: AsyncThrowingStream<Bar, any Error>.Continuation? {
        state.withLock { $0.liveContinuation }
    }

    func bars(for request: BarRequest) async throws -> [Bar] {
        try state.withLock { state in
            state.requests.append(request)
            if let error = state.error { throw error }
            let range = request.range
            let inRange = state.bars.filter { bar in
                (range.from.map { bar.time >= $0 } ?? true) && (range.to.map { bar.time <= $0 } ?? true)
            }
            return range.limit.map { Array(inRange.suffix($0)) } ?? inRange
        }
    }

    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        let (stream, continuation) = AsyncThrowingStream<Bar, any Error>.makeStream()
        state.withLock { $0.liveContinuation = continuation }
        return stream
    }
}

extension [Bar] {
    /// `count` hourly bars ending at the current hour, with prices drifting around 100.
    nonisolated static func hourly(count: Int) -> [Bar] {
        let hour = 3_600.0
        let latest = (Date().timeIntervalSince1970 / hour).rounded(.down) * hour
        return (0..<count).map { index in
            let open = 100 + Double(index % 50)
            return Bar(
                time: Date(timeIntervalSince1970: latest - Double(count - 1 - index) * hour),
                open: open, high: open + 2, low: open - 2, close: open + 1, volume: 10)
        }
    }
}
