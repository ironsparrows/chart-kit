import Foundation
import Synchronization
import Testing

@testable import ChartKitCore

@Suite("Market data source")
struct MarketDataSourceTests {
    @Test func `defaults need only a name and bars`() async throws {
        let source = HistoryOnlySource(name: "demo")
        #expect(source.displayName == "demo")
        #expect(try await source.symbols().isEmpty)
        #expect(try await source.symbolInfo(for: "X") == nil)
    }

    @Test func `polling yields the forming bar and each new one`() async throws {
        let source = HistoryOnlySource(name: "demo", bars: [.sample(hour: 0), .sample(hour: 1)])
        var iterator = source.pollingLiveBars(for: "X", timeframe: .oneHour, every: .milliseconds(10)).makeAsyncIterator()
        #expect(try await iterator.next()?.time == Bar.sample(hour: 1).time)
        source.append(.sample(hour: 2))
        #expect(try await iterator.next()?.time == Bar.sample(hour: 2).time)
    }

    @Test func `cancelling the consumer stops polling`() async throws {
        let source = HistoryOnlySource(name: "demo", bars: [.sample(hour: 0)])
        let task = Task { for try await _ in source.pollingLiveBars(for: "X", timeframe: .oneHour, every: .milliseconds(10)) {} }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        _ = await task.result
        let calls = source.requestCount
        try await Task.sleep(for: .milliseconds(50))
        #expect(source.requestCount == calls)
    }

    @Test func `a failed fetch finishes the stream with that error`() async {
        let source = HistoryOnlySource(name: "demo", failure: MarketDataError.symbolNotFound("X"))
        let stream = source.pollingLiveBars(for: "X", timeframe: .oneHour, every: .milliseconds(10))
        await #expect(throws: MarketDataError.symbolNotFound("X")) {
            for try await _ in stream {}
        }
    }
}

private final class HistoryOnlySource: MarketDataSource {
    let name: String
    private let state: Mutex<(bars: [Bar], requests: Int)>
    private let failure: (any Error)?

    init(name: String, bars: [Bar] = [], failure: (any Error)? = nil) {
        self.name = name
        self.state = Mutex((bars, 0))
        self.failure = failure
    }

    var requestCount: Int { state.withLock { $0.requests } }

    func append(_ bar: Bar) {
        state.withLock { $0.bars.append(bar) }
    }

    func bars(for request: BarRequest) async throws -> [Bar] {
        if let failure { throw failure }
        return state.withLock { state in
            state.requests += 1
            return Array(state.bars.suffix(request.range.limit ?? state.bars.count))
        }
    }
}

extension Bar {
    fileprivate static func sample(hour: Int) -> Bar {
        Bar(time: Date(timeIntervalSince1970: Double(hour) * 3_600), open: 1, high: 2, low: 0.5, close: 1.5)
    }
}
