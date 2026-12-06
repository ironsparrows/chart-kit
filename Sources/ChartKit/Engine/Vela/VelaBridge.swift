import ChartKitCore
import Foundation

/// Translates between ChartKit's values and the JSON the chart page sends and receives.
///
/// Encoders that answer data requests are `nonisolated` so large replies can be built off the main actor.
enum VelaBridge {
    /// A message from the page.
    enum Inbound: Sendable, Equatable {
        /// Vela asks a source for history.
        case bars(BarRequest)
        /// Vela asks the named source for its symbols.
        case symbols(source: String)
        /// Vela asks a source for facts about a symbol.
        case symbolInfo(Symbol)
        /// Vela opens a live stream, identified by `id`.
        case subscribe(id: Int, symbol: Symbol, timeframe: Timeframe)
        /// Vela closes the live stream `id`.
        case unsubscribe(id: Int)
        case loadStarted
        /// A load ended with `barCount` bars painted.
        case loadEnded(barCount: Int)
        /// The chart is painted and interactive.
        case ready
        /// The chart switched market in place.
        case marketChanged(Symbol, Timeframe)
        /// The user picked another series style in the chart.
        case seriesStyleChanged(SeriesStyle)
        /// The visible time span moved; `nil` when nothing is shown.
        case visibleRangeChanged(DateInterval?)
        /// The crosshair moved; `nil` when it left the plot.
        case crosshair(Crosshair?)
        case tap(ChartTap)
        /// A script on the page threw.
        case scriptError(String)
    }

    // MARK: - From the page

    /// Decodes one page message. Throws `DecodingError` for an unknown kind or a malformed message.
    static func decodeInbound(_ json: String) throws -> Inbound {
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        func decode<Message: Decodable>(_: Message.Type) throws -> Message { try decoder.decode(Message.self, from: data) }

        let kind = try decode(Envelope.self).kind
        switch kind {
        case "bars":
            let message = try decode(BarsMessage.self)
            let range = BarRequest.Range(from: message.from.map(date), to: message.to.map(date), limit: message.limit)
            return .bars(
                BarRequest(
                    symbol: Symbol(message.ticker, source: message.source),
                    timeframe: try parse(message.timeframe), range: range))
        case "symbols":
            return .symbols(source: try decode(SymbolsMessage.self).source)
        case "symbolInfo":
            let message = try decode(SymbolInfoMessage.self)
            return .symbolInfo(Symbol(message.ticker, source: message.source))
        case "subscribe":
            let message = try decode(SubscribeMessage.self)
            return .subscribe(
                id: message.id, symbol: Symbol(message.ticker, source: message.source),
                timeframe: try parse(message.timeframe))
        case "unsubscribe":
            return .unsubscribe(id: try decode(UnsubscribeMessage.self).id)
        case "load:start":
            return .loadStarted
        case "load:end":
            return .loadEnded(barCount: try decode(LoadEndMessage.self).bars)
        case "ready":
            return .ready
        case "market:changed":
            let message = try decode(MarketChangedMessage.self)
            return .marketChanged(Symbol(parsing: message.symbol), try parse(message.timeframe))
        case "priceStyle:change":
            let style = try decode(PriceStyleMessage.self).to
            guard let seriesStyle = SeriesStyle(velaValue: style) else { throw corrupted("Unknown price style \(style).") }
            return .seriesStyleChanged(seriesStyle)
        case "viewport:changed":
            let message = try decode(ViewportMessage.self)
            guard let from = message.from, let to = message.to else { return .visibleRangeChanged(nil) }
            guard from <= to else { throw corrupted("The visible range ends before it starts.") }
            return .visibleRangeChanged(DateInterval(start: date(from), end: date(to)))
        case "crosshair":
            let message = try decode(CrosshairMessage.self)
            guard let time = message.time, let price = message.price else { return .crosshair(nil) }
            let bar = message.ohlc.map {
                Bar(time: date($0.time), open: $0.open, high: $0.high, low: $0.low, close: $0.close, volume: $0.volume)
            }
            return .crosshair(
                Crosshair(
                    time: date(time), price: price, pane: message.paneId.map(Pane.ID.init(rawValue:)), bar: bar,
                    values: message.values ?? [:]))
        case "tap":
            let message = try decode(TapMessage.self)
            return .tap(ChartTap(time: message.time.map(date), price: message.price, pane: message.paneId.map(Pane.ID.init(rawValue:))))
        case "jsError":
            return .scriptError(try decode(ScriptErrorMessage.self).message)
        default:
            throw corrupted("Unknown message kind \(kind).")
        }
    }

    // MARK: - To the page

    /// The options `chartkit.start` builds the workspace from.
    static func startJSON(_ setup: EngineSetup, debug: Bool) -> String {
        let configuration = setup.configuration
        let layoutMode =
            switch configuration.layoutMode {
            case .compact: "mobile"
            case .regular: "desktop"
            default: "auto"
            }
        return encode(
            StartPayload(
                symbol: setup.symbol.description, timeframe: setup.timeframe.velaValue,
                priceStyle: setup.seriesStyle.velaValue, theme: VelaTheme(setup.theme), layoutMode: layoutMode,
                timeframes: configuration.timeframes.map(\.velaValue), timezone: configuration.timeZone.identifier,
                locale: configuration.locale.identifier(.bcp47),
                sources: setup.sources.map { StartPayload.Source(name: $0.name, displayName: $0.displayName) },
                debug: debug))
    }

    /// The `setMarket` operation for `chartkit.perform`.
    static func setMarketJSON(_ symbol: Symbol, _ timeframe: Timeframe, force: Bool) -> String {
        encode(SetMarketOperation(symbol: symbol.description, timeframe: timeframe.velaValue, force: force))
    }

    /// The reply to a bars request: `{"bars":[[time, open, high, low, close, volume?], …]}`, times in
    /// milliseconds.
    ///
    /// Bars come out sorted by time with the last bar kept for each open time. A bar with a non-finite field
    /// is dropped, and a missing volume leaves its row at five numbers.
    nonisolated static func encodeBars(_ bars: [Bar]) -> String {
        #"{"bars":"# + rows(bars) + "}"
    }

    /// The payload of `chartkit.push`: `[{"id":n,"bars":[…]}, …]`, one entry per live subscription, with
    /// each entry's bars cleaned as `encodeBars` does.
    nonisolated static func pushJSON(_ batches: [(id: Int, bars: [Bar])]) -> String {
        "[" + batches.map { #"{"id":\#($0.id),"bars":"# + rows($0.bars) + "}" }.joined(separator: ",") + "]"
    }

    /// The reply that tells Vela a timeframe is never served, with the source's finest and suggested ones.
    nonisolated static func unavailableJSON(finest: Timeframe, suggested: Timeframe?) -> String {
        encode(UnavailableReply(unavailable: .init(finest: finest.velaValue, default: suggested?.velaValue)))
    }

    /// The reply for a request the source failed to answer.
    nonisolated static func errorJSON(_ message: String) -> String {
        encode(ErrorReply(error: message))
    }

    /// The reply to a symbols request: each symbol as Vela's symbol descriptor.
    nonisolated static func symbolsJSON(_ symbols: [SymbolInfo]) -> String {
        encode(
            SymbolsReply(
                symbols: symbols.map { .init(ticker: $0.symbol.ticker, description: $0.name, type: $0.kind?.name) }))
    }

    /// The reply to a symbol info request; `nil` leaves the facts to Vela.
    nonisolated static func symbolInfoReplyJSON(_ info: SymbolInfo?) -> String {
        encode(SymbolInfoReply(info: info.map(VelaSymbolInfo.init)))
    }

    /// `info` as Vela's symbol info object.
    nonisolated static func symbolInfoJSON(_ info: SymbolInfo) -> String {
        encode(VelaSymbolInfo(info))
    }

    #if DEBUG
    // MARK: - Debug

    /// The `debugLastBar` operation for `chartkit.perform`. The page runs it only after a debug start.
    static func debugLastBarJSON() -> String {
        encode(DebugOperation(op: "debugLastBar"))
    }

    /// The bar in a `debugLastBar` reply, `{"bar":[time, open, high, low, close, volume?]}`, or `nil` when the
    /// chart holds none.
    static func decodeDebugLastBar(_ json: String) throws -> Bar? {
        guard let row = try JSONDecoder().decode(DebugLastBarReply.self, from: Data(json.utf8)).bar else { return nil }
        guard row.count == 5 || row.count == 6 else { throw corrupted("A bar row holds \(row.count) numbers.") }
        return Bar(
            time: date(row[0]), open: row[1], high: row[2], low: row[3], close: row[4],
            volume: row.count == 6 ? row[5] : nil)
    }
    #endif

    // MARK: - Timeframes

    /// The Vela value of `timeframe`, such as `"60"` for one hour.
    nonisolated static func timeframe(_ timeframe: Timeframe) -> String { timeframe.velaValue }

    /// The timeframe a Vela value names, or `nil` for one ChartKit cannot express.
    nonisolated static func timeframe(_ value: String) -> Timeframe? { Timeframe(velaValue: value) }

    // MARK: - Conversions

    /// `bars` as an array of rows, sorted, one per open time and without non-finite values.
    private nonisolated static func rows(_ bars: [Bar]) -> String {
        var latest: [Date: Bar] = [:]
        for bar in bars where bar.isFinite { latest[bar.time] = bar }
        let rows = latest.values.sorted { $0.time < $1.time }.map { bar in
            let volume = bar.volume.map { ",\(number($0))" } ?? ""
            return "[\(number(bar.time.timeIntervalSince1970 * 1000)),\(number(bar.open)),\(number(bar.high)),"
                + "\(number(bar.low)),\(number(bar.close))\(volume)]"
        }
        return "[" + rows.joined(separator: ",") + "]"
    }

    private nonisolated static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // The wire types hold only strings, finite numbers and booleans, which always encode.
        return String(decoding: try! encoder.encode(value), as: UTF8.self)
    }

    /// A JSON number: whole values without a fraction, the rest in Swift's shortest round-trip form.
    private nonisolated static func number(_ value: Double) -> String {
        value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : "\(value)"
    }

    private static func date(_ milliseconds: Double) -> Date {
        Date(timeIntervalSince1970: milliseconds / 1000)
    }

    private static func parse(_ value: String) throws -> Timeframe {
        guard let timeframe = Timeframe(velaValue: value) else { throw corrupted("Unknown timeframe \(value).") }
        return timeframe
    }

    private static func corrupted(_ description: String) -> DecodingError {
        .dataCorrupted(.init(codingPath: [], debugDescription: description))
    }
}

// MARK: - Vela values

nonisolated private extension Timeframe {
    /// Seconds end in `S`, minutes and hours are bare minutes, then `D`, `W` (a bare `W` for one week) and `M`.
    var velaValue: String {
        switch unit {
        case .second: "\(value)S"
        case .minute: "\(value)"
        case .hour: "\(value * 60)"
        case .day: "\(value)D"
        case .week: value == 1 ? "W" : "\(value)W"
        case .month: "\(value)M"
        default: preconditionFailure("Timeframe has no unit beyond months.")
        }
    }

    /// Also accepts `D`, `1W` and `M`. Bare minutes that make whole hours become hours.
    init?(velaValue: String) {
        if let named = ["D": Timeframe.oneDay, "W": .oneWeek, "M": .oneMonth][velaValue] {
            self = named
            return
        }
        let units: [Character: Unit] = ["S": .second, "D": .day, "W": .week, "M": .month]
        if let suffix = velaValue.last, let unit = units[suffix] {
            guard let count = Int(velaValue.dropLast()), count > 0 else { return nil }
            self.init(value: count, unit: unit)
        } else {
            guard let minutes = Int(velaValue), minutes > 0 else { return nil }
            self = minutes.isMultiple(of: 60) ? .hours(minutes / 60) : .minutes(minutes)
        }
    }
}

nonisolated private extension SeriesStyle {
    /// Vela draws hollow candles as candles; the hollow body is a renderer setting.
    private static let velaValues: [SeriesStyle: String] = [
        .candles: "candles", .hollowCandles: "candles", .bars: "bars", .heikinAshi: "heikinashi", .line: "line",
        .lineWithMarkers: "linemarkers", .stepLine: "stepline", .area: "area", .baseline: "baseline", .columns: "columns",
    ]

    var velaValue: String { Self.velaValues[self] ?? "candles" }

    init?(velaValue: String) {
        guard velaValue != "candles" else {
            self = .candles
            return
        }
        guard let style = Self.velaValues.first(where: { $0.value == velaValue })?.key else { return nil }
        self = style
    }
}

nonisolated private extension Bar {
    var isFinite: Bool {
        [time.timeIntervalSince1970, open, high, low, close, volume ?? 0].allSatisfy(\.isFinite)
    }
}

// MARK: - Wire

private nonisolated struct Envelope: Decodable {
    let kind: String
}

private nonisolated struct BarsMessage: Decodable {
    let source: String
    let ticker: String
    let timeframe: String
    let from: Double?
    let to: Double?
    let limit: Int?
}

private nonisolated struct SymbolsMessage: Decodable {
    let source: String
}

private nonisolated struct SymbolInfoMessage: Decodable {
    let source: String
    let ticker: String
}

private nonisolated struct SubscribeMessage: Decodable {
    let id: Int
    let source: String
    let ticker: String
    let timeframe: String
}

private nonisolated struct UnsubscribeMessage: Decodable {
    let id: Int
}

private nonisolated struct LoadEndMessage: Decodable {
    let bars: Int
}

private nonisolated struct MarketChangedMessage: Decodable {
    let symbol: String
    let timeframe: String
}

private nonisolated struct PriceStyleMessage: Decodable {
    let to: String
}

private nonisolated struct ViewportMessage: Decodable {
    let from: Double?
    let to: Double?
}

private nonisolated struct CrosshairMessage: Decodable {
    struct OHLC: Decodable {
        let time: Double
        let open: Double
        let high: Double
        let low: Double
        let close: Double
        let volume: Double?
    }

    let time: Double?
    let price: Double?
    let paneId: String?
    let values: [String: Double]?
    let ohlc: OHLC?
}

private nonisolated struct TapMessage: Decodable {
    let time: Double?
    let price: Double?
    let paneId: String?
}

private nonisolated struct ScriptErrorMessage: Decodable {
    let message: String
}

private nonisolated struct StartPayload: Encodable {
    struct Source: Encodable {
        let name: String
        let displayName: String
    }

    let symbol: String
    let timeframe: String
    let priceStyle: String
    let theme: VelaTheme
    let layoutMode: String
    let timeframes: [String]
    let timezone: String
    let locale: String
    let sources: [Source]
    let debug: Bool
}

/// A built-in theme by name, or Vela's object of seven colors and a font.
private nonisolated enum VelaTheme: Encodable {
    case named(String)
    case colors(Colors)

    struct Colors: Encodable {
        let background: String
        let textColor: String
        let gridColor: String
        let borderColor: String
        let upColor: String
        let downColor: String
        let fontFamily: String
    }

    init(_ theme: ChartTheme.Resolved) {
        switch theme {
        case .builtIn(let name):
            self = .named(name)
        case .custom(let colors):
            self = .colors(
                Colors(
                    background: colors.background.cssValue, textColor: colors.text.cssValue,
                    gridColor: colors.grid.cssValue, borderColor: colors.border.cssValue, upColor: colors.up.cssValue,
                    downColor: colors.down.cssValue, fontFamily: colors.fontFamily))
        }
    }

    func encode(to encoder: any Encoder) throws {
        switch self {
        case .named(let name): try name.encode(to: encoder)
        case .colors(let colors): try colors.encode(to: encoder)
        }
    }
}

private nonisolated struct SetMarketOperation: Encodable {
    let op = "setMarket"
    let symbol: String
    let timeframe: String
    let force: Bool
}

#if DEBUG
private nonisolated struct DebugOperation: Encodable {
    let op: String
}

private nonisolated struct DebugLastBarReply: Decodable {
    let bar: [Double]?
}
#endif

private nonisolated struct UnavailableReply: Encodable {
    struct Hints: Encodable {
        let finest: String
        let `default`: String?
    }

    let unavailable: Hints
}

private nonisolated struct ErrorReply: Encodable {
    let error: String
}

private nonisolated struct SymbolsReply: Encodable {
    struct Descriptor: Encodable {
        let ticker: String
        let description: String?
        let type: String?
    }

    let symbols: [Descriptor]
}

private nonisolated struct SymbolInfoReply: Encodable {
    let info: VelaSymbolInfo?
}

private nonisolated struct VelaSymbolInfo: Encodable {
    struct Timeframes: Encodable {
        let finest: String
        let `default`: String?
        let list: [String]?
    }

    let ticker: String
    let description: String?
    let type: String?
    let timezone: String
    let session: String
    let sessionExtended: String?
    let timeframes: Timeframes?
    let volume: Bool
    let mintick: Double?

    enum CodingKeys: String, CodingKey {
        case ticker, description, type, timezone, session, timeframes, volume, mintick
        case sessionExtended = "session_extended"
    }

    init(_ info: SymbolInfo) {
        ticker = info.symbol.ticker
        description = info.name
        type = info.kind?.name
        timezone = info.timeZone.identifier
        let session = info.session
        if let opens = session.opens, let closes = session.closes {
            self.session = "\(opens.hhmm)-\(closes.hhmm)"
        } else {
            self.session = "24x7"
        }
        sessionExtended = session.extended.map { "\($0.lowerBound.hhmm)-\($0.upperBound.hhmm)" }
        timeframes = info.timeframes.map {
            Timeframes(finest: $0.finest.velaValue, default: $0.preferred?.velaValue, list: $0.only?.map(\.velaValue))
        }
        volume = info.hasVolume
        mintick = info.priceIncrement.flatMap { $0.isFinite ? $0 : nil }
    }
}
