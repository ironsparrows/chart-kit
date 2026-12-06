/// The span one bar covers: a positive count of a calendar-free unit.
///
/// Equality is structural, so `.minutes(60)` and `.hours(1)` are different
/// values even though they span the same time.
public struct Timeframe: Hashable, Sendable, Codable {
    /// How many units one bar spans. Always positive.
    public var value: Int
    /// The unit `value` counts.
    public var unit: Unit

    /// Creates a timeframe. `value` must be positive.
    public init(value: Int, unit: Unit) {
        precondition(value > 0, "A timeframe needs a positive value.")
        self.value = value
        self.unit = unit
    }

    /// The span in seconds. A month counts as 30 days.
    public var duration: Duration {
        .seconds(Int64(value) * unit.seconds)
    }

    /// The timeframe in short form, such as `"30s"`, `"15m"`, `"4h"`, `"1D"`, `"1W"` or `"1mo"`.
    var abbreviation: String {
        "\(value)\(unit.abbreviation)"
    }

    private enum CodingKeys: String, CodingKey {
        case value, unit
    }

    /// Throws `DecodingError` when `value` is not positive.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decode(Int.self, forKey: .value)
        guard value > 0 else {
            throw DecodingError.dataCorruptedError(
                forKey: .value, in: container, debugDescription: "A timeframe needs a positive value.")
        }
        self.value = value
        self.unit = try container.decode(Unit.self, forKey: .unit)
    }

    // MARK: - Unit

    /// The calendar-free unit of a `Timeframe`. Encodes as its `name`.
    public struct Unit: Hashable, Sendable, Codable {
        /// The unit label, such as `"minute"`.
        public let name: String
        let seconds: Int64
        /// The suffix of a timeframe's short form, such as `"m"` for minutes and `"mo"` for months.
        let abbreviation: String

        private init(_ name: String, seconds: Int64, abbreviation: String) {
            self.name = name
            self.seconds = seconds
            self.abbreviation = abbreviation
        }

        /// Throws `DecodingError` for a name that is not a known unit.
        public init(from decoder: any Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            guard let unit = Unit.known.first(where: { $0.name == name }) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Unknown timeframe unit \(name)."))
            }
            self = unit
        }

        /// Encodes as its bare `name` string.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(name)
        }

        private static let known = [second, minute, hour, day, week, month]

        /// One second.
        public static let second = Unit("second", seconds: 1, abbreviation: "s")
        /// One minute.
        public static let minute = Unit("minute", seconds: 60, abbreviation: "m")
        /// One hour.
        public static let hour = Unit("hour", seconds: 3_600, abbreviation: "h")
        /// One day.
        public static let day = Unit("day", seconds: 86_400, abbreviation: "D")
        /// One week.
        public static let week = Unit("week", seconds: 604_800, abbreviation: "W")
        /// One month.
        public static let month = Unit("month", seconds: 2_592_000, abbreviation: "mo")
    }

    // MARK: - Factories

    /// A timeframe of `value` seconds; `value` must be positive.
    public static func seconds(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .second) }
    /// A timeframe of `value` minutes; `value` must be positive.
    public static func minutes(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .minute) }
    /// A timeframe of `value` hours; `value` must be positive.
    public static func hours(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .hour) }
    /// A timeframe of `value` days; `value` must be positive.
    public static func days(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .day) }
    /// A timeframe of `value` weeks; `value` must be positive.
    public static func weeks(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .week) }
    /// A timeframe of `value` months; `value` must be positive.
    public static func months(_ value: Int) -> Timeframe { Timeframe(value: value, unit: .month) }

    /// 1 minute.
    public static let oneMinute = Timeframe.minutes(1)
    /// 5 minutes.
    public static let fiveMinutes = Timeframe.minutes(5)
    /// 15 minutes.
    public static let fifteenMinutes = Timeframe.minutes(15)
    /// 30 minutes.
    public static let thirtyMinutes = Timeframe.minutes(30)
    /// 1 hour.
    public static let oneHour = Timeframe.hours(1)
    /// 4 hours.
    public static let fourHours = Timeframe.hours(4)
    /// 1 day.
    public static let oneDay = Timeframe.days(1)
    /// 1 week.
    public static let oneWeek = Timeframe.weeks(1)
    /// 1 month.
    public static let oneMonth = Timeframe.months(1)
}
