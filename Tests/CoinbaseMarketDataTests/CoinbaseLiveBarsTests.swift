import ChartKitCore
import ChartKitTestSupport
import Foundation
import Synchronization
import Testing

@testable import CoinbaseMarketData

@Suite
struct CoinbaseLiveBarsTests {
    private let btc: Symbol = "COINBASE:BTC-USD"
    private let noWait = Backoff { _ in }

    private func ticker(_ product: String = "BTC-USD", price: String, size: String, time: String) -> String {
        """
        {"type":"ticker","sequence":1,"product_id":"\(product)","price":"\(price)","open_24h":"44000","volume_24h":"9000",\
        "low_24h":"43000","high_24h":"46000","best_bid":"\(price)","best_ask":"\(price)","side":"buy","time":"\(time)",\
        "trade_id":1,"last_size":"\(size)"}
        """
    }

    private func source(
        connector: FakeWebSocketConnector, reseedEvery: Duration = .seconds(3600),
        candles: @escaping @Sendable () throws -> String
    ) -> CoinbaseMarketData {
        let session = StubURLProtocol.session { request in
            StubURLProtocol.response(for: request, status: 200, body: try candles())
        }
        return CoinbaseMarketData(session: session, connector: connector, reseedInterval: reseedEvery, backoff: noWait)
    }

    @Test
    func `ticker messages build the forming bar`() async throws {
        let body = try Fixtures.text("candles-btc-usd-1h")
        let connector = FakeWebSocketConnector(scripts: [
            .open([
                .message(ticker(price: "44300", size: "0.5", time: "2026-12-05T05:30:00.500000Z")),
                .message(ticker("ETH-USD", price: "1", size: "1", time: "2026-12-05T05:31:00Z")),
                .message(#"{"type":"subscriptions","channels":[{"name":"ticker","product_ids":["BTC-USD"]}]}"#),
                .message(ticker(price: "45300", size: "0.25", time: "2026-12-05T05:45:00Z")),
                .message(ticker(price: "45310", size: "0.1", time: "2026-12-05T06:00:01Z")),
            ])
        ])
        let source = source(connector: connector) { body }
        var bars: [Bar] = []
        for try await bar in source.liveBars(for: btc, timeframe: .oneHour) {
            bars.append(bar)
            if bars.count == 4 { break }
        }
        let hour = Date(timeIntervalSince1970: 1_796_446_800)
        // The REST seed first: the recorded 05:00 candle.
        #expect(bars[0] == Bar(time: hour, open: 44489.97, high: 45175.46, low: 44123.67, close: 44230.25, volume: 1409.3040849))
        #expect(bars[1].close == 44300)
        #expect(abs(bars[1].volume! - 1409.8040849) < 1e-9)
        #expect(bars[2].high == 45300)
        #expect(bars[2].close == 45300)
        #expect(bars[3] == Bar(time: hour.addingTimeInterval(3600), open: 45310, high: 45310, low: 45310, close: 45310, volume: 0.1))
    }

    @Test
    func `the socket subscribes to the ticker channel of the product`() async throws {
        let body = try Fixtures.text("candles-btc-usd-1h")
        let connector = FakeWebSocketConnector(scripts: [
            .open([.message(ticker(price: "44300", size: "0.5", time: "2026-12-05T05:30:00Z"))])
        ])
        let source = source(connector: connector) { body }
        var count = 0
        for try await _ in source.liveBars(for: btc, timeframe: .oneHour) {
            count += 1
            if count == 2 { break }
        }
        let sent = try #require(connector.connections.first?.sent.first)
        let message = try JSONSerialization.jsonObject(with: Data(sent.utf8)) as? NSDictionary
        #expect(message == ["type": "subscribe", "product_ids": ["BTC-USD"], "channels": ["ticker"]])
    }

    @Test
    func `a dropped socket reconnects and subscribes again`() async throws {
        let body = try Fixtures.text("candles-btc-usd-1h")
        let connector = FakeWebSocketConnector(scripts: [
            .open([.message(ticker(price: "44300", size: "0.5", time: "2026-12-05T05:30:00Z")), .drop]),
            .open([.message(ticker(price: "44400", size: "0.5", time: "2026-12-05T05:40:00Z"))]),
        ])
        let source = source(connector: connector) { body }
        var closes: [Double] = []
        for try await bar in source.liveBars(for: btc, timeframe: .oneHour) {
            closes.append(bar.close)
            if closes.count == 3 { break }
        }
        #expect(closes == [44230.25, 44300, 44400])
        #expect(connector.connections.count == 2)
        #expect(connector.connections[1].sent.count == 1)
    }

    @Test
    func `the forming bar is re-seeded from the candles`() async throws {
        let calls = Mutex(0)
        let connector = FakeWebSocketConnector(scripts: [.open([])])
        let source = source(connector: connector, reseedEvery: .milliseconds(20)) {
            let volume = calls.withLock { $0 += 1; return $0 == 1 ? 1 : 2 }
            return "[[1796446800,44123.67,45175.46,44489.97,44230.25,\(volume)]]"
        }
        var volumes: [Double?] = []
        for try await bar in source.liveBars(for: btc, timeframe: .oneHour) {
            volumes.append(bar.volume)
            if volumes.count == 2 { break }
        }
        #expect(volumes == [1, 2])
    }

    @Test
    func `a failed seed finishes the stream with the error`() async throws {
        let connector = FakeWebSocketConnector(scripts: [.open([])])
        let session = StubURLProtocol.session { StubURLProtocol.response(for: $0, status: 400, body: "bad") }
        let source = CoinbaseMarketData(session: session, connector: connector, reseedInterval: .seconds(60), backoff: noWait)
        await #expect(throws: (any Error).self) {
            for try await _ in source.liveBars(for: btc, timeframe: .oneHour) {}
        }
    }
}
