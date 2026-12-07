public import Foundation

/// Where a chart gets its bars. Apps implement `name` and `bars(for:)`; everything else has a default.
public protocol MarketDataSource: Sendable {
    /// Stable identifier of the source.
    var name: String { get }

    /// Human-readable name. Defaults to `name`.
    var displayName: String { get }

    /// Symbols the source offers for search. Defaults to none.
    func symbols() async throws -> [SymbolInfo]

    /// Facts about one symbol, or `nil` when the source has none. Defaults to `nil`.
    func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo?

    /// Fetches historical bars, oldest first.
    ///
    /// Throws `MarketDataError` when the symbol or timeframe cannot be served. A market switch waits for the first
    /// call for its market to return, and the chart's later commands wait behind the switch, so give requests a
    /// timeout.
    func bars(for request: BarRequest) async throws -> [Bar]

    /// Streams updates to the forming bar and each new bar as it opens.
    ///
    /// Defaults to polling `bars(for:)` every 5 seconds.
    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error>
}

extension MarketDataSource {
    /// The source's `name`.
    public var displayName: String { name }

    /// No symbols.
    public func symbols() async throws -> [SymbolInfo] { [] }

    /// No symbol facts.
    public func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo? { nil }

    /// Polls `bars(for:)` every 5 seconds.
    public func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        pollingLiveBars(for: symbol, timeframe: timeframe, every: .seconds(5))
    }

    /// Polls the latest two bars each `interval` and yields bars that opened after the last yielded one, plus updates to that bar. The first poll yields only the forming bar.
    ///
    /// Two bars cover the forming bar and a bar that opened between polls. A fetch error finishes
    /// the stream with that error; cancelling the consumer stops polling.
    func pollingLiveBars(
        for symbol: Symbol, timeframe: Timeframe, every interval: Duration
    ) -> AsyncThrowingStream<Bar, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var last: Bar?
                    while !Task.isCancelled {
                        try await Task.sleep(for: interval)
                        let request = BarRequest(symbol: symbol, timeframe: timeframe, range: .init(limit: 2))
                        let fetched = try await bars(for: request).sorted { $0.time < $1.time }
                        // The first poll starts at the forming bar; history is not replayed.
                        let fresh = last.map { last in fetched.filter { $0.time > last.time || ($0.time == last.time && $0 != last) } }
                            ?? Array(fetched.suffix(1))
                        for bar in fresh {
                            continuation.yield(bar)
                            last = bar
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Why a source cannot serve a request. Closed: apps throw it and only ChartKit switches over it.
public enum MarketDataError: LocalizedError, Sendable, Equatable {
    /// The source has nothing at the requested timeframe; `suggested` is one it can serve.
    case timeframeUnavailable(finest: Timeframe, suggested: Timeframe?)
    /// The source does not know the symbol.
    case symbolNotFound(Symbol)

    /// A sentence that names the timeframe or symbol the source cannot serve.
    public var errorDescription: String? {
        switch self {
        case .timeframeUnavailable(let finest, let suggested):
            let offer = suggested.map { " Try \($0.abbreviation)." } ?? ""
            return "The source has no bars at this timeframe; the finest it serves is \(finest.abbreviation).\(offer)"
        case .symbolNotFound(let symbol):
            return "The source does not know the symbol \(symbol)."
        }
    }
}
