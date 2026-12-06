import ChartKitTestSupport
import Foundation
import MarketData
import Synchronization
import Testing

@testable import BinanceMarketData

@Suite
struct BinanceMarketDataTests {
    private static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func source(
        market: BinanceMarketData.Market = .spot,
        connector: FakeWebSocketConnector = FakeWebSocketConnector(scripts: []),
        handler: @escaping StubURLProtocol.Handler
    ) -> BinanceMarketData {
        BinanceMarketData(
            market: market, session: StubURLProtocol.session(handler: handler), connector: connector)
    }

    private func query(_ request: URLRequest, _ name: String) -> String? {
        URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == name }?.value
    }

    private let btc = Symbol("BTCUSDT", source: "binance")

    @Test
    func `the source is named BINANCE`() {
        let source = BinanceMarketData()
        #expect(source.name == "BINANCE")
        #expect(source.displayName == "Binance")
    }

    @Test
    func `klines decode into bars with open times`() async throws {
        let body = try Self.fixture("klines")
        let requests = Mutex<[URLRequest]>([])
        let source = source { request in
            requests.withLock { $0.append(request) }
            return StubURLProtocol.response(for: request, status: 200, body: body)
        }
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(limit: 3)))
        #expect(bars.count == 3)
        #expect(
            bars[0]
                == Bar(
                    time: Date(timeIntervalSince1970: 1_796_540_400), open: 43629.02, high: 44155.25,
                    low: 43420.00, close: 44012.56, volume: 1666.37924))
        #expect(bars.map(\.time) == bars.map(\.time).sorted())
        let request = try #require(requests.withLock { $0.first })
        #expect(request.url?.host == "api.binance.com")
        #expect(request.url?.path == "/api/v3/klines")
        #expect(query(request, "symbol") == "BTCUSDT")
        #expect(query(request, "interval") == "1h")
        #expect(query(request, "limit") == "3")
    }

    @Test
    func `futures klines use the futures endpoint`() async throws {
        let body = try Self.fixture("klines")
        let host = Mutex<String?>(nil)
        let source = source(market: .usdMarginedFutures) { request in
            host.withLock { $0 = request.url!.host! + request.url!.path }
            return StubURLProtocol.response(for: request, status: 200, body: body)
        }
        _ = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(limit: 3)))
        #expect(host.withLock { $0 } == "fapi.binance.com/fapi/v1/klines")
    }

    @Test
    func `a request over 1,000 bars pages backwards`() async throws {
        let requests = Mutex<[URLRequest]>([])
        let source = source { request in
            requests.withLock { $0.append(request) }
            let count = Int(query(request, "limit")!)!
            let end = query(request, "endTime").flatMap { Int64($0) } ?? 3_600_000 * 2_000
            // The newest `count` hourly bars that open at or before `end`.
            let last = end / 3_600_000 * 3_600_000
            let rows = (0..<count).map { index in
                let open = last - Int64(count - 1 - index) * 3_600_000
                return #"[\#(open),"1","2","0.5","1.5","10",\#(open + 3_599_999),"0",1,"0","0","0"]"#
            }
            return StubURLProtocol.response(for: request, status: 200, body: "[" + rows.joined(separator: ",") + "]")
        }
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(limit: 1_500)))
        #expect(bars.count == 1_500)
        #expect(Set(bars.map(\.time)).count == 1_500)
        #expect(bars.map(\.time) == bars.map(\.time).sorted())
        let sent = requests.withLock { $0 }
        #expect(sent.map { query($0, "limit") } == ["1000", "500"])
        #expect(query(sent[0], "endTime") == nil)
        let secondEnd = try #require(query(sent[1], "endTime").flatMap { Int64($0) })
        #expect(secondEnd == Int64(bars[500].time.timeIntervalSince1970 * 1_000) - 1)
    }

    @Test
    func `a window wider than 1,000 bars is read forward in full`() async throws {
        let requests = Mutex<[URLRequest]>([])
        let source = source { request in
            requests.withLock { $0.append(request) }
            let size = Int(query(request, "limit")!)!
            let start = Int64(query(request, "startTime")!)!
            let end = Int64(query(request, "endTime")!)!
            var rows: [String] = []
            var open = (start + 3_599_999) / 3_600_000 * 3_600_000
            while rows.count < size, open <= end {
                rows.append(#"[\#(open),"1","2","0.5","1.5","10",\#(open + 3_599_999),"0",1,"0","0","0"]"#)
                open += 3_600_000
            }
            return StubURLProtocol.response(for: request, status: 200, body: "[" + rows.joined(separator: ",") + "]")
        }
        let window = BarRequest.Range(
            from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 2_499 * 3_600))
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: window))
        #expect(bars.count == 2_500)
        #expect(requests.withLock { $0.map { query($0, "limit") } } == ["1000", "1000", "1000"])
    }

    @Test
    func `a 45-minute timeframe is aggregated from 15-minute klines`() async throws {
        let interval = Mutex<String?>(nil)
        let source = source { request in
            interval.withLock { $0 = query(request, "interval") }
            // Two 45-minute buckets of 15-minute klines: opens 0, 15, 30 and 45, 60, 75 minutes.
            let rows = (0..<6).map { index -> String in
                let open = Int64(index) * 900_000
                let base = Double(index)
                return #"[\#(open),"\#(base + 1)","\#(base + 5)","\#(base)","\#(base + 2)","10",\#(open + 899_999),"0",1,"0","0","0"]"#
            }
            return StubURLProtocol.response(for: request, status: 200, body: "[" + rows.joined(separator: ",") + "]")
        }
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .minutes(45), range: .init(limit: 2)))
        #expect(interval.withLock { $0 } == "15m")
        #expect(
            bars == [
                Bar(time: Date(timeIntervalSince1970: 0), open: 1, high: 7, low: 0, close: 4, volume: 30),
                Bar(time: Date(timeIntervalSince1970: 2_700), open: 4, high: 10, low: 3, close: 7, volume: 30),
            ])
    }

    @Test
    func `a 451 falls back to binance.us`() async throws {
        let body = try Self.fixture("klines")
        let hosts = Mutex<[String]>([])
        let source = source { request in
            hosts.withLock { $0.append(request.url!.host! + request.url!.path) }
            return request.url!.host == "api.binance.com"
                ? StubURLProtocol.response(for: request, status: 451, body: "unavailable")
                : StubURLProtocol.response(for: request, status: 200, body: body)
        }
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(limit: 3)))
        #expect(bars.count == 3)
        #expect(hosts.withLock { $0 } == ["api.binance.com/api/v3/klines", "api.binance.us/api/v3/klines"])
    }

    @Test
    func `futures never fall back`() async throws {
        let source = source(market: .usdMarginedFutures) {
            StubURLProtocol.response(for: $0, status: 451, body: "unavailable")
        }
        await #expect(throws: (any Error).self) {
            _ = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(limit: 3)))
        }
    }

    @Test
    func `an unknown symbol throws symbolNotFound`() async throws {
        let source = source {
            StubURLProtocol.response(for: $0, status: 400, body: #"{"code":-1121,"msg":"Invalid symbol."}"#)
        }
        await #expect(throws: MarketDataError.symbolNotFound(btc)) {
            _ = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(limit: 3)))
        }
    }

    @Test
    func `a sub-minute timeframe is unavailable`() async throws {
        let source = source { StubURLProtocol.response(for: $0, status: 200, body: "[]") }
        await #expect(throws: MarketDataError.timeframeUnavailable(finest: .oneMinute, suggested: .oneMinute)) {
            _ = try await source.bars(for: BarRequest(symbol: btc, timeframe: .seconds(30)))
        }
    }

    @Test
    func `kline messages become live bars, open or closed`() async throws {
        let open = try Self.fixture("klineMessage")
        let closed = open.replacingOccurrences(of: #""x":false"#, with: #""x":true"#)
            .replacingOccurrences(of: #""c":"44021.54000000""#, with: #""c":"44100.00000000""#)
        let connector = FakeWebSocketConnector(scripts: [.open([.message(open), .message(closed)])])
        let source = source(connector: connector) { StubURLProtocol.response(for: $0, status: 404) }
        var received: [Bar] = []
        for try await bar in source.liveBars(for: btc, timeframe: .oneHour) {
            received.append(bar)
            if received.count == 2 { break }
        }
        let time = Date(timeIntervalSince1970: 1_796_547_600)
        #expect(
            received == [
                Bar(time: time, open: 43966.80, high: 44051.51, low: 43660.78, close: 44021.54, volume: 381.27529),
                Bar(time: time, open: 43966.80, high: 44051.51, low: 43660.78, close: 44100.00, volume: 381.27529),
            ])
    }

    @Test
    func `the live stream connects to the lowercased kline stream`() async throws {
        let urls = Mutex<[URL]>([])
        let open = try Self.fixture("klineMessage")
        let inner = FakeWebSocketConnector(scripts: [.open([.message(open)])])
        let spy = RecordingConnector(inner: inner) { url in urls.withLock { $0.append(url) } }
        let source = BinanceMarketData(
            market: .usdMarginedFutures,
            session: StubURLProtocol.session { StubURLProtocol.response(for: $0, status: 404) },
            connector: spy)
        for try await _ in source.liveBars(for: btc, timeframe: .oneHour) { break }
        #expect(urls.withLock { $0.map(\.absoluteString) } == ["wss://fstream.binance.com/market/ws/btcusdt@kline_1h"])
    }

    @Test
    func `spot live bars use the spot stream`() async throws {
        let urls = Mutex<[URL]>([])
        let open = try Self.fixture("klineMessage")
        let inner = FakeWebSocketConnector(scripts: [.open([.message(open)])])
        let spy = RecordingConnector(inner: inner) { url in urls.withLock { $0.append(url) } }
        let source = BinanceMarketData(
            session: StubURLProtocol.session { StubURLProtocol.response(for: $0, status: 404) }, connector: spy)
        for try await _ in source.liveBars(for: btc, timeframe: .oneHour) { break }
        #expect(urls.withLock { $0.map(\.absoluteString) } == ["wss://stream.binance.com:9443/ws/btcusdt@kline_1h"])
    }

    @Test
    func `exchange info lists trading symbols with their tick size`() async throws {
        let body = try Self.fixture("exchangeInfo")
        let source = source { StubURLProtocol.response(for: $0, status: 200, body: body) }
        let symbols = try await source.symbols()
        #expect(symbols.map(\.symbol) == [Symbol("BTCUSDT", source: "BINANCE"), Symbol("ETHUSDT", source: "BINANCE")])
        let first = try #require(symbols.first)
        #expect(first.priceIncrement == 0.01)
        #expect(first.name == "BTC / USDT")
        #expect(first.exchange == "Binance")
        #expect(first.kind == .crypto)
    }

    @Test
    func `symbol info finds one trading symbol and nil for the rest`() async throws {
        let body = try Self.fixture("exchangeInfo")
        let source = source { StubURLProtocol.response(for: $0, status: 200, body: body) }
        let info = try await source.symbolInfo(for: btc)
        #expect(info?.priceIncrement == 0.01)
        #expect(try await source.symbolInfo(for: Symbol("LUNAUSDT")) == nil)
    }
}

private struct RecordingConnector: WebSocketConnector {
    let inner: FakeWebSocketConnector
    let record: @Sendable (URL) -> Void

    func connect(_ url: URL) async throws -> any WebSocketConnection {
        record(url)
        return try await inner.connect(url)
    }
}
