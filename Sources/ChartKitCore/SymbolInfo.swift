public import Foundation

/// What the chart knows about a symbol beyond its identifier.
public struct SymbolInfo: Hashable, Sendable, Codable {
    /// The symbol described.
    public var symbol: Symbol
    /// Display name, such as `"Bitcoin / TetherUS"`.
    public var name: String?
    /// Exchange name.
    public var exchange: String?
    /// The asset class, when known.
    public var kind: Kind?
    /// Time zone the chart shows times in. Defaults to UTC.
    public var timeZone: TimeZone
    /// When the market trades. Defaults to `.continuous`.
    public var session: TradingSession
    /// Smallest price step, or `nil` to let the chart infer it.
    public var priceIncrement: Double?
    /// Which timeframes the symbol offers, or `nil` for no restriction.
    public var timeframes: SupportedTimeframes?
    /// Whether the symbol has a volume series.
    public var hasVolume: Bool
    /// Icon shown next to the symbol.
    public var iconURL: URL?

    /// Creates symbol facts; only `symbol` is required.
    public init(
        symbol: Symbol, name: String? = nil, exchange: String? = nil, kind: Kind? = nil,
        timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!, session: TradingSession = .continuous,
        priceIncrement: Double? = nil, timeframes: SupportedTimeframes? = nil, hasVolume: Bool = true,
        iconURL: URL? = nil
    ) {
        self.symbol = symbol
        self.name = name
        self.exchange = exchange
        self.kind = kind
        self.timeZone = timeZone
        self.session = session
        self.priceIncrement = priceIncrement
        self.timeframes = timeframes
        self.hasVolume = hasVolume
        self.iconURL = iconURL
    }

    // MARK: - Kind

    /// The asset class of a symbol. Encodes as its `name`.
    public struct Kind: Hashable, Sendable, Codable {
        /// The class label, such as `"crypto"`.
        public let name: String

        private init(_ name: String) {
            self.name = name
        }

        /// Throws `DecodingError` for a name that is not a known kind.
        public init(from decoder: any Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            guard let kind = Kind.known.first(where: { $0.name == name }) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Unknown symbol kind \(name)."))
            }
            self = kind
        }

        /// Encodes the kind's name.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(name)
        }

        private static let known = [crypto, stock, forex, futures, index]

        /// Cryptocurrency pair.
        public static let crypto = Kind("crypto")
        /// Equity.
        public static let stock = Kind("stock")
        /// Currency pair.
        public static let forex = Kind("forex")
        /// Futures contract.
        public static let futures = Kind("futures")
        /// Market index.
        public static let index = Kind("index")
    }
}

// MARK: - Trading hours

/// A wall-clock time in the symbol's time zone.
public struct TimeOfDay: Hashable, Sendable, Codable, Comparable {
    /// Hour, `0...23`.
    public let hour: Int
    /// Minute, `0...59`.
    public let minute: Int

    /// Creates a time; `hour` must be `0...23` and `minute` `0...59`.
    public init(hour: Int, minute: Int) {
        precondition((0...23).contains(hour) && (0...59).contains(minute), "A time of day needs a valid hour and minute.")
        self.hour = hour
        self.minute = minute
    }

    private enum CodingKeys: String, CodingKey {
        case hour, minute
    }

    /// Throws `DecodingError` when `hour` or `minute` is out of range.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hour = try container.decode(Int.self, forKey: .hour)
        let minute = try container.decode(Int.self, forKey: .minute)
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "A time of day needs a valid hour and minute."))
        }
        self.hour = hour
        self.minute = minute
    }

    /// Orders by hour, then minute.
    public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool {
        (lhs.hour, lhs.minute) < (rhs.hour, rhs.minute)
    }

    /// The time as four digits, such as `"0930"`.
    package var hhmm: String {
        let pad = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
        return pad(hour) + pad(minute)
    }
}

/// When a market trades.
public struct TradingSession: Hashable, Sendable, Codable {
    package let opens: TimeOfDay?
    package let closes: TimeOfDay?
    package let extended: ClosedRange<TimeOfDay>?

    private init(opens: TimeOfDay?, closes: TimeOfDay?, extended: ClosedRange<TimeOfDay>?) {
        self.opens = opens
        self.closes = closes
        self.extended = extended
    }

    private enum CodingKeys: String, CodingKey {
        case opens, closes, extended
    }

    /// Throws `DecodingError` when only one of `opens` and `closes` is present, or `extended` has no regular hours.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let opens = try container.decodeIfPresent(TimeOfDay.self, forKey: .opens)
        let closes = try container.decodeIfPresent(TimeOfDay.self, forKey: .closes)
        let extended = try container.decodeIfPresent(ClosedRange<TimeOfDay>.self, forKey: .extended)
        guard (opens == nil) == (closes == nil), opens != nil || extended == nil else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "A trading session needs both opens and closes, or neither."))
        }
        self.init(opens: opens, closes: closes, extended: extended)
    }

    /// Encodes only the hours that are set.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(opens, forKey: .opens)
        try container.encodeIfPresent(closes, forKey: .closes)
        try container.encodeIfPresent(extended, forKey: .extended)
    }

    /// Trades around the clock.
    public static let continuous = TradingSession(opens: nil, closes: nil, extended: nil)

    /// Trades between `opens` and `closes`, with optional pre- and post-market hours spanning `extended`.
    public static func regular(opens: TimeOfDay, closes: TimeOfDay, extended: ClosedRange<TimeOfDay>? = nil) -> TradingSession {
        TradingSession(opens: opens, closes: closes, extended: extended)
    }
}

/// The timeframes a symbol offers.
public struct SupportedTimeframes: Hashable, Sendable, Codable {
    /// The smallest timeframe available.
    public var finest: Timeframe
    /// The timeframe to open with, or `nil` to let the chart choose.
    public var preferred: Timeframe?
    /// An exhaustive list, when the symbol offers only these.
    public var only: [Timeframe]?

    /// Creates the set of offered timeframes.
    public init(finest: Timeframe, preferred: Timeframe? = nil, only: [Timeframe]? = nil) {
        self.finest = finest
        self.preferred = preferred
        self.only = only
    }
}
