import ChartKit
import Foundation
import Synchronization

/// A data source that serves bars it holds, records every request, and lets tests inject failures
/// and push live bars.
final class MemorySource: MarketDataSource, Sendable {
    let name: String
    private let state: Mutex<State>

    private struct State {
        var bars: [Bar]
        var requests: [BarRequest] = []
        var error: (any Error)?
        var holdsRequests = false
        var cancelledRequests = 0
        var gatesRequests = false
        var gated: [CheckedContinuation<Void, any Error>] = []
        var liveStreams: [LiveStream] = []
        var liveTerminations = 0
        var listedSymbols: [SymbolInfo] = []
    }

    private struct LiveStream {
        let symbol: Symbol
        let continuation: AsyncThrowingStream<Bar, any Error>.Continuation
        var isOpen = true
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

    /// While true, a bars request is recorded and then waits until its task is cancelled.
    var holdsRequests: Bool {
        get { state.withLock { $0.holdsRequests } }
        set { state.withLock { $0.holdsRequests = newValue } }
    }

    /// How many held requests ended because their task was cancelled.
    var cancelledRequests: Int { state.withLock { $0.cancelledRequests } }

    /// While true, a bars request is recorded and then waits, even when its task is cancelled, until
    /// `releaseRequest(throwing:)` lets it go.
    var gatesRequests: Bool {
        get { state.withLock { $0.gatesRequests } }
        set { state.withLock { $0.gatesRequests = newValue } }
    }

    /// Lets the oldest waiting gated request go: it throws `error`, or answers as usual without one.
    func releaseRequest(throwing error: (any Error)? = nil) {
        guard let gate = state.withLock({ $0.gated.isEmpty ? nil : $0.gated.removeFirst() }) else { return }
        if let error { gate.resume(throwing: error) } else { gate.resume() }
    }

    /// The continuation of the latest live stream: yield bars into it or finish it with an error.
    var liveContinuation: AsyncThrowingStream<Bar, any Error>.Continuation? {
        state.withLock { $0.liveStreams.last?.continuation }
    }

    /// The continuation of the latest live stream opened for `symbol`.
    func liveContinuation(for symbol: Symbol) -> AsyncThrowingStream<Bar, any Error>.Continuation? {
        state.withLock { $0.liveStreams.last { $0.symbol == symbol }?.continuation }
    }

    /// The symbol of every live stream opened, in order.
    var liveSymbols: [Symbol] { state.withLock { $0.liveStreams.map(\.symbol) } }

    /// The symbols of the live streams that have not ended.
    var openLiveSymbols: [Symbol] { state.withLock { $0.liveStreams.filter(\.isOpen).map(\.symbol) } }

    /// How many live streams have ended, by cancellation or by finishing.
    var liveTerminations: Int { state.withLock { $0.liveTerminations } }

    /// What `symbols()` answers with. Empty by default.
    var listedSymbols: [SymbolInfo] {
        get { state.withLock { $0.listedSymbols } }
        set { state.withLock { $0.listedSymbols = newValue } }
    }

    func symbols() async throws -> [SymbolInfo] { listedSymbols }

    func bars(for request: BarRequest) async throws -> [Bar] {
        let (holds, gates) = state.withLock { state in
            if !state.gatesRequests { state.requests.append(request) }
            return (state.holdsRequests, state.gatesRequests)
        }
        if gates {
            // Recorded together with its gate, so a test that sees the request can release it.
            try await withCheckedThrowingContinuation { gate in
                state.withLock { state in
                    state.requests.append(request)
                    state.gated.append(gate)
                }
            }
        } else if holds {
            do {
                try await Task.sleep(for: .seconds(86_400))
            } catch {
                state.withLock { $0.cancelledRequests += 1 }
                throw error
            }
        }
        return try state.withLock { state in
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
        let index = state.withLock { state in
            state.liveStreams.append(LiveStream(symbol: symbol, continuation: continuation))
            return state.liveStreams.count - 1
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { state in
                state.liveStreams[index].isOpen = false
                state.liveTerminations += 1
            }
        }
        return stream
    }
}

extension [Bar] {
    /// `count` hourly bars ending at the hour that holds `end`, with prices drifting around 100.
    static func hourly(count: Int, ending end: Date = Date()) -> [Bar] {
        let hour = 3_600.0
        let latest = (end.timeIntervalSince1970 / hour).rounded(.down) * hour
        return (0..<count).map { index in
            let open = 100 + Double(index % 50)
            return Bar(
                time: Date(timeIntervalSince1970: latest - Double(count - 1 - index) * hour),
                open: open, high: open + 2, low: open - 2, close: open + 1, volume: 10)
        }
    }
}
