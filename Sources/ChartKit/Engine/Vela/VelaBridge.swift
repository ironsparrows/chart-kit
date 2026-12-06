import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Translates between ChartKit's values and the JSON the chart page sends and receives.
///
/// Nonisolated, so encoders that answer data requests can build large replies off the main actor.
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
        /// The load of a market ended with `barCount` bars painted.
        case loadEnded(Symbol, Timeframe, barCount: Int)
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
        /// The chart's indicators changed; the list holds all of them.
        case indicatorsChanged([Indicator])
        /// The chart's drawings changed; the list holds all of them.
        case drawingsChanged([Drawing])
        /// The chart's panes changed; the list holds all of them, top to bottom.
        case panesChanged([Pane])
        /// A drawing tool was armed, or disarmed with `nil`.
        case drawingToolChanged(DrawingTool?)
        /// A script on the page threw.
        case scriptError(String)
        /// The chart's state changed; the snapshot holds it.
        case stateChanged(ChartSnapshot)
        /// The user asked to share the chart: a PNG of it, showing `symbol` at `timeframe`.
        case share(png: Data, symbol: Symbol, timeframe: Timeframe)
        /// The chart pastes the drawings on the system clipboard.
        case readClipboard
        /// The chart copies drawings, written as text, to the system clipboard.
        case writeClipboard(String)
    }

    // MARK: - From the page

    /// Decodes one page message and the session its page stamped on it, `nil` when it stamped none. Throws
    /// `DecodingError` for an unknown kind or a malformed message.
    static func decodeInbound(_ json: String) throws -> (session: Int?, inbound: Inbound) {
        let data = Data(json.utf8)
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        return (envelope.session, try decodeInbound(kind: envelope.kind, from: data))
    }

    /// Decodes the body of a page message of `kind`.
    private static func decodeInbound(kind: Envelope.Kind, from data: Data) throws -> Inbound {
        let decoder = JSONDecoder()
        func decode<Message: Decodable>(_: Message.Type) throws -> Message { try decoder.decode(Message.self, from: data) }

        switch kind {
        case .bars:
            let message = try decode(BarsMessage.self)
            let range = BarRequest.Range(
                from: message.from.map(Date.init(velaTime:)), to: message.to.map(Date.init(velaTime:)), limit: message.limit)
            return .bars(
                BarRequest(
                    symbol: Symbol(message.ticker, source: message.source),
                    timeframe: try parse(message.timeframe), range: range))
        case .symbols:
            return .symbols(source: try decode(SymbolsMessage.self).source)
        case .symbolInfo:
            let message = try decode(SymbolInfoMessage.self)
            return .symbolInfo(Symbol(message.ticker, source: message.source))
        case .subscribe:
            let message = try decode(SubscribeMessage.self)
            return .subscribe(
                id: message.id, symbol: Symbol(message.ticker, source: message.source),
                timeframe: try parse(message.timeframe))
        case .unsubscribe:
            return .unsubscribe(id: try decode(UnsubscribeMessage.self).id)
        case .loadStart:
            return .loadStarted
        case .loadEnd:
            let message = try decode(LoadEndMessage.self)
            return .loadEnded(Symbol(parsing: message.symbol), try parse(message.timeframe), barCount: message.bars)
        case .ready:
            return .ready
        case .marketChanged:
            let message = try decode(MarketChangedMessage.self)
            return .marketChanged(Symbol(parsing: message.symbol), try parse(message.timeframe))
        case .priceStyleChange:
            let message = try decode(PriceStyleMessage.self)
            guard let priceStyle = VelaPriceStyle(rawValue: message.to) else {
                throw corrupted("Unknown price style \(message.to).")
            }
            return .seriesStyleChanged(VelaSeriesStyle(priceStyle: priceStyle, candles: message.candles).seriesStyle)
        case .viewportChanged:
            let message = try decode(ViewportMessage.self)
            guard let from = message.from, let to = message.to else { return .visibleRangeChanged(nil) }
            guard from <= to else { throw corrupted("The visible range ends before it starts.") }
            return .visibleRangeChanged(DateInterval(start: Date(velaTime: from), end: Date(velaTime: to)))
        case .crosshair:
            let message = try decode(CrosshairMessage.self)
            guard let time = message.time, let price = message.price else { return .crosshair(nil) }
            let bar = message.ohlc.map {
                Bar(
                    time: Date(velaTime: $0.time), open: $0.open, high: $0.high, low: $0.low, close: $0.close,
                    volume: $0.volume)
            }
            return .crosshair(
                Crosshair(
                    time: Date(velaTime: time), price: price, pane: message.paneId.map(Pane.ID.init(rawValue:)), bar: bar,
                    values: (message.values ?? [:]).compactMapValues { $0 }))
        case .tap:
            let message = try decode(TapMessage.self)
            return .tap(
                ChartTap(
                    time: message.time.map(Date.init(velaTime:)), price: message.price,
                    pane: message.paneId.map(Pane.ID.init(rawValue:))))
        case .indicators:
            return .indicatorsChanged(try decode(IndicatorsMessage.self).indicators.map(\.indicator))
        case .drawings:
            return .drawingsChanged(try decode(DrawingsMessage.self).drawings.map(\.drawing))
        case .panes:
            return .panesChanged(try decode(PanesMessage.self).panes.map(\.pane))
        case .drawingTool:
            return .drawingToolChanged(try decode(DrawingToolMessage.self).tool.map(DrawingTool.init(rawValue:)))
        case .jsError:
            return .scriptError(try decode(ScriptErrorMessage.self).message)
        case .stateChanged:
            return .stateChanged(ChartSnapshot(velaDocument: try decode(StateMessage.self).document))
        case .share:
            let message = try decode(ShareMessage.self)
            return .share(
                png: message.png, symbol: Symbol(parsing: message.symbol), timeframe: try parse(message.timeframe))
        case .clipboard:
            let message = try decode(ClipboardMessage.self)
            switch message.action {
            case .read: return .readClipboard
            case .write:
                guard let text = message.text else { throw corrupted("A clipboard write carries no text.") }
                return .writeClipboard(text)
            }
        }
    }

    // MARK: - To the page

    /// The options `chartkit.start` builds the workspace from. The page stamps `session` on every message it posts.
    static func startJSON(_ setup: EngineSetup, session: Int, debug: Bool) -> String {
        let configuration = setup.configuration
        let layoutMode =
            switch configuration.layoutMode.name {
            case .automatic: "auto"
            case .compact: "mobile"
            case .regular: "desktop"
            }
        let style = VelaSeriesStyle(setup.seriesStyle)
        return encode(
            StartPayload(
                symbol: setup.symbol.description, timeframe: setup.timeframe.velaValue, priceStyle: style.priceStyle,
                candles: style.candles, theme: VelaTheme(setup.theme), layoutMode: layoutMode,
                timeframes: configuration.timeframes.map(\.velaValue), timezone: configuration.timeZone.identifier,
                locale: configuration.locale.identifier(.bcp47),
                sources: setup.sources.map { StartPayload.Source(name: $0.name, displayName: $0.displayName) },
                snapshot: setup.snapshot?.document, session: session, debug: debug))
    }

    /// Whether the start restored the snapshot it was given, read from what `chartkit.start` returned.
    ///
    /// Throws `DecodingError` when the reply is missing or malformed.
    static func decodeStartReply(_ json: String?) throws -> Bool {
        guard let json else { throw corrupted("The chart sent no reply to its start.") }
        return try JSONDecoder().decode(StartReply.self, from: Data(json.utf8)).restored
    }

    /// The `chartkit.perform` payload that runs `command`.
    ///
    /// Throws `ChartError.Code.unsupported` for a command holding a number that is not finite.
    static func performJSON(_ command: EngineCommand) throws(ChartError) -> String {
        do {
            return try checkedEncode(Operation(command))
        } catch {
            throw ChartError(code: .unsupported, message: "\(command) holds a number that is not finite.")
        }
    }

    /// The engine's reply to `command`, read from what `chartkit.perform` returned.
    ///
    /// Throws `DecodingError` when an add has no id or the catalog or snapshot is malformed.
    static func decodeReply(_ json: String?, to command: EngineCommand) throws -> EngineReply {
        func decode<Reply: Decodable>(_: Reply.Type) throws -> Reply {
            guard let json else { throw corrupted("The chart sent no reply to \(command).") }
            return try JSONDecoder().decode(Reply.self, from: Data(json.utf8))
        }
        switch Operation(command).op.reply {
        case .none: return .none
        case .id: return .id(try decode(AddReply.self).id)
        case .catalog: return .catalog(try decode(CatalogReply.self).indicators.map(\.descriptor))
        case .snapshot: return .snapshot(ChartSnapshot(velaDocument: try decode(SnapshotReply.self).document))
        case .image:
            guard let png = try decode(ScreenshotReply.self).png else { throw corrupted("The chart has nothing to show.") }
            guard let image = image(png: png) else { throw corrupted("The chart's screenshot is not a PNG.") }
            return .image(image)
        #if DEBUG
        case .bar, .count: preconditionFailure("No command runs a debug operation.")
        #endif
        }
    }

    /// The reply to a bars request: `{"bars":[[time, open, high, low, close, volume?], …]}`, times in
    /// milliseconds.
    ///
    /// Bars come out sorted by time with the last bar kept for each open time. A bar with a non-finite field
    /// is dropped, and a missing volume leaves its row at five numbers.
    static func encodeBars(_ bars: [Bar]) -> String {
        #"{"bars":"# + rows(bars) + "}"
    }

    /// The payload of `chartkit.push`: `[{"id":n,"bars":[…]}, …]`, one entry per live subscription, with
    /// each entry's bars cleaned as `encodeBars` does.
    static func pushJSON(_ batches: [(id: Int, bars: [Bar])]) -> String {
        "[" + batches.map { #"{"id":\#($0.id),"bars":"# + rows($0.bars) + "}" }.joined(separator: ",") + "]"
    }

    /// The reply that tells Vela a timeframe is never served, with the source's finest and suggested ones.
    static func unavailableJSON(finest: Timeframe, suggested: Timeframe?) -> String {
        encode(UnavailableReply(unavailable: .init(finest: finest.velaValue, default: suggested?.velaValue)))
    }

    /// The reply for a request the source failed to answer.
    static func errorJSON(_ message: String) -> String {
        encode(ErrorReply(error: message))
    }

    /// The reply to a symbols request: each symbol as Vela's symbol descriptor, with the address `icons` gives
    /// its icon URL, if any.
    static func symbolsJSON(_ symbols: [SymbolInfo], icons: [URL: URL]) -> String {
        encode(
            SymbolsReply(
                symbols: symbols.map {
                    .init(
                        ticker: $0.symbol.ticker, description: $0.name, type: $0.kind?.name,
                        icon: $0.iconURL.flatMap { icons[$0]?.absoluteString })
                }))
    }

    /// The reply to a clipboard read: `{"text":…}`, or `{}` when the clipboard holds no text.
    static func clipboardJSON(_ text: String?) -> String {
        encode(ClipboardReply(text: text))
    }

    /// The image a PNG holds, or `nil` when `png` is not one.
    static func image(png: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// The reply to a symbol info request; `nil` leaves the facts to Vela.
    static func symbolInfoReplyJSON(_ info: SymbolInfo?) -> String {
        encode(SymbolInfoReply(info: info.map(VelaSymbolInfo.init)))
    }

    /// `info` as Vela's symbol info object.
    static func symbolInfoJSON(_ info: SymbolInfo) -> String {
        encode(VelaSymbolInfo(info))
    }

    #if DEBUG
    // MARK: - Debug

    /// The `debugLastBar` operation for `chartkit.perform`. The page runs it only after a debug start.
    static func debugLastBarJSON() -> String {
        encode(Operation(.debugLastBar))
    }

    /// The `debugClickScreenshot` operation for `chartkit.perform`, which clicks the topbar's screenshot button. The
    /// page runs it only after a debug start.
    static func debugClickScreenshotJSON() -> String {
        encode(Operation(.debugClickScreenshot))
    }

    /// The `debugBarCount` operation for `chartkit.perform`. The page runs it only after a debug start.
    static func debugBarCountJSON() -> String {
        encode(Operation(.debugBarCount))
    }

    /// The number of bars in a `debugBarCount` reply, `{"count":n}`.
    static func decodeDebugBarCount(_ json: String) throws -> Int {
        try JSONDecoder().decode(DebugBarCountReply.self, from: Data(json.utf8)).count
    }

    /// The bar in a `debugLastBar` reply, `{"bar":[time, open, high, low, close, volume?]}`, or `nil` when the
    /// chart holds none.
    static func decodeDebugLastBar(_ json: String) throws -> Bar? {
        guard let row = try JSONDecoder().decode(DebugLastBarReply.self, from: Data(json.utf8)).bar else { return nil }
        guard row.count == 5 || row.count == 6 else { throw corrupted("A bar row holds \(row.count) numbers.") }
        return Bar(
            time: Date(velaTime: row[0]), open: row[1], high: row[2], low: row[3], close: row[4],
            volume: row.count == 6 ? row[5] : nil)
    }
    #endif

    // MARK: - Timeframes

    /// The Vela value of `timeframe`, such as `"60"` for one hour.
    static func timeframe(_ timeframe: Timeframe) -> String { timeframe.velaValue }

    /// The timeframe a Vela value names, or `nil` for one ChartKit cannot express.
    static func timeframe(_ value: String) -> Timeframe? { Timeframe(velaValue: value) }

    // MARK: - Conversions

    /// `bars` as an array of rows, sorted, one per open time and without non-finite values.
    private static func rows(_ bars: [Bar]) -> String {
        var latest: [Date: Bar] = [:]
        for bar in bars where bar.isFinite { latest[bar.time] = bar }
        let rows = latest.values.sorted { $0.time < $1.time }.map { bar in
            let volume = bar.volume.map { ",\(number($0))" } ?? ""
            return "[\(number(bar.time.velaTime)),\(number(bar.open)),\(number(bar.high)),"
                + "\(number(bar.low)),\(number(bar.close))\(volume)]"
        }
        return "[" + rows.joined(separator: ",") + "]"
    }

    private static func encode(_ value: some Encodable) -> String {
        // The wire types hold only strings, finite numbers and booleans, which always encode.
        try! checkedEncode(value)
    }

    /// Throws `EncodingError` for a number that is not finite.
    private static func checkedEncode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// A JSON number: whole values without a fraction, the rest in Swift's shortest round-trip form.
    private static func number(_ value: Double) -> String {
        value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : "\(value)"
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

private extension Timeframe {
    /// Seconds end in `S`, minutes and hours are bare minutes, then `D`, `W` (a bare `W` for one week) and `M`.
    var velaValue: String {
        switch unit.kind {
        case .second: "\(value)S"
        case .minute: "\(value)"
        case .hour: "\(value * 60)"
        case .day: "\(value)D"
        case .week: value == 1 ? "W" : "\(value)W"
        case .month: "\(value)M"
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

/// Vela's price styles.
private enum VelaPriceStyle: String, Encodable {
    case candles, bars, heikinashi, line, linemarkers, stepline, area, baseline, columns

    /// The series style Vela's style draws; its candles read as filled candles.
    var seriesStyle: SeriesStyle {
        switch self {
        case .candles: .candles
        case .bars: .bars
        case .heikinashi: .heikinAshi
        case .line: .line
        case .linemarkers: .lineWithMarkers
        case .stepline: .stepLine
        case .area: .area
        case .baseline: .baseline
        case .columns: .columns
        }
    }
}

/// A series style as Vela draws it: a price style, plus the candle look of hollow candles.
private struct VelaSeriesStyle {
    /// Vela's candle body settings, applied with `renderer.applyConfig({candles})`.
    struct Candles: Codable {
        let bodyVisible: Bool
        let borderVisible: Bool
    }

    let priceStyle: VelaPriceStyle
    /// Set only for hollow candles. The page puts back the look they replaced when the style changes.
    let candles: Candles?

    init(priceStyle: VelaPriceStyle, candles: Candles?) {
        self.priceStyle = priceStyle
        self.candles = candles
    }

    /// The series style this draws: candles that carry a candle look are hollow candles.
    var seriesStyle: SeriesStyle {
        switch (priceStyle, candles) {
        case (.candles, .some): .hollowCandles
        default: priceStyle.seriesStyle
        }
    }

    init(_ style: SeriesStyle) {
        let (priceStyle, candles): (VelaPriceStyle, Candles?) =
            switch style.name {
            case .candles: (.candles, nil)
            case .hollowCandles: (.candles, Candles(bodyVisible: false, borderVisible: true))
            case .bars: (.bars, nil)
            case .heikinAshi: (.heikinashi, nil)
            case .line: (.line, nil)
            case .lineWithMarkers: (.linemarkers, nil)
            case .stepLine: (.stepline, nil)
            case .area: (.area, nil)
            case .baseline: (.baseline, nil)
            case .columns: (.columns, nil)
            }
        self.init(priceStyle: priceStyle, candles: candles)
    }
}

private extension ChartSnapshot {
    /// A snapshot of the document the page saves its state in.
    init(velaDocument document: JSONValue) {
        self.init(engine: VelaEngine.name, engineVersion: VelaEngine.version, document: document)
    }
}

private extension Date {
    /// A time in Vela's epoch milliseconds.
    init(velaTime: Double) {
        self.init(timeIntervalSince1970: velaTime / 1000)
    }

    var velaTime: Double { timeIntervalSince1970 * 1000 }
}

private extension ChartColor {
    /// Reads CSS `#rrggbb` or `#rrggbbaa`, the form Vela stores colors in.
    init?(velaValue: String) {
        let digits = velaValue.dropFirst()
        guard velaValue.first == "#", digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16)
        else { return nil }
        self = digits.count == 6 ? ChartColor(hex: value) : ChartColor(hex: value >> 8, opacity: Double(value & 0xFF) / 255)
    }
}

/// The input types Vela's indicators declare.
private enum VelaInputType: String {
    case int, float, bool, string, source, color, price, time, session, timeframe, symbol
    case textArea = "text_area"

    /// How ChartKit edits an input of this type; text with `options` is a choice among them.
    func kind(options: [String]?) -> IndicatorInput.Kind {
        switch self {
        case .int, .time: .int
        case .float, .price: .double
        case .bool: .bool
        case .color: .color
        case .string, .source, .session, .timeframe, .symbol, .textArea: options.map(IndicatorInput.Kind.choice) ?? .string
        }
    }
}

/// An indicator input value as Vela holds it: a number, text or a switch. Colors are CSS text.
private enum VelaInputValue: Codable {
    case number(Double)
    case text(String)
    case flag(Bool)

    init(_ value: IndicatorValue) {
        switch value {
        case .int(let whole): self = .number(Double(whole))
        case .double(let number): self = .number(number)
        case .string(let text): self = .text(text)
        case .bool(let flag): self = .flag(flag)
        case .color(let color): self = .text(color.cssValue)
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .flag(flag)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else {
            self = .text(try container.decode(String.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .number(let number): try container.encode(number)
        case .text(let text): try container.encode(text)
        case .flag(let flag): try container.encode(flag)
        }
    }

    /// The value as ChartKit holds it for an input of `type`: whole numbers of a whole-number input become
    /// `.int` and color text becomes `.color`. Without a type a number is a `.double`.
    func indicatorValue(for type: VelaInputType?) -> IndicatorValue {
        switch self {
        case .flag(let flag):
            return .bool(flag)
        case .number(let number):
            guard type?.kind(options: nil) == .int, let whole = Int(exactly: number) else { return .double(number) }
            return .int(whole)
        case .text(let text):
            guard type == .color, let color = ChartColor(velaValue: text) else { return .string(text) }
            return .color(color)
        }
    }
}

private extension Bar {
    var isFinite: Bool {
        [time.timeIntervalSince1970, open, high, low, close, volume ?? 0].allSatisfy(\.isFinite)
    }
}

// MARK: - Wire

private struct Envelope: Decodable {
    /// The kinds of message the page posts. An unknown kind fails to decode.
    enum Kind: String, Decodable {
        case bars, symbols, symbolInfo, subscribe, unsubscribe
        case loadStart = "load:start"
        case loadEnd = "load:end"
        case ready
        case marketChanged = "market:changed"
        case priceStyleChange = "priceStyle:change"
        case viewportChanged = "viewport:changed"
        case crosshair, tap, indicators, drawings, panes, drawingTool, jsError
        case stateChanged = "state:changed"
        case share, clipboard
    }

    let kind: Kind
    /// The id of the start whose page posted the message.
    let session: Int?
}

private struct BarsMessage: Decodable {
    let source: String
    let ticker: String
    let timeframe: String
    let from: Double?
    let to: Double?
    let limit: Int?
}

private struct SymbolsMessage: Decodable {
    let source: String
}

private struct SymbolInfoMessage: Decodable {
    let source: String
    let ticker: String
}

private struct SubscribeMessage: Decodable {
    let id: Int
    let source: String
    let ticker: String
    let timeframe: String
}

private struct UnsubscribeMessage: Decodable {
    let id: Int
}

private struct LoadEndMessage: Decodable {
    let symbol: String
    let timeframe: String
    let bars: Int
}

private struct MarketChangedMessage: Decodable {
    let symbol: String
    let timeframe: String
}

private struct PriceStyleMessage: Decodable {
    let to: String
    /// Present when the style is hollow candles, as in the payload that sets them.
    let candles: VelaSeriesStyle.Candles?
}

private struct ViewportMessage: Decodable {
    let from: Double?
    let to: Double?
}

private struct CrosshairMessage: Decodable {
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
    /// A value the page could not read arrives as `null` and is left out.
    let values: [String: Double?]?
    let ohlc: OHLC?
}

private struct TapMessage: Decodable {
    let time: Double?
    let price: Double?
    let paneId: String?
}

private struct IndicatorsMessage: Decodable {
    let indicators: [VelaIndicator]
}

private struct VelaIndicator: Decodable {
    let id: String
    let type: String
    let title: String
    let visible: Bool
    let paneId: String
    let inputs: [String: VelaInputValue]
    let schema: [VelaInputSchema]

    var indicator: Indicator {
        var types: [String: VelaInputType] = [:]
        for input in schema { types[input.key] = VelaInputType(rawValue: input.type) }
        return Indicator(
            id: Indicator.ID(rawValue: id), kind: IndicatorKind(rawValue: type), title: title,
            inputs: Dictionary(uniqueKeysWithValues: inputs.map { ($0.key, $0.value.indicatorValue(for: types[$0.key])) }),
            schema: schema.map(\.input), isVisible: visible, pane: Pane.ID(rawValue: paneId))
    }
}

/// One input as Vela's input schema describes it.
private struct VelaInputSchema: Decodable {
    let key: String
    let title: String
    let type: String
    let defval: VelaInputValue
    let min: Double?
    let max: Double?
    let options: [String]?

    /// An unknown type reads as text; a bound left out is unbounded.
    var input: IndicatorInput {
        let type = VelaInputType(rawValue: self.type)
        let lower = min ?? -.infinity, upper = max ?? .infinity
        return IndicatorInput(
            key: key, title: title, kind: type?.kind(options: options) ?? .string,
            defaultValue: defval.indicatorValue(for: type),
            range: (min == nil && max == nil) || lower > upper ? nil : lower...upper)
    }
}

private struct DrawingsMessage: Decodable {
    let drawings: [VelaDrawing]
}

private struct VelaDrawing: Decodable {
    let id: String
    let type: String
    let paneId: String
    let anchors: [VelaPoint]
    let locked: Bool
    let visible: Bool

    var drawing: Drawing {
        Drawing(
            id: Drawing.ID(rawValue: id), tool: DrawingTool(rawValue: type), pane: Pane.ID(rawValue: paneId),
            anchors: anchors.map(\.point), isLocked: locked, isVisible: visible)
    }
}

private struct VelaPoint: Codable {
    let time: Double
    let price: Double

    init(_ point: ChartPoint) {
        time = point.time.velaTime
        price = point.price
    }

    var point: ChartPoint { ChartPoint(time: Date(velaTime: time), price: price) }
}

private struct PanesMessage: Decodable {
    let panes: [VelaPane]
}

private struct VelaPane: Decodable {
    enum Kind: String, Decodable {
        case price, study

        var kind: Pane.Kind {
            switch self {
            case .price: .price
            case .study: .study
            }
        }
    }

    let id: String
    let kind: Kind
    let collapsed: Bool
    /// Left out by a renderer that does not size panes; every pane then weighs 1.
    let heightWeight: Double?
    let indicators: [String]

    var pane: Pane {
        Pane(
            id: Pane.ID(rawValue: id), kind: kind.kind, isCollapsed: collapsed,
            heightWeight: heightWeight ?? 1, indicators: indicators.map(Indicator.ID.init(rawValue:)))
    }
}

private struct DrawingToolMessage: Decodable {
    let tool: String?
}

private struct ScriptErrorMessage: Decodable {
    let message: String
}

private struct StateMessage: Decodable {
    let document: JSONValue
}

private struct ShareMessage: Decodable {
    /// The PNG, in base64.
    let png: Data
    let symbol: String
    let timeframe: String
}

private struct ClipboardMessage: Decodable {
    enum Action: String, Decodable {
        case read, write
    }

    let action: Action
    /// The text to copy; only a write carries it.
    let text: String?
}

private struct StartPayload: Encodable {
    struct Source: Encodable {
        let name: String
        let displayName: String
    }

    let symbol: String
    let timeframe: String
    let priceStyle: VelaPriceStyle
    let candles: VelaSeriesStyle.Candles?
    let theme: VelaTheme
    let layoutMode: String
    let timeframes: [String]
    let timezone: String
    let locale: String
    let sources: [Source]
    /// The document of the snapshot to restore before the first load.
    let snapshot: JSONValue?
    /// The id of the start, which the page stamps on every message it posts.
    let session: Int
    let debug: Bool
}

/// The reply of `chartkit.start`: whether the snapshot it was given was restored, `false` without one.
private struct StartReply: Decodable {
    let restored: Bool
}

/// A built-in theme by name, or Vela's object of seven colors and a font.
private enum VelaTheme: Encodable {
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
        case .dark:
            self = .named("dark")
        case .light:
            self = .named("light")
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

/// One `chartkit.perform` operation: the op that runs a command, and its fields in Vela's values.
private struct Operation: Encodable {
    enum Field: String, CodingKey {
        case op, symbol, timeframe, force, priceStyle, candles, theme, from, to, preset, bars, type, inputs, id
        case visible, target, tool, paneId, anchors, locked, direction, collapsed, weight, document
    }

    /// The page operations, by the name `chartkit.perform` runs them under.
    enum Op: String, Encodable {
        case setMarket, setPriceStyle, setTheme, indicatorCatalog, addIndicator, updateIndicator, setIndicatorVisible
        case moveIndicator, removeIndicator, beginDrawing, cancelDrawing, addDrawing, moveDrawing, setDrawingLocked
        case setDrawingVisible, removeDrawing, removeAllDrawings, undo, redo, movePane, removePane, setPaneCollapsed
        case setPaneHeightWeight, showRange, showPreset, scroll, scrollToLatest, snapshot, restore, screenshot
        #if DEBUG
        case debugLastBar, debugBarCount, debugClickScreenshot
        #endif

        /// What the page answers with.
        enum ReplyKind {
            case none, id, catalog, snapshot, image
            #if DEBUG
            case bar, count
            #endif
        }

        var reply: ReplyKind {
            switch self {
            case .addIndicator, .addDrawing: .id
            case .indicatorCatalog: .catalog
            case .snapshot: .snapshot
            case .screenshot: .image
            case .setMarket, .setPriceStyle, .setTheme, .updateIndicator, .setIndicatorVisible, .moveIndicator,
                .removeIndicator, .beginDrawing, .cancelDrawing, .moveDrawing, .setDrawingLocked, .setDrawingVisible,
                .removeDrawing, .removeAllDrawings, .undo, .redo, .movePane, .removePane, .setPaneCollapsed,
                .setPaneHeightWeight, .showRange, .showPreset, .scroll, .scrollToLatest, .restore:
                .none
            #if DEBUG
            case .debugLastBar: .bar
            case .debugBarCount: .count
            case .debugClickScreenshot: .none
            #endif
            }
        }
    }

    let op: Op
    /// A `nil` value leaves its field out.
    private let fields: KeyValuePairs<Field, (any Encodable)?>

    init(_ op: Op, _ fields: KeyValuePairs<Field, (any Encodable)?> = [:]) {
        self.op = op
        self.fields = fields
    }

    /// The op that runs `command`, with its fields.
    ///
    /// An op without fields is written `Op.name`: a bare `.name` would pick the `EngineCommand` case of the same
    /// name and call this initializer again.
    init(_ command: EngineCommand) {
        switch command {
        case .setMarket(let symbol, let timeframe, let force):
            self.init(.setMarket, [.symbol: symbol.description, .timeframe: timeframe.velaValue, .force: force])
        case .setSeriesStyle(let style):
            let style = VelaSeriesStyle(style)
            self.init(.setPriceStyle, [.priceStyle: style.priceStyle, .candles: style.candles])
        case .setTheme(let theme):
            self.init(.setTheme, [.theme: VelaTheme(theme)])
        case .indicatorCatalog:
            self.init(Op.indicatorCatalog)
        case .addIndicator(let spec):
            self.init(.addIndicator, [.type: spec.kind.rawValue, .inputs: spec.inputs.mapValues(VelaInputValue.init)])
        case .updateIndicator(let id, let inputs):
            self.init(.updateIndicator, [.id: id.rawValue, .inputs: inputs.mapValues(VelaInputValue.init)])
        case .setIndicatorVisible(let id, let isVisible):
            self.init(.setIndicatorVisible, [.id: id.rawValue, .visible: isVisible])
        case .moveIndicator(let id, let placement):
            self.init(.moveIndicator, [.id: id.rawValue, .target: MoveTarget(placement)])
        case .removeIndicator(let id):
            self.init(.removeIndicator, [.id: id.rawValue])
        case .beginDrawing(let tool):
            self.init(.beginDrawing, [.tool: tool.rawValue])
        case .cancelDrawing:
            self.init(Op.cancelDrawing)
        case .addDrawing(let tool, let anchors, let pane):
            self.init(.addDrawing, [.tool: tool.rawValue, .paneId: pane.rawValue, .anchors: anchors.map(VelaPoint.init)])
        case .moveDrawing(let id, let anchors):
            self.init(.moveDrawing, [.id: id.rawValue, .anchors: anchors.map(VelaPoint.init)])
        case .setDrawingLocked(let id, let isLocked):
            self.init(.setDrawingLocked, [.id: id.rawValue, .locked: isLocked])
        case .setDrawingVisible(let id, let isVisible):
            self.init(.setDrawingVisible, [.id: id.rawValue, .visible: isVisible])
        case .removeDrawing(let id):
            self.init(.removeDrawing, [.id: id.rawValue])
        case .removeAllDrawings:
            self.init(Op.removeAllDrawings)
        case .undoDrawing:
            self.init(.undo)
        case .redoDrawing:
            self.init(.redo)
        case .movePane(let id, let direction):
            let direction =
                switch direction {
                case .up: "up"
                case .down: "down"
                }
            self.init(.movePane, [.id: id.rawValue, .direction: direction])
        case .removePane(let id):
            self.init(.removePane, [.id: id.rawValue])
        case .setPaneCollapsed(let id, let isCollapsed):
            self.init(.setPaneCollapsed, [.id: id.rawValue, .collapsed: isCollapsed])
        case .setPaneHeightWeight(let id, let weight):
            self.init(.setPaneHeightWeight, [.id: id.rawValue, .weight: weight])
        case .showRange(let range):
            self.init(.showRange, [.from: range.start.velaTime, .to: range.end.velaTime])
        case .showPreset(let preset):
            self.init(.showPreset, [.preset: preset.rawValue])
        case .scroll(let bars):
            self.init(.scroll, [.bars: bars])
        case .scrollToLatest:
            self.init(Op.scrollToLatest)
        case .snapshot:
            self.init(Op.snapshot)
        case .restore(let snapshot):
            self.init(.restore, [.document: snapshot.document])
        case .screenshot:
            self.init(Op.screenshot)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Field.self)
        try container.encode(op, forKey: .op)
        for case (let field, let value?) in fields {
            try container.encode(value, forKey: field)
        }
    }

    /// Vela's indicator move target: an existing pane by id, or a new pane below the others.
    private struct MoveTarget: Encodable {
        let pane: String?
        let newPane: Bool?

        init(_ placement: IndicatorPlacement) {
            switch placement {
            case .pane(let id): (pane, newPane) = (id.rawValue, nil)
            case .newPane: (pane, newPane) = (nil, true)
            }
        }
    }
}

#if DEBUG
private struct DebugLastBarReply: Decodable {
    let bar: [Double]?
}

private struct DebugBarCountReply: Decodable {
    let count: Int
}
#endif

private struct UnavailableReply: Encodable {
    struct Hints: Encodable {
        let finest: String
        let `default`: String?
    }

    let unavailable: Hints
}

private struct ErrorReply: Encodable {
    let error: String
}

private struct AddReply: Decodable {
    let id: String
}

/// A snapshot op's reply: the document the page saves its state in.
private struct SnapshotReply: Decodable {
    let document: JSONValue
}

/// A screenshot op's reply: the chart as a PNG, in base64, or `null` when the chart shows nothing.
private struct ScreenshotReply: Decodable {
    let png: Data?
}

private struct ClipboardReply: Encodable {
    let text: String?
}

private struct CatalogReply: Decodable {
    struct Entry: Decodable {
        let type: String
        let title: String
        let multiInstance: Bool
        let beta: Bool
        let inputs: [VelaInputSchema]

        var descriptor: IndicatorDescriptor {
            IndicatorDescriptor(
                kind: IndicatorKind(rawValue: type), title: title, allowsMultiple: multiInstance, isBeta: beta,
                inputs: inputs.map(\.input))
        }
    }

    let indicators: [Entry]
}

private struct SymbolsReply: Encodable {
    struct Descriptor: Encodable {
        let ticker: String
        let description: String?
        let type: String?
        /// The `chartkit://icons/<hash>` address of the symbol's icon.
        let icon: String?
    }

    let symbols: [Descriptor]
}

private struct SymbolInfoReply: Encodable {
    let info: VelaSymbolInfo?
}

private struct VelaSymbolInfo: Encodable {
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
