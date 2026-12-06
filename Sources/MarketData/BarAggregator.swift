package import Foundation
package import ChartKitCore

/// Folds bars into coarser timeframes and trades into a forming bar. Buckets align to UTC:
/// weeks start Monday 00:00 and months are calendar months.
package struct BarAggregator: Sendable {
    private var forming: Bar?
    private var lastTrade: Date?
    private var ticked = false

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
    ///
    /// Returns `nil` and changes nothing for a trade that arrived out of order: one older than the
    /// last applied trade, or in a bucket before the forming bar.
    @discardableResult
    package mutating func apply(trade price: Double, size: Double, at time: Date, timeframe: Timeframe) -> Bar? {
        let start = Self.bucketStart(of: time, timeframe: timeframe)
        if let forming, start < forming.time { return nil }
        if let lastTrade, time < lastTrade, forming?.time == start { return nil }
        lastTrade = time
        ticked = true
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

    /// Takes a bar fetched from REST into the forming bar and returns the result, or `nil` when nothing changed.
    ///
    /// An older bar is ignored and a newer one replaces the forming bar. For the same bucket the
    /// bars merge: highest high, lowest low, larger volume, and the close of the last trade when
    /// trades were applied.
    @discardableResult
    package mutating func seed(_ bar: Bar) -> Bar? {
        guard let current = forming else {
            forming = bar
            ticked = false
            return bar
        }
        if bar.time < current.time { return nil }
        if bar.time > current.time {
            forming = bar
            ticked = false
            lastTrade = nil
            return bar
        }
        var merged = bar
        merged.high = max(bar.high, current.high)
        merged.low = min(bar.low, current.low)
        merged.volume = (bar.volume ?? 0) >= (current.volume ?? 0) ? bar.volume : current.volume
        if ticked { merged.close = current.close }
        guard merged != current else { return nil }
        forming = merged
        return merged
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
