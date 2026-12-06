import Foundation
import Testing

@testable import ChartKitCore

@Suite("Timeframe")
struct TimeframeTests {
    @Test(arguments: [
        (Timeframe.oneHour, Duration.seconds(3_600)), (.fourHours, .seconds(14_400)),
        (.oneDay, .seconds(86_400)), (.oneWeek, .seconds(604_800)), (.oneMonth, .seconds(2_592_000)),
    ])
    func `duration counts the whole period`(timeframe: Timeframe, expected: Duration) {
        #expect(timeframe.duration == expected)
    }

    @Test func `the same period built two ways is not equal`() {
        #expect(Timeframe.minutes(60) != .hours(1))
    }
}
