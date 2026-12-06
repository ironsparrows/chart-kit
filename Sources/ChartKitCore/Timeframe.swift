/// The span one bar covers: a positive count of a calendar-free unit.
///
/// Equality is structural, so `.minutes(60)` and `.hours(1)` are different
/// values even though they span the same time.
public struct Timeframe: Hashable, Sendable, Codable {
    public var value: Int
    public var unit: Unit

    public init(value: Int, unit: Unit) {
        precondition(value > 0, "A timeframe needs a positive value.")
        self.value = value
        self.unit = unit
    }

    /// The span in seconds. A month counts as 30 days.
    public var duration: Duration {
        .seconds(Int64(value) * unit.seconds)
    }

    // MARK: - Unit

    public struct Unit: Hashable, Sendable, Codable {
        public let name: String
        let seconds: Int64

        private init(_ name: String, seconds: Int64) {
            self.name = name
            self.seconds = seconds
        }

        public static let second = Unit("second", seconds: 1)
        public static let minute = Unit("minute", seconds: 60)
        public static let hour = Unit("hour", seconds: 3_600)
        public static let day = Unit("day", seconds: 86_400)
        public static let week = Unit("week", seconds: 604_800)
        public static let month = Unit("month", seconds: 2_592_000)
    }

    // MARK: - Factories

    public static func seconds(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .second) }
    public static func minutes(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .minute) }
    public static func hours(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .hour) }
    public static func days(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .day) }
    public static func weeks(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .week) }
    public static func months(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .month) }

    public static let oneMinute = Timeframe.minutes(1)
    public static let fiveMinutes = Timeframe.minutes(5)
    public static let fifteenMinutes = Timeframe.minutes(15)
    public static let thirtyMinutes = Timeframe.minutes(30)
    public static let oneHour = Timeframe.hours(1)
    public static let fourHours = Timeframe.hours(4)
    public static let oneDay = Timeframe.days(1)
    public static let oneWeek = Timeframe.weeks(1)
    public static let oneMonth = Timeframe.months(1)
}
