import ChartKitCore
import Testing
@testable import ChartKit

@Suite("Vela timeframes")
struct VelaTimeframeTests {
    @Test(arguments: [
        (Timeframe.seconds(30), "30S"), (.oneMinute, "1"), (.fiveMinutes, "5"), (.oneHour, "60"), (.fourHours, "240"),
        (.oneDay, "1D"), (.oneWeek, "W"), (.weeks(2), "2W"), (.oneMonth, "1M"), (.months(3), "3M"),
    ])
    func `each timeframe has its Vela value`(timeframe: Timeframe, value: String) {
        #expect(VelaBridge.timeframe(timeframe) == value)
        #expect(VelaBridge.timeframe(value) == timeframe)
    }

    @Test(arguments: [
        ("D", Timeframe.oneDay), ("1W", .oneWeek), ("M", .oneMonth), ("90", .minutes(90)), ("120", .hours(2)),
        ("2D", .days(2)),
    ])
    func `other Vela spellings parse`(value: String, timeframe: Timeframe) {
        #expect(VelaBridge.timeframe(value) == timeframe)
    }

    @Test(arguments: ["", "0", "-5", "1m", "1T", "S", "12X", "1.5"])
    func `values Vela never sends do not parse`(value: String) {
        #expect(VelaBridge.timeframe(value) == nil)
    }
}
