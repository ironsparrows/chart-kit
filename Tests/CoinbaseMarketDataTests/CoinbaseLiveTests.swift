import ChartKitCore
import Foundation
import Testing

@testable import CoinbaseMarketData

@Suite(.tags(.live), .enabled(if: ProcessInfo.runsLiveTests))
struct CoinbaseLiveTests {
    @Test
    func `the real exchange serves recent hourly bars for BTC-USD`() async throws {
        let bars = try await CoinbaseMarketData().bars(
            for: BarRequest(symbol: "COINBASE:BTC-USD", timeframe: .oneHour, range: .init(limit: 400)))
        #expect(bars.count == 400)
        #expect(bars.map(\.time) == bars.map(\.time).sorted())
        #expect(bars.allSatisfy { $0.low <= $0.high })
    }

    @Test
    func `the real exchange lists online products`() async throws {
        let symbols = try await CoinbaseMarketData().symbols()
        #expect(symbols.contains { $0.symbol == "COINBASE:BTC-USD" })
    }

    @Test
    func `the real ticker feed streams a bar`() async throws {
        var iterator = CoinbaseMarketData().liveBars(for: "COINBASE:BTC-USD", timeframe: .oneMinute).makeAsyncIterator()
        let bar = try await iterator.next()
        #expect(bar != nil)
    }
}
