import Foundation
import Testing

@testable import BinanceMarketData

extension Tag {
    @Tag static var live: Self
}

@Suite(.tags(.live), .enabled(if: ProcessInfo.processInfo.environment["CHARTKIT_LIVE_TESTS"] == "1"))
struct BinanceLiveTests {
    @Test
    func `BTCUSDT hourly history and one live bar arrive`() async throws {
        let source = BinanceMarketData()
        let symbol = Symbol("BTCUSDT", source: "BINANCE")
        let history = try await source.bars(for: BarRequest(symbol: symbol, timeframe: .oneHour, range: .init(limit: 50)))
        #expect(history.count == 50)
        for try await bar in source.liveBars(for: symbol, timeframe: .oneHour) {
            #expect(bar.high >= bar.low)
            break
        }
    }
}
