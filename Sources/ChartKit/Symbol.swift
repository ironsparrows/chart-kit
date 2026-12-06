/// A market identifier, optionally scoped to a data source (`BINANCE:BTCUSDT`).
///
/// The source is always uppercased. Encodes and decodes as its `description`.
public struct Symbol: Hashable, Sendable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The uppercased data source, or `nil` for a bare ticker.
    public let source: String?
    /// The ticker, which may itself contain colons (`xyz:TSLA`).
    public let ticker: String

    /// Creates a symbol; `source` is uppercased.
    public init(_ ticker: String, source: String? = nil) {
        self.source = source?.uppercased()
        self.ticker = ticker
    }

    /// Splits at the first `:`; text without one is a bare ticker.
    public init(parsing text: String) {
        if let colon = text.firstIndex(of: ":") {
            self.init(String(text[text.index(after: colon)...]), source: String(text[..<colon]))
        } else {
            self.init(text)
        }
    }

    /// Parses the literal as `init(parsing:)` does.
    public init(stringLiteral value: String) {
        self.init(parsing: value)
    }

    /// `SOURCE:TICKER`, or the bare ticker when there is no source.
    public var description: String {
        source.map { "\($0):\(ticker)" } ?? ticker
    }

    /// Decodes from its text form.
    public init(from decoder: any Decoder) throws {
        self.init(parsing: try decoder.singleValueContainer().decode(String.self))
    }

    /// Encodes as its `description` string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
