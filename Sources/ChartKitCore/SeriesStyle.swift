/// How a series is drawn. Encodes as its name.
public struct SeriesStyle: Hashable, Sendable, Codable {
    /// Every style there is, so an engine can map each one in an exhaustive `switch`.
    package enum Name: String, Sendable {
        case candles, hollowCandles, bars, heikinAshi, line, lineWithMarkers, stepLine, area, baseline, columns
    }

    package let name: Name

    private init(_ name: Name) {
        self.name = name
    }

    /// Throws `DecodingError` for a name that is not a known style.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawName = try container.decode(String.self)
        guard let name = Name(rawValue: rawName) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown series style \(rawName).")
        }
        self.init(name)
    }

    /// Encodes the style's name.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name.rawValue)
    }

    /// Filled candlesticks.
    public static let candles = SeriesStyle(.candles)
    /// Candlesticks hollow when the close is above the open.
    public static let hollowCandles = SeriesStyle(.hollowCandles)
    /// OHLC bars.
    public static let bars = SeriesStyle(.bars)
    /// Heikin-Ashi candles.
    public static let heikinAshi = SeriesStyle(.heikinAshi)
    /// Close-price line.
    public static let line = SeriesStyle(.line)
    /// Close-price line with a marker on each bar.
    public static let lineWithMarkers = SeriesStyle(.lineWithMarkers)
    /// Close-price line drawn in steps.
    public static let stepLine = SeriesStyle(.stepLine)
    /// Close-price line with the area below filled.
    public static let area = SeriesStyle(.area)
    /// Close-price area split around a base value.
    public static let baseline = SeriesStyle(.baseline)
    /// Close-price columns.
    public static let columns = SeriesStyle(.columns)
}
