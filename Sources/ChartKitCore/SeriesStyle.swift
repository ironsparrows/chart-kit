/// How a series is drawn. Encodes as its name.
public struct SeriesStyle: Hashable, Sendable, Codable {
    package let rawValue: String

    private init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// Throws `DecodingError` for a name that is not a known style.
    public init(from decoder: any Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        guard let style = SeriesStyle.known.first(where: { $0.rawValue == name }) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown series style \(name)."))
        }
        self = style
    }

    /// Encodes the style's name.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    private static let known = [
        candles, hollowCandles, bars, heikinAshi, line, lineWithMarkers, stepLine, area, baseline, columns,
    ]

    /// Filled candlesticks.
    public static let candles = SeriesStyle("candles")
    /// Candlesticks hollow when the close is above the open.
    public static let hollowCandles = SeriesStyle("hollowCandles")
    /// OHLC bars.
    public static let bars = SeriesStyle("bars")
    /// Heikin-Ashi candles.
    public static let heikinAshi = SeriesStyle("heikinAshi")
    /// Close-price line.
    public static let line = SeriesStyle("line")
    /// Close-price line with a marker on each bar.
    public static let lineWithMarkers = SeriesStyle("lineWithMarkers")
    /// Close-price line drawn in steps.
    public static let stepLine = SeriesStyle("stepLine")
    /// Close-price line with the area below filled.
    public static let area = SeriesStyle("area")
    /// Close-price area split around a base value.
    public static let baseline = SeriesStyle("baseline")
    /// Close-price columns.
    public static let columns = SeriesStyle("columns")
}
