import Foundation
import Testing

@testable import ChartKit

@Suite("Timeframe")
struct TimeframeTests {
    @Test(arguments: [
        (Timeframe.oneHour, Duration.seconds(3_600)), (.fourHours, .seconds(14_400)),
        (.oneDay, .seconds(86_400)), (.oneWeek, .seconds(604_800)), (.oneMonth, .seconds(2_592_000)),
    ])
    func `duration counts the whole period`(timeframe: Timeframe, expected: Duration) {
        #expect(timeframe.duration == expected)
    }

    @Test(arguments: [
        (Timeframe.seconds(30), "30s"), (.oneMinute, "1m"), (.fifteenMinutes, "15m"), (.oneHour, "1h"),
        (.fourHours, "4h"), (.oneDay, "1D"), (.oneWeek, "1W"), (.weeks(2), "2W"), (.oneMonth, "1mo"),
        (.months(3), "3mo"),
    ])
    func `the abbreviation joins the value and the unit's suffix`(timeframe: Timeframe, expected: String) {
        #expect(timeframe.abbreviation == expected)
    }

    @Test func `the same period built two ways is not equal`() {
        #expect(Timeframe.minutes(60) != .hours(1))
    }
}
