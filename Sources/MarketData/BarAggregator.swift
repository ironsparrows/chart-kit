package import Foundation
package import ChartKitCore

/// Folds bars into coarser timeframes and trades into a forming bar. Buckets align to UTC:
/// weeks start Monday 00:00 and months are calendar months.
package struct BarAggregator: Sendable {
    private var forming: Bar?

    package init() {}

    /// Merges bars (oldest first after sorting) into `target` buckets: first open, highest
    /// high, lowest low, last close and summed volume (`nil` when no bar reports one).
    ///
    /// `base` is the span of the input bars and must not exceed `target`.
    package static func aggregate(_ bars: [Bar], from base: Timeframe, to target: Timeframe) -> [Bar] {
        precondition(base.duration <= target.duration, "Bars can only be merged into a coarser timeframe.")
        var result: [Bar] = []
        for bar in bars.sorted(by: { $0.time < $1.time }) {
            let start = bucketStart(of: bar.time, timeframe: target)
            if var last = result.last, last.time == start {
                last.high = max(last.high, bar.high)
                last.low = min(last.low, bar.low)
                last.close = bar.close
                last.volume = sum(last.volume, bar.volume)
                result[result.count - 1] = last
            } else {
                var first = bar
                first.time = start
                result.append(first)
            }
        }
        return result
    }

    /// Applies one trade to the forming bar and returns it. A trade in a later bucket starts a new bar.
    package mutating func apply(trade price: Double, size: Double, at time: Date, timeframe: Timeframe) -> Bar {
        let start = Self.bucketStart(of: time, timeframe: timeframe)
        guard var bar = forming, bar.time == start else {
            let bar = Bar(time: start, open: price, high: price, low: price, close: price, volume: size)
            forming = bar
            return bar
        }
        bar.high = max(bar.high, price)
        bar.low = min(bar.low, price)
        bar.close = price
        bar.volume = Self.sum(bar.volume, size)
        forming = bar
        return bar
    }

    /// Replaces the forming bar with `bar`, such as one fetched from REST, unless the forming bar is newer.
    package mutating func seed(_ bar: Bar) {
        if let forming, forming.time > bar.time { return }
        forming = bar
    }

    private static func sum(_ a: Double?, _ b: Double?) -> Double? {
        (a == nil && b == nil) ? nil : (a ?? 0) + (b ?? 0)
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 1969-12-29, the Monday before the epoch's Thursday.
    private static let mondayOffset: Int64 = -3 * 86_400

    private static func bucketStart(of date: Date, timeframe: Timeframe) -> Date {
        let spanSeconds = Int64(timeframe.duration.components.seconds)
        let seconds = Int64(date.timeIntervalSince1970.rounded(.down))
        switch timeframe.unit {
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: date)
            let index = (parts.year! * 12 + parts.month! - 1) / timeframe.value * timeframe.value
            return calendar.date(from: DateComponents(year: index / 12, month: index % 12 + 1))!
        case .week:
            return Date(timeIntervalSince1970: Double(floorDiv(seconds - mondayOffset, spanSeconds) * spanSeconds + mondayOffset))
        default:
            return Date(timeIntervalSince1970: Double(floorDiv(seconds, spanSeconds) * spanSeconds))
        }
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }
}
