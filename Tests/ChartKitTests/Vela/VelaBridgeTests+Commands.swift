import CoreGraphics
import Foundation
import InlineSnapshotTesting
import Testing
@testable import ChartKit

extension VelaBridgeTests {
    @Test func `each command becomes its Vela operation`() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000), t1 = t0.addingTimeInterval(3_600)
        let anchors = [ChartPoint(time: t0, price: 100), ChartPoint(time: t1, price: 101.5)]
        let inputs: [String: IndicatorValue] = [
            "length": .int(14), "mult": .double(2.5), "source": .string("HL2"), "fill": .bool(false),
            "color": .color(ChartColor(hex: 0xFF8000, opacity: 0.5)),
        ]
        let snapshot = ChartSnapshot(
            engine: "vela", engineVersion: "0.11.1",
            document: .object(["workspace": .object(["version": .number(1)]), "drawingsBySymbol": .object([:])]))
        let commands: [String: EngineCommand] = [
            "setMarket": .setMarket("B:X", .fourHours, force: true),
            "setSeriesStyle(candles)": .setSeriesStyle(.candles),
            "setSeriesStyle(hollowCandles)": .setSeriesStyle(.hollowCandles),
            "setSeriesStyle(lineWithMarkers)": .setSeriesStyle(.lineWithMarkers),
            "setTheme": .setTheme(.builtIn("light")),
            "indicatorCatalog": .indicatorCatalog,
            "addIndicator": .addIndicator(.named(.bollingerBands, inputs: inputs)),
            "updateIndicator": .updateIndicator("native-2", ["length": .int(21)]),
            "setIndicatorVisible": .setIndicatorVisible("native-2", false),
            "moveIndicator(pane)": .moveIndicator("native-2", .pane(.price)),
            "moveIndicator(newPane)": .moveIndicator("native-2", .newPane),
            "removeIndicator": .removeIndicator("native-2"),
            "beginDrawing": .beginDrawing(.fibRetracement),
            "cancelDrawing": .cancelDrawing,
            "addDrawing": .addDrawing(.trendLine, anchors, "pane-native-2"),
            "moveDrawing": .moveDrawing("dw-1", anchors),
            "setDrawingLocked": .setDrawingLocked("dw-1", true),
            "setDrawingVisible": .setDrawingVisible("dw-1", false),
            "removeDrawing": .removeDrawing("dw-1"),
            "removeAllDrawings": .removeAllDrawings,
            "undoDrawing": .undoDrawing,
            "redoDrawing": .redoDrawing,
            "movePane": .movePane("pane-native-2", .up),
            "removePane": .removePane("pane-native-2"),
            "setPaneCollapsed": .setPaneCollapsed("pane-native-2", true),
            "setPaneHeightWeight": .setPaneHeightWeight("pane-native-2", 1.5),
            "showRange": .showRange(DateInterval(start: t0, end: t1)),
            "showPreset": .showPreset(.yearToDate),
            "scroll": .scroll(bars: -20),
            "scrollToLatest": .scrollToLatest,
            "snapshot": .snapshot,
            "restore": .restore(snapshot),
            "screenshot": .screenshot,
        ]
        let payloads = try commands.sorted { $0.key < $1.key }.map { "\($0.key): \(try VelaBridge.performJSON($0.value))" }
        assertInlineSnapshot(of: payloads.joined(separator: "\n"), as: .lines) {
            """
            addDrawing: {"anchors":[{"price":100,"time":1700000000000},{"price":101.5,"time":1700003600000}],"op":"addDrawing","paneId":"pane-native-2","tool":"trendline"}
            addIndicator: {"inputs":{"color":"#ff800080","fill":false,"length":14,"mult":2.5,"source":"HL2"},"op":"addIndicator","type":"bollinger-bands"}
            beginDrawing: {"op":"beginDrawing","tool":"fibretracement"}
            cancelDrawing: {"op":"cancelDrawing"}
            indicatorCatalog: {"op":"indicatorCatalog"}
            moveDrawing: {"anchors":[{"price":100,"time":1700000000000},{"price":101.5,"time":1700003600000}],"id":"dw-1","op":"moveDrawing"}
            moveIndicator(newPane): {"id":"native-2","op":"moveIndicator","target":{"newPane":true}}
            moveIndicator(pane): {"id":"native-2","op":"moveIndicator","target":{"pane":"price"}}
            movePane: {"direction":"up","id":"pane-native-2","op":"movePane"}
            redoDrawing: {"op":"redo"}
            removeAllDrawings: {"op":"removeAllDrawings"}
            removeDrawing: {"id":"dw-1","op":"removeDrawing"}
            removeIndicator: {"id":"native-2","op":"removeIndicator"}
            removePane: {"id":"pane-native-2","op":"removePane"}
            restore: {"document":{"drawingsBySymbol":{},"workspace":{"version":1}},"op":"restore"}
            screenshot: {"op":"screenshot"}
            scroll: {"bars":-20,"op":"scroll"}
            scrollToLatest: {"op":"scrollToLatest"}
            setDrawingLocked: {"id":"dw-1","locked":true,"op":"setDrawingLocked"}
            setDrawingVisible: {"id":"dw-1","op":"setDrawingVisible","visible":false}
            setIndicatorVisible: {"id":"native-2","op":"setIndicatorVisible","visible":false}
            setMarket: {"force":true,"op":"setMarket","symbol":"B:X","timeframe":"240"}
            setPaneCollapsed: {"collapsed":true,"id":"pane-native-2","op":"setPaneCollapsed"}
            setPaneHeightWeight: {"id":"pane-native-2","op":"setPaneHeightWeight","weight":1.5}
            setSeriesStyle(candles): {"op":"setPriceStyle","priceStyle":"candles"}
            setSeriesStyle(hollowCandles): {"candles":{"bodyVisible":false,"borderVisible":true},"op":"setPriceStyle","priceStyle":"candles"}
            setSeriesStyle(lineWithMarkers): {"op":"setPriceStyle","priceStyle":"linemarkers"}
            setTheme: {"op":"setTheme","theme":"light"}
            showPreset: {"op":"showPreset","preset":"YTD"}
            showRange: {"from":1700000000000,"op":"showRange","to":1700003600000}
            snapshot: {"op":"snapshot"}
            undoDrawing: {"op":"undo"}
            updateIndicator: {"id":"native-2","inputs":{"length":21},"op":"updateIndicator"}
            """
        }
    }

    @Test func `a snapshot reply becomes a Vela snapshot of its document`() throws {
        let reply = try VelaBridge.decodeReply(
            #"{"document":{"workspace":{"version":1},"drawingsBySymbol":{"MEM:A":{"version":1,"drawings":[]}}}}"#,
            to: .snapshot)
        let document = JSONValue.object([
            "workspace": .object(["version": .number(1)]),
            "drawingsBySymbol": .object(["MEM:A": .object(["version": .number(1), "drawings": .array([])])]),
        ])
        let snapshot = ChartSnapshot(engine: "vela", engineVersion: VelaEngine.version, document: document)
        #expect(reply == .snapshot(snapshot))
        #expect(try VelaBridge.decodeReply(nil, to: .restore(snapshot)) == EngineReply.none)
        #expect(throws: (any Error).self) { try VelaBridge.decodeReply(#"{"workspace":{}}"#, to: .snapshot) }
    }

    @Test func `a start with a snapshot carries its document`() throws {
        let document = JSONValue.object(["workspace": .object(["version": .number(1)]), "drawingsBySymbol": .object([:])])
        let setup = EngineSetup(
            sources: [], symbol: "X", timeframe: .oneHour, seriesStyle: .candles, theme: .builtIn("dark"),
            configuration: ChartConfiguration(),
            snapshot: ChartSnapshot(engine: "vela", engineVersion: "0.11.1", document: document))
        let payload = try #require(
            JSONSerialization.jsonObject(with: Data(VelaBridge.startJSON(setup, session: 1, debug: false).utf8)) as? [String: Any])
        let snapshot = try #require(payload["snapshot"] as? [String: Any])
        #expect(snapshot["workspace"] as? [String: Int] == ["version": 1])
        #expect(snapshot["drawingsBySymbol"] as? [String: Int] == [:])
    }

    @Test func `a command holding a number that is not finite is refused`() {
        let errors = [
            #expect(throws: ChartError.self) {
                try VelaBridge.performJSON(.updateIndicator("native-2", ["mult": .double(.nan)]))
            },
            #expect(throws: ChartError.self) {
                try VelaBridge.performJSON(
                    .addDrawing(.trendLine, [ChartPoint(time: Date(timeIntervalSince1970: 0), price: .infinity)], .price))
            },
            #expect(throws: ChartError.self) { try VelaBridge.performJSON(.setPaneHeightWeight(.price, .nan)) },
        ]
        #expect(errors.map(\.?.code) == [.unsupported, .unsupported, .unsupported])
    }

    @Test func `only hollow candles start with a candle look`() throws {
        func start(_ style: SeriesStyle) throws -> [String: Any] {
            let setup = EngineSetup(
                sources: [], symbol: "X", timeframe: .oneHour, seriesStyle: style, theme: .builtIn("dark"),
                configuration: ChartConfiguration(), snapshot: nil)
            return try #require(
                JSONSerialization.jsonObject(with: Data(VelaBridge.startJSON(setup, session: 1, debug: false).utf8)) as? [String: Any])
        }
        let hollow = try start(.hollowCandles), filled = try start(.candles)
        #expect(hollow["priceStyle"] as? String == "candles")
        #expect(hollow["candles"] as? [String: Bool] == ["bodyVisible": false, "borderVisible": true])
        #expect(filled["priceStyle"] as? String == "candles")
        #expect(filled["candles"] == nil)
    }

    @Test func `the indicator list decodes with Vela's input schema`() throws {
        let inbound = try VelaBridge.decodeInbound(
            """
            {"kind":"indicators","indicators":[{"id":"native-2","type":"rsi","title":"Relative Strength Index",\
            "visible":false,"paneId":"pane-native-2",\
            "inputs":{"length":14,"source":"HL2","overbought":70,"color":"#787b861a","fill":true,"extra":2.5},\
            "schema":[{"key":"length","title":"Length","type":"int","defval":14,"min":1,"max":5000},\
            {"key":"source","title":"Source","type":"string","defval":"Close","options":["Close","HL2"]},\
            {"key":"overbought","title":"Overbought","type":"float","defval":70,"min":0,"max":100},\
            {"key":"color","title":"Color","type":"color","defval":"#787b86"},\
            {"key":"fill","title":"Fill","type":"bool","defval":true},\
            {"key":"anchor","title":"Anchor","type":"time","defval":0,"min":0}]}]}
            """).inbound
        let schema = [
            IndicatorInput(key: "length", title: "Length", kind: .int, defaultValue: .int(14), range: 1...5_000),
            IndicatorInput(
                key: "source", title: "Source", kind: .choice(["Close", "HL2"]), defaultValue: .string("Close"),
                range: nil),
            IndicatorInput(key: "overbought", title: "Overbought", kind: .double, defaultValue: .double(70), range: 0...100),
            IndicatorInput(
                key: "color", title: "Color", kind: .color, defaultValue: .color(ChartColor(hex: 0x787B86)), range: nil),
            IndicatorInput(key: "fill", title: "Fill", kind: .bool, defaultValue: .bool(true), range: nil),
            IndicatorInput(key: "anchor", title: "Anchor", kind: .int, defaultValue: .int(0), range: 0...Double.infinity),
        ]
        let inputs: [String: IndicatorValue] = [
            "length": .int(14), "source": .string("HL2"), "overbought": .double(70),
            "color": .color(ChartColor(hex: 0x787B86, opacity: Double(0x1A) / 255)), "fill": .bool(true),
            "extra": .double(2.5),
        ]
        #expect(
            inbound
                == .indicatorsChanged([
                    Indicator(
                        id: "native-2", kind: .rsi, title: "Relative Strength Index", inputs: inputs, schema: schema,
                        isVisible: false, pane: "pane-native-2")
                ]))
    }

    @Test func `the drawing list decodes`() throws {
        let inbound = try VelaBridge.decodeInbound(
            """
            {"kind":"drawings","drawings":[{"id":"dw-1","type":"trendline","paneId":"price",\
            "anchors":[{"time":0,"price":100},{"time":3600000,"price":101.5}],"locked":true,"visible":false}]}
            """).inbound
        let anchors = [
            ChartPoint(time: Date(timeIntervalSince1970: 0), price: 100),
            ChartPoint(time: Date(timeIntervalSince1970: 3_600), price: 101.5),
        ]
        #expect(
            inbound
                == .drawingsChanged([
                    Drawing(id: "dw-1", tool: .trendLine, pane: .price, anchors: anchors, isLocked: true, isVisible: false)
                ]))
    }

    @Test func `the pane list decodes`() throws {
        let inbound = try VelaBridge.decodeInbound(
            """
            {"kind":"panes","panes":[{"id":"price","kind":"price","collapsed":false,"heightWeight":3,"indicators":["native-1"]},\
            {"id":"pane-native-2","kind":"study","collapsed":true,"indicators":["native-2","native-3"]}]}
            """).inbound
        #expect(
            inbound
                == .panesChanged([
                    Pane(id: .price, kind: .price, isCollapsed: false, heightWeight: 3, indicators: ["native-1"]),
                    Pane(
                        id: "pane-native-2", kind: .study, isCollapsed: true, heightWeight: 1,
                        indicators: ["native-2", "native-3"]),
                ]))
    }

    @Test func `the active drawing tool decodes`() throws {
        #expect(try VelaBridge.decodeInbound(#"{"kind":"drawingTool","tool":"hline"}"#).inbound == .drawingToolChanged(.horizontalLine))
        #expect(try VelaBridge.decodeInbound(#"{"kind":"drawingTool","tool":null}"#).inbound == .drawingToolChanged(nil))
    }

    @Test func `a crosshair value that is not a number is dropped`() throws {
        let inbound = try VelaBridge.decodeInbound(
            #"{"kind":"crosshair","time":0,"price":1,"values":{"close":101,"sma":null}}"#).inbound
        #expect(inbound == .crosshair(Crosshair(time: Date(timeIntervalSince1970: 0), price: 1, values: ["close": 101])))
    }

    @Test(arguments: [
        #"{"kind":"indicators","indicators":[{"id":"a","type":"rsi"}]}"#,
        #"{"kind":"drawings","drawings":[{"id":"dw-1","type":"trendline","paneId":"price","anchors":[{"time":0}],"locked":false,"visible":true}]}"#,
        #"{"kind":"panes","panes":[{"id":"x","kind":"overlay","collapsed":false,"indicators":[]}]}"#,
    ])
    func `a malformed list is rejected`(json: String) {
        #expect(throws: (any Error).self) { try VelaBridge.decodeInbound(json).inbound }
    }

    @Test func `the catalog reply carries each indicator's inputs`() throws {
        let reply = try VelaBridge.decodeReply(
            """
            {"indicators":[{"type":"rsi","title":"Relative Strength Index","multiInstance":true,"beta":false,\
            "inputs":[{"key":"overbought","title":"Overbought","type":"float","defval":70,"min":0,"max":100}]},\
            {"type":"volume","title":"Volume","multiInstance":false,"beta":true,"inputs":[]}]}
            """, to: .indicatorCatalog)
        #expect(
            reply
                == .catalog([
                    IndicatorDescriptor(
                        kind: .rsi, title: "Relative Strength Index", allowsMultiple: true, isBeta: false,
                        inputs: [
                            IndicatorInput(
                                key: "overbought", title: "Overbought", kind: .double, defaultValue: .double(70),
                                range: 0...100)
                        ]),
                    IndicatorDescriptor(kind: .volume, title: "Volume", allowsMultiple: false, isBeta: true, inputs: []),
                ]))
    }

    @Test func `a screenshot reply becomes the image its PNG holds`() throws {
        let png = Data.onePixelPNG.base64EncodedString()
        let reply = try VelaBridge.decodeReply(#"{"png":"\#(png)"}"#, to: .screenshot)
        guard case .image(let image) = reply else {
            Issue.record("Expected an image, got \(reply)")
            return
        }
        #expect(image.width == 1 && image.height == 1)
        #expect(throws: (any Error).self) { try VelaBridge.decodeReply(#"{"png":null}"#, to: .screenshot) }
        #expect(throws: (any Error).self) { try VelaBridge.decodeReply(#"{"png":"AAE="}"#, to: .screenshot) }
    }

    @Test func `an add replies with the new id and other commands with nothing`() throws {
        #expect(try VelaBridge.decodeReply(#"{"id":"native-2"}"#, to: .addIndicator(.vwap)) == .id("native-2"))
        #expect(try VelaBridge.decodeReply(#"{"id":"dw-1"}"#, to: .addDrawing(.ray, [], .price)) == .id("dw-1"))
        #expect(try VelaBridge.decodeReply(nil, to: .removeAllDrawings) == EngineReply.none)
        #expect(throws: (any Error).self) { try VelaBridge.decodeReply(nil, to: .addIndicator(.vwap)) }
    }
}
