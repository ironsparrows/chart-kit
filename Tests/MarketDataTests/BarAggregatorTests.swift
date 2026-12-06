import ChartKitCore
import Foundation
import Testing

@testable import MarketData

@Suite
struct BarAggregatorTests {
    /// 2024-01-01 00:00 UTC, a Monday.
    private let monday = Date(timeIntervalSince1970: 1_704_067_200)

    private func hour(_ offset: Int, open: Double, high: Double, low: Double, close: Double, volume: Double? = 1) -> Bar {
        Bar(time: monday.addingTimeInterval(Double(offset) * 3_600), open: open, high: high, low: low, close: close, volume: volume)
    }

    @Test
    func `aggregating hourly bars into four hours keeps open, max high, min low, last close and summed volume`() {
        let bars = [
            hour(0, open: 10, high: 12, low: 9, close: 11),
            hour(1, open: 11, high: 15, low: 10, close: 14),
            hour(2, open: 14, high: 14, low: 8, close: 9),
            hour(3, open: 9, high: 10, low: 9, close: 10),
            hour(4, open: 10, high: 11, low: 10, close: 11),
        ]
        let result = BarAggregator.aggregate(bars, from: .oneHour, to: .fourHours)
        #expect(result == [
            Bar(time: monday, open: 10, high: 15, low: 8, close: 10, volume: 4),
            Bar(time: monday.addingTimeInterval(4 * 3_600), open: 10, high: 11, low: 10, close: 11, volume: 1),
        ])
    }

    @Test
    func `weeks start on Monday UTC`() {
        let sunday = monday.addingTimeInterval(-3_600)
        let tuesday = monday.addingTimeInterval(86_400 + 7 * 3_600)
        let bars = [
            Bar(time: sunday, open: 1, high: 2, low: 1, close: 2),
            Bar(time: tuesday, open: 2, high: 3, low: 2, close: 3),
        ]
        let result = BarAggregator.aggregate(bars, from: .oneDay, to: .oneWeek)
        #expect(result.map(\.time) == [monday.addingTimeInterval(-7 * 86_400), monday])
        #expect(result.map(\.volume) == [nil, nil])
    }

    @Test
    func `months are calendar months in UTC`() {
        let january31 = monday.addingTimeInterval(30 * 86_400)
        let february1 = monday.addingTimeInterval(31 * 86_400)
        let bars = [
            Bar(time: monday, open: 1, high: 1, low: 1, close: 1),
            Bar(time: january31, open: 2, high: 2, low: 2, close: 2),
            Bar(time: february1, open: 3, high: 3, low: 3, close: 3),
        ]
        let result = BarAggregator.aggregate(bars, from: .oneDay, to: .oneMonth)
        #expect(result.map(\.time) == [monday, february1])
        #expect(result.map(\.close) == [2, 3])
    }

    @Test
    func `trades build a forming bar and a new bucket starts a new bar`() {
        var aggregator = BarAggregator()
        let first = aggregator.apply(trade: 100, size: 1, at: monday.addingTimeInterval(5), timeframe: .oneMinute)
        let second = aggregator.apply(trade: 105, size: 2, at: monday.addingTimeInterval(20), timeframe: .oneMinute)
        let third = aggregator.apply(trade: 98, size: 3, at: monday.addingTimeInterval(40), timeframe: .oneMinute)
        let next = aggregator.apply(trade: 99, size: 1, at: monday.addingTimeInterval(61), timeframe: .oneMinute)
        #expect(first == Bar(time: monday, open: 100, high: 100, low: 100, close: 100, volume: 1))
        #expect(second == Bar(time: monday, open: 100, high: 105, low: 100, close: 105, volume: 3))
        #expect(third == Bar(time: monday, open: 100, high: 105, low: 98, close: 98, volume: 6))
        #expect(next == Bar(time: monday.addingTimeInterval(60), open: 99, high: 99, low: 99, close: 99, volume: 1))
    }

    @Test
    func `a seeded bar is extended by the next trade in its bucket`() {
        var aggregator = BarAggregator()
        aggregator.seed(Bar(time: monday, open: 100, high: 110, low: 90, close: 105, volume: 10))
        let bar = aggregator.apply(trade: 120, size: 2, at: monday.addingTimeInterval(30), timeframe: .oneMinute)
        #expect(bar == Bar(time: monday, open: 100, high: 120, low: 90, close: 120, volume: 12))
    }

    @Test
    func `a seed older than the forming bar is ignored`() {
        var aggregator = BarAggregator()
        _ = aggregator.apply(trade: 100, size: 1, at: monday.addingTimeInterval(60), timeframe: .oneMinute)
        aggregator.seed(Bar(time: monday, open: 1, high: 1, low: 1, close: 1, volume: 1))
        let bar = aggregator.apply(trade: 101, size: 1, at: monday.addingTimeInterval(70), timeframe: .oneMinute)
        #expect(bar?.open == 100)
    }

    @Test
    func `an older bucket after a newer one leaves the forming bar intact`() {
        var aggregator = BarAggregator()
        let newer = aggregator.apply(trade: 100, size: 1, at: monday.addingTimeInterval(61), timeframe: .oneMinute)
        let stale = aggregator.apply(trade: 90, size: 1, at: monday.addingTimeInterval(59), timeframe: .oneMinute)
        let next = aggregator.apply(trade: 101, size: 1, at: monday.addingTimeInterval(70), timeframe: .oneMinute)
        #expect(stale == nil)
        #expect(next == Bar(time: monday.addingTimeInterval(60), open: 100, high: 101, low: 100, close: 101, volume: 2))
        #expect(newer?.close == 100)
    }

    @Test
    func `an older trade in the same bucket does not change the close`() {
        var aggregator = BarAggregator()
        aggregator.apply(trade: 100, size: 1, at: monday.addingTimeInterval(30), timeframe: .oneMinute)
        let stale = aggregator.apply(trade: 50, size: 1, at: monday.addingTimeInterval(10), timeframe: .oneMinute)
        let next = aggregator.apply(trade: 102, size: 1, at: monday.addingTimeInterval(40), timeframe: .oneMinute)
        #expect(stale == nil)
        #expect(next == Bar(time: monday, open: 100, high: 102, low: 100, close: 102, volume: 2))
    }

    @Test
    func `a seed from an older bucket after a rollover returns nothing`() {
        var aggregator = BarAggregator()
        aggregator.apply(trade: 100, size: 1, at: monday.addingTimeInterval(61), timeframe: .oneMinute)
        #expect(aggregator.seed(Bar(time: monday, open: 1, high: 1, low: 1, close: 1, volume: 1)) == nil)
    }

    @Test
    func `a seed of the same bucket merges with the trades applied`() {
        var aggregator = BarAggregator()
        aggregator.apply(trade: 100, size: 1, at: monday.addingTimeInterval(5), timeframe: .oneMinute)
        aggregator.apply(trade: 120, size: 1, at: monday.addingTimeInterval(10), timeframe: .oneMinute)
        let merged = aggregator.seed(Bar(time: monday, open: 99, high: 110, low: 95, close: 105, volume: 1.5))
        #expect(merged == Bar(time: monday, open: 99, high: 120, low: 95, close: 120, volume: 2))
        #expect(aggregator.seed(Bar(time: monday, open: 99, high: 110, low: 95, close: 105, volume: 1.5)) == nil)
    }

    @Test
    func `a seed of the same bucket before any trade takes the candle close`() {
        var aggregator = BarAggregator()
        aggregator.seed(Bar(time: monday, open: 100, high: 110, low: 90, close: 105, volume: 10))
        let again = aggregator.seed(Bar(time: monday, open: 100, high: 111, low: 90, close: 108, volume: 11))
        #expect(again == Bar(time: monday, open: 100, high: 111, low: 90, close: 108, volume: 11))
    }
}
