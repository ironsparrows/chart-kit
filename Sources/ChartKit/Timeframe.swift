/// The span one bar covers: a positive count of a calendar-free unit.
///
/// Equality is structural, so `.minutes(60)` and `.hours(1)` are different
/// values even though they span the same time.
public struct Timeframe: Hashable, Sendable, Codable {
    /// How many units one bar spans. Always positive.
    public let value: Int
    /// The unit `value` counts.
    public let unit: Unit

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
        /// Every unit there is, so code can map each one in an exhaustive `switch`.
        enum Kind: String, Sendable {
            case second, minute, hour, day, week, month
        }

        let kind: Kind

        private init(_ kind: Kind) {
            self.kind = kind
        }

        /// The unit label, such as `"minute"`.
        public var name: String { kind.rawValue }

        /// The span of one unit in seconds; a month counts as 30 days.
        var seconds: Int64 {
            switch kind {
            case .second: 1
            case .minute: 60
            case .hour: 3_600
            case .day: 86_400
            case .week: 604_800
            case .month: 2_592_000
            }
        }

        /// The suffix of a timeframe's short form, such as `"m"` for minutes and `"mo"` for months.
        var abbreviation: String {
            switch kind {
            case .second: "s"
            case .minute: "m"
            case .hour: "h"
            case .day: "D"
            case .week: "W"
            case .month: "mo"
            }
        }

        /// Throws `DecodingError` for a name that is not a known unit.
        public init(from decoder: any Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            guard let kind = Kind(rawValue: name) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Unknown timeframe unit \(name)."))
            }
            self.init(kind)
        }

        /// Encodes as its bare `name` string.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(name)
        }

        /// One second.
        public static let second = Unit(.second)
        /// One minute.
        public static let minute = Unit(.minute)
        /// One hour.
        public static let hour = Unit(.hour)
        /// One day.
        public static let day = Unit(.day)
        /// One week.
        public static let week = Unit(.week)
        /// One month.
        public static let month = Unit(.month)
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
