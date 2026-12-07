import Foundation
import InlineSnapshotTesting
import Testing
@testable import ChartKit

@Suite("Vela bridge")
struct VelaBridgeTests {
    @Test func `messy bars are sorted, de-duplicated and cleaned`() {
        let t0 = Date(timeIntervalSince1970: 0), t1 = Date(timeIntervalSince1970: 3_600)
        let json = VelaBridge.encodeBars([
            Bar(time: t1, open: 2, high: 2, low: 2, close: 2, volume: nil),
            Bar(time: t0, open: 1, high: 1, low: 1, close: 1, volume: 5),
            Bar(time: t1, open: 3, high: 3, low: 3, close: 3, volume: 1),
            Bar(time: t0.addingTimeInterval(7_200), open: .nan, high: 1, low: 1, close: 1, volume: nil),
        ])
        #expect(json == #"{"bars":[[0,1,1,1,1,5],[3600000,3,3,3,3,1]]}"#)
    }

    @Test func `bar values keep their precision and a missing volume is left out`() {
        let json = VelaBridge.encodeBars([
            Bar(time: Date(timeIntervalSince1970: 1_733_443_200.5), open: 0.1, high: 2.5, low: 1e-7, close: 1),
            Bar(time: Date(timeIntervalSince1970: 1_733_446_800), open: 1, high: 1, low: 1, close: 1, volume: .infinity),
        ])
        #expect(json == #"{"bars":[[1733443200500,0.1,2.5,1e-07,1]]}"#)
    }

    @Test func `live bars are pushed as one batch per subscription`() {
        let t0 = Date(timeIntervalSince1970: 0), t1 = Date(timeIntervalSince1970: 60)
        let json = VelaBridge.pushJSON([
            (id: 1, bars: [Bar(time: t1, open: 2, high: 2, low: 2, close: 2), Bar(time: t1, open: 3, high: 3, low: 3, close: 3, volume: 4)]),
            (id: 7, bars: [Bar(time: t0, open: 1, high: 1, low: 1, close: 1, volume: 1)]),
        ])
        #expect(json == #"[{"id":1,"bars":[[60000,3,3,3,3,4]]},{"id":7,"bars":[[0,1,1,1,1,1]]}]"#)
        #expect(VelaBridge.pushJSON([]) == "[]")
    }

    @Test func `a bars request decodes`() throws {
        let inbound = try VelaBridge.decodeInbound(
            #"{"kind":"bars","source":"BINANCE","ticker":"BTCUSDT","timeframe":"60","limit":500}"#).inbound
        #expect(inbound == .bars(BarRequest(symbol: "BINANCE:BTCUSDT", timeframe: .oneHour, range: .init(limit: 500))))
    }

    @Test(arguments: [
        (
            #"{"kind":"bars","source":"mem","ticker":"DEMO","timeframe":"1D","from":0,"to":3600000}"#,
            VelaBridge.Inbound.bars(
                BarRequest(
                    symbol: "MEM:DEMO", timeframe: .oneDay,
                    range: .init(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3_600))))
        ),
        (#"{"kind":"symbols","source":"mem"}"#, .symbols(source: "mem")),
        (#"{"kind":"symbolInfo","source":"mem","ticker":"DEMO"}"#, .symbolInfo("MEM:DEMO")),
        (
            #"{"kind":"subscribe","id":3,"source":"mem","ticker":"DEMO","timeframe":"5"}"#,
            .subscribe(id: 3, symbol: "MEM:DEMO", timeframe: .fiveMinutes)
        ),
        (#"{"kind":"unsubscribe","id":3}"#, .unsubscribe(id: 3)),
        (#"{"kind":"load:start"}"#, .loadStarted),
        (
            #"{"kind":"load:end","symbol":"mem:DEMO","timeframe":"60","bars":42}"#,
            .loadEnded("MEM:DEMO", .oneHour, barCount: 42)
        ),
        (#"{"kind":"ready"}"#, .ready),
        (#"{"kind":"market:changed","symbol":"mem:DEMO","timeframe":"240"}"#, .marketChanged("MEM:DEMO", .fourHours)),
        (#"{"kind":"priceStyle:change","from":"candles","to":"heikinashi"}"#, .seriesStyleChanged(.heikinAshi)),
        (
            #"{"kind":"priceStyle:change","from":"area","to":"candles","candles":{"bodyVisible":false,"borderVisible":true}}"#,
            .seriesStyleChanged(.hollowCandles)
        ),
        (
            #"{"kind":"state:changed","document":{"workspace":{"version":1},"drawingsBySymbol":{}}}"#,
            .stateChanged(
                ChartSnapshot(
                    engine: "vela", engineVersion: VelaEngine.version,
                    document: .object(["workspace": .object(["version": .number(1)]), "drawingsBySymbol": .object([:])])))
        ),
        (#"{"kind":"jsError","message":"boom"}"#, .scriptError("boom")),
        (
            #"{"kind":"viewport:changed","from":0,"to":7200000}"#,
            .visibleRangeChanged(DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 7_200)))
        ),
        (#"{"kind":"viewport:changed"}"#, .visibleRangeChanged(nil)),
        (
            #"{"kind":"share","png":"AAE=","symbol":"BINANCE:BTCUSDT","timeframe":"60"}"#,
            .share(png: Data([0, 1]), symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
        ),
        (#"{"kind":"clipboard","action":"read"}"#, .readClipboard),
        (#"{"kind":"clipboard","action":"write","text":"copied"}"#, .writeClipboard("copied")),
    ])
    func `each page message decodes`(json: String, expected: VelaBridge.Inbound) throws {
        #expect(try VelaBridge.decodeInbound(json).inbound == expected)
    }

    @Test func `pointer events decode`() throws {
        let crosshair = try VelaBridge.decodeInbound(
            #"{"kind":"crosshair","time":3600000,"price":101.5,"paneId":"main","values":{"close":101},"ohlc":{"time":3600000,"open":1,"high":2,"low":0.5,"close":1.5,"volume":7}}"#).inbound
        let hour = Date(timeIntervalSince1970: 3_600)
        #expect(
            crosshair
                == .crosshair(
                    Crosshair(
                        time: hour, price: 101.5, pane: "main",
                        bar: Bar(time: hour, open: 1, high: 2, low: 0.5, close: 1.5, volume: 7), values: ["close": 101])))
        #expect(try VelaBridge.decodeInbound(#"{"kind":"crosshair","time":null,"price":null,"values":{}}"#).inbound == .crosshair(nil))
        #expect(
            try VelaBridge.decodeInbound(#"{"kind":"tap","time":0,"price":99,"paneId":"main"}"#).inbound
                == .tap(ChartTap(time: Date(timeIntervalSince1970: 0), price: 99, pane: "main")))
        #expect(try VelaBridge.decodeInbound(#"{"kind":"tap","time":null,"price":null,"paneId":null}"#).inbound == .tap(ChartTap()))
    }

    @Test func `a page message carries the session of the start that loaded its page`() throws {
        #expect(try VelaBridge.decodeInbound(#"{"kind":"ready","session":3}"#).session == 3)
        #expect(try VelaBridge.decodeInbound(#"{"kind":"ready","session":null}"#).session == nil)
    }

    @Test func `an unknown message is rejected`() {
        #expect(throws: (any Error).self) { try VelaBridge.decodeInbound(#"{"kind":"nope"}"#).inbound }
    }

    @Test(arguments: [
        "not json", "[]", #"{"bars":1}"#, #"{"kind":"load:end"}"#,
        #"{"kind":"bars","source":"X","ticker":"Y","timeframe":"7Q"}"#,
        #"{"kind":"market:changed","symbol":"X","timeframe":"0"}"#,
        #"{"kind":"priceStyle:change","from":"candles","to":"renko"}"#,
        #"{"kind":"viewport:changed","from":7200000,"to":0}"#,
        #"{"kind":"state:changed"}"#,
        #"{"kind":"clipboard","action":"write"}"#,
        #"{"kind":"clipboard","action":"cut","text":"copied"}"#,
        #"{"kind":"share","png":"not base64","symbol":"X:Y","timeframe":"60"}"#,
    ])
    func `a malformed message is rejected`(json: String) {
        #expect(throws: (any Error).self) { try VelaBridge.decodeInbound(json).inbound }
    }

    @Test func `symbol info uses Vela's keys`() throws {
        let sample = SymbolInfo(
            symbol: "BINANCE:BTCUSDT", name: "Bitcoin / TetherUS", kind: .crypto,
            timeZone: TimeZone(identifier: "America/New_York")!,
            session: .regular(
                opens: TimeOfDay(hour: 9, minute: 30), closes: TimeOfDay(hour: 16, minute: 0),
                extended: TimeOfDay(hour: 4, minute: 0)...TimeOfDay(hour: 20, minute: 0)),
            priceIncrement: 0.01,
            timeframes: SupportedTimeframes(finest: .oneMinute, preferred: .oneHour, only: [.oneMinute, .oneHour, .oneDay]),
            hasVolume: false)
        assertInlineSnapshot(of: try pretty(VelaBridge.symbolInfoJSON(sample)), as: .lines) {
            """
            {
              "description" : "Bitcoin \\/ TetherUS",
              "mintick" : 0.01,
              "session" : "0930-1600",
              "session_extended" : "0400-2000",
              "ticker" : "BTCUSDT",
              "timeframes" : {
                "default" : "60",
                "finest" : "1",
                "list" : [
                  "1",
                  "60",
                  "1D"
                ]
              },
              "timezone" : "America\\/New_York",
              "type" : "crypto",
              "volume" : false
            }
            """
        }
    }

    @Test func `a continuous market trades around the clock`() throws {
        let json = VelaBridge.symbolInfoJSON(SymbolInfo(symbol: "MEM:DEMO"))
        #expect(json == #"{"session":"24x7","ticker":"DEMO","timezone":"GMT","volume":true}"#)
    }

    @Test func `the replies Vela understands`() {
        #expect(VelaBridge.unavailableJSON(finest: .oneDay, suggested: .oneWeek) == #"{"unavailable":{"default":"W","finest":"1D"}}"#)
        #expect(VelaBridge.unavailableJSON(finest: .oneDay, suggested: nil) == #"{"unavailable":{"finest":"1D"}}"#)
        #expect(VelaBridge.errorJSON("It broke") == #"{"error":"It broke"}"#)
        #expect(VelaBridge.encodeBars([]) == #"{"bars":[]}"#)
        #expect(VelaBridge.clipboardJSON("copied") == #"{"text":"copied"}"#)
        #expect(VelaBridge.clipboardJSON(nil) == "{}")
    }

    @Test func `a listed symbol carries the address of its icon`() throws {
        let icon = try #require(URL(string: "https://example.com/btc.png"))
        let symbols = [SymbolInfo(symbol: "X:BTC", name: "Bitcoin", iconURL: icon), SymbolInfo(symbol: "X:ETH")]
        let json = VelaBridge.symbolsJSON(symbols, icons: [icon: try #require(URL(string: "chartkit://icons/abc"))])
        #expect(json == #"{"symbols":[{"description":"Bitcoin","icon":"chartkit://icons/abc","ticker":"BTC"},{"ticker":"ETH"}]}"#)
    }

    @Test func `the start payload carries the workspace options`() throws {
        let setup = EngineSetup(
            sources: [MemorySource(name: "mem")], symbol: "MEM:DEMO", timeframe: .oneHour, seriesStyle: .heikinAshi,
            theme: .dark,
            configuration: ChartConfiguration(
                layoutMode: .compact, timeframes: [.oneMinute, .oneHour, .oneDay], locale: Locale(identifier: "el_GR"),
                timeZone: TimeZone(identifier: "Europe/Athens")!),
            snapshot: nil)
        assertInlineSnapshot(of: try pretty(VelaBridge.startJSON(setup, session: 7, debug: true)), as: .lines) {
            """
            {
              "debug" : true,
              "layoutMode" : "mobile",
              "locale" : "el-GR",
              "priceStyle" : "heikinashi",
              "session" : 7,
              "sources" : [
                {
                  "displayName" : "mem",
                  "name" : "mem"
                }
              ],
              "symbol" : "MEM:DEMO",
              "theme" : "dark",
              "timeframe" : "60",
              "timeframes" : [
                "1",
                "60",
                "1D"
              ],
              "timezone" : "Europe\\/Athens"
            }
            """
        }
    }

    @Test(arguments: [(#"{"restored":true}"#, true), (#"{"restored":false}"#, false)])
    func `the start reply says whether the snapshot was restored`(json: String, restored: Bool) throws {
        #expect(try VelaBridge.decodeStartReply(json) == restored)
    }

    @Test(arguments: [nil, "null", "{}", #"{"restored":"yes"}"#])
    func `a start reply without the restore result is rejected`(json: String?) {
        #expect(throws: DecodingError.self) { try VelaBridge.decodeStartReply(json) }
    }

    @Test func `a custom theme becomes Vela's theme object`() throws {
        let white = ChartColor(hex: 0xFFFFFF), black = ChartColor(hex: 0x000000)
        let colors = ChartTheme.Colors(
            background: white, text: black, grid: white, border: black, up: white, down: black, fontFamily: "Menlo")
        let setup = EngineSetup(
            sources: [], symbol: "X", timeframe: .oneHour, seriesStyle: .candles, theme: .custom(colors),
            configuration: ChartConfiguration(), snapshot: nil)
        let payload = try #require(
            JSONSerialization.jsonObject(with: Data(VelaBridge.startJSON(setup, session: 1, debug: false).utf8)) as? [String: Any])
        let theme = try #require(payload["theme"] as? [String: String])
        #expect(
            theme == [
                "background": "#ffffffff", "textColor": "#000000ff", "gridColor": "#ffffffff", "borderColor": "#000000ff",
                "upColor": "#ffffffff", "downColor": "#000000ff", "fontFamily": "Menlo",
            ])
    }

    private func pretty(_ json: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

private extension VelaBridge {
    /// `info` as Vela's symbol info object: the `info` of the reply to a symbol info request.
    static func symbolInfoJSON(_ info: SymbolInfo) -> String {
        let reply = symbolInfoReplyJSON(info), prefix = #"{"info":"#
        precondition(reply.hasPrefix(prefix) && reply.hasSuffix("}"), "Unexpected reply \(reply).")
        return String(reply.dropFirst(prefix.count).dropLast())
    }
}
