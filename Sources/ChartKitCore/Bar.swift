public import Foundation

/// One OHLC candle. Volume is absent for sources that do not report it.
public struct Bar: Hashable, Sendable, Codable {
    public var time: Date
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Double?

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
    public var symbol: Symbol
    public var timeframe: Timeframe
    public var range: Range

    public init(symbol: Symbol, timeframe: Timeframe, range: Range = Range()) {
        self.symbol = symbol
        self.timeframe = timeframe
        self.range = range
    }

    public struct Range: Hashable, Sendable {
        public var from: Date?
        public var to: Date?
        public var limit: Int?

        public init(from: Date? = nil, to: Date? = nil, limit: Int? = nil) {
            self.from = from
            self.to = to
            self.limit = limit
        }
    }
}
