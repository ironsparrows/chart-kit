import ChartKitCore
import Testing

@testable import BinanceMarketData

@Suite
struct BinanceIntervalTests {
    @Test(arguments: [
        (Timeframe.days(7), "1d"),
        (.days(30), "1d"),
        (.days(60), "1d"),
        (.weeks(1), "1w"),
        (.weeks(2), "1w"),
        (.months(1), "1M"),
        (.months(3), "1M"),
        (.minutes(45), "15m"),
        (.days(3), "3d"),
    ])
    func `a timeframe maps to the native interval that builds it`(timeframe: Timeframe, code: String) {
        #expect(BinanceInterval.best(for: timeframe)?.code == code)
    }

    @Test
    func `a sub-minute timeframe has no interval`() {
        #expect(BinanceInterval.best(for: .seconds(30)) == nil)
    }
}
