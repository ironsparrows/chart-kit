import ChartKitCore
import Foundation

/// The kline intervals Binance serves and how a requested timeframe maps onto them.
struct BinanceInterval: Equatable {
    let code: String
    let timeframe: Timeframe

    static let native: [BinanceInterval] = [
        BinanceInterval(code: "1m", timeframe: .minutes(1)),
        BinanceInterval(code: "3m", timeframe: .minutes(3)),
        BinanceInterval(code: "5m", timeframe: .minutes(5)),
        BinanceInterval(code: "15m", timeframe: .minutes(15)),
        BinanceInterval(code: "30m", timeframe: .minutes(30)),
        BinanceInterval(code: "1h", timeframe: .hours(1)),
        BinanceInterval(code: "2h", timeframe: .hours(2)),
        BinanceInterval(code: "4h", timeframe: .hours(4)),
        BinanceInterval(code: "6h", timeframe: .hours(6)),
        BinanceInterval(code: "8h", timeframe: .hours(8)),
        BinanceInterval(code: "12h", timeframe: .hours(12)),
        BinanceInterval(code: "1d", timeframe: .days(1)),
        BinanceInterval(code: "3d", timeframe: .days(3)),
        BinanceInterval(code: "1w", timeframe: .weeks(1)),
        BinanceInterval(code: "1M", timeframe: .months(1)),
    ]

    /// The largest native interval that can build `timeframe`, or `nil` below one minute.
    ///
    /// Weekly and monthly klines are calendar-aligned, so they only serve week and month
    /// timeframes; a day timeframe other than 3 days is built from 1-day klines at most.
    static func best(for timeframe: Timeframe) -> BinanceInterval? {
        if let exact = native.first(where: { $0.timeframe == timeframe }) { return exact }
        let target = timeframe.duration.components.seconds
        return native.last { interval in
            let span = interval.timeframe.duration.components.seconds
            guard span <= target, target % span == 0 else { return false }
            switch interval.timeframe.unit {
            case .week: return timeframe.unit == .week
            case .month: return timeframe.unit == .month
            case .day: return interval.timeframe.value == 1
            default: return true
            }
        }
    }

    /// How many native bars make one bar of `timeframe`.
    func ratio(to timeframe: Timeframe) -> Int {
        Int(timeframe.duration.components.seconds / self.timeframe.duration.components.seconds)
    }
}
