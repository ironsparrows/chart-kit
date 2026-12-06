public import Foundation

/// One OHLC candle. Volume is absent for sources that do not report it.
public struct Bar: Hashable, Sendable, Codable {
    /// Opening time of the bar.
    public var time: Date
    /// Opening price.
    public var open: Double
    /// Highest price.
    public var high: Double
    /// Lowest price.
    public var low: Double
    /// Closing price.
    public var close: Double
    /// Traded volume, or `nil` when the source does not report it.
    public var volume: Double?

    /// Creates a bar.
    public init(time: Date, open: Double, high: Double, low: Double, close: Double, volume: Double? = nil) {
        self.time = time
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
    }
}

/// What to fetch: a symbol at a timeframe over a range.
public struct BarRequest: Hashable, Sendable {
    /// The market to fetch.
    public var symbol: Symbol
    /// The span of each bar.
    public var timeframe: Timeframe
    /// The window of bars wanted.
    public var range: Range

    /// Creates a request; the default range leaves every bound open.
    public init(symbol: Symbol, timeframe: Timeframe, range: Range = Range()) {
        self.symbol = symbol
        self.timeframe = timeframe
        self.range = range
    }

    /// The window of a request. A `nil` bound is open.
    public struct Range: Hashable, Sendable {
        /// Earliest bar time wanted.
        public var from: Date?
        /// Latest bar time wanted.
        public var to: Date?
        /// Most bars to return.
        public var limit: Int?

        /// Creates a range.
        public init(from: Date? = nil, to: Date? = nil, limit: Int? = nil) {
            self.from = from
            self.to = to
            self.limit = limit
        }
    }
}
