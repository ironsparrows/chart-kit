import ChartKitCore
import ChartKitTestSupport
import Foundation
import Synchronization
import Testing

@testable import CoinbaseMarketData

@Suite
struct CoinbaseMarketDataTests {
    /// The recorded hourly candles run from 2026-12-05 00:00 to 05:00 UTC, newest first.
    private let firstHour = Date(timeIntervalSince1970: 1_796_428_800)
    private let btc: Symbol = "COINBASE:BTC-USD"

    private func source(_ handler: @escaping StubURLProtocol.Handler) -> CoinbaseMarketData {
        CoinbaseMarketData(session: StubURLProtocol.session(handler: handler))
    }

    @Test
    func `the source identifies itself as Coinbase`() {
        let source = CoinbaseMarketData()
        #expect(source.name == "COINBASE")
        #expect(source.displayName == "Coinbase")
    }

    @Test
    func `candles arrive newest first and are returned oldest first`() async throws {
        let requests = Mutex<[URLRequest]>([])
        let body = try Fixtures.text("candles-btc-usd-1h")
        let source = source { request in
            requests.withLock { $0.append(request) }
            return StubURLProtocol.response(for: request, status: 200, body: body)
        }
        let to = firstHour.addingTimeInterval(5 * 3600)
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneHour, range: .init(from: firstHour, to: to)))
        #expect(bars.map(\.time) == (0...5).map { firstHour.addingTimeInterval(Double($0) * 3600) })
        #expect(bars.first == Bar(time: firstHour, open: 45429.12, high: 45871.34, low: 43843.01, close: 43927.23, volume: 4683.74625449))
        let url = try #require(requests.withLock { $0.first?.url })
        let query = try #require(url.query)
        #expect(url.path == "/products/BTC-USD/candles")
        #expect(query.contains("granularity=3600"))
        #expect(query.contains("start=2026-12-05T00:00:00Z"))
        #expect(query.contains("end=2026-12-05T05:00:00Z"))
    }

    @Test
    func `a request over 300 bars pages`() async throws {
        let pages = Mutex<[(start: Date, end: Date)]>([])
        let source = source { request in
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let start = try Date(items.first { $0.name == "start" }!.value!, strategy: .iso8601)
            let end = try Date(items.first { $0.name == "end" }!.value!, strategy: .iso8601)
            pages.withLock { $0.append((start, end)) }
            // Like the exchange: newest first, at most 300 rows inside [start, end].
            let times = stride(from: end.timeIntervalSince1970, through: start.timeIntervalSince1970, by: -60).prefix(300)
            let rows = times.map { "[\(Int($0)),1,3,2,2.5,10]" }.joined(separator: ",")
            return StubURLProtocol.response(for: request, status: 200, body: "[\(rows)]")
        }
        let to = Date(timeIntervalSince1970: 1_796_446_800)
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .oneMinute, range: .init(to: to, limit: 650)))
        #expect(bars.count == 650)
        #expect(bars.last?.time == to)
        #expect(bars.map(\.time) == bars.map(\.time).sorted())
        #expect(Set(bars.map(\.time)).count == 650)
        #expect(pages.withLock { $0.count } == 3)
        #expect(pages.withLock { $0.allSatisfy { $0.end.timeIntervalSince($0.start) <= 300 * 60 } })
    }

    @Test
    func `four hours are aggregated from hourly candles`() async throws {
        let requests = Mutex<[String]>([])
        let body = try Fixtures.text("candles-btc-usd-1h")
        let source = source { request in
            requests.withLock { $0.append(request.url?.query ?? "") }
            return StubURLProtocol.response(for: request, status: 200, body: body)
        }
        let range = BarRequest.Range(from: firstHour, to: firstHour.addingTimeInterval(5 * 3600))
        let bars = try await source.bars(for: BarRequest(symbol: btc, timeframe: .fourHours, range: range))
        #expect(requests.withLock { $0.allSatisfy { $0.contains("granularity=3600") } })
        #expect(bars.count == 2)
        #expect(bars[0].time == firstHour)
        #expect(bars[0].open == 45429.12)
        #expect(bars[0].high == 45871.34)
        #expect(bars[0].low == 42999)
        #expect(bars[0].close == 44048.32)
        #expect(abs(bars[0].volume! - 14375.54636452) < 1e-6)
        #expect(bars[1].time == firstHour.addingTimeInterval(4 * 3600))
        #expect(bars[1].open == 44048.32)
        #expect(bars[1].high == 45175.46)
        #expect(bars[1].low == 43918.26)
        #expect(bars[1].close == 44230.25)
    }

    @Test(arguments: [
        (Timeframe.minutes(30), 900), (.hours(2), 3600), (.hours(6), 21600), (.oneDay, 86400),
        (.oneWeek, 86400), (.oneMonth, 86400), (.fiveMinutes, 300),
    ])
    func `each timeframe is fetched at the coarsest granularity that divides it`(timeframe: Timeframe, granularity: Int) async throws {
        let requests = Mutex<[String]>([])
        let source = source { request in
            requests.withLock { $0.append(request.url?.query ?? "") }
            return StubURLProtocol.response(for: request, status: 200, body: "[]")
        }
        _ = try await source.bars(for: BarRequest(symbol: btc, timeframe: timeframe, range: .init(limit: 1)))
        #expect(requests.withLock { $0.first?.contains("granularity=\(granularity)") } == true)
    }

    @Test
    func `a timeframe under one minute is unavailable`() async throws {
        let source = source { StubURLProtocol.response(for: $0, status: 200, body: "[]") }
        await #expect(throws: MarketDataError.timeframeUnavailable(finest: .oneMinute, suggested: .oneMinute)) {
            _ = try await source.bars(for: BarRequest(symbol: btc, timeframe: .seconds(30)))
        }
    }

    @Test
    func `an unknown product is a symbol not found error`() async throws {
        let source = source { StubURLProtocol.response(for: $0, status: 404, body: #"{"message":"NotFound"}"#) }
        let unknown: Symbol = "COINBASE:NOPE-USD"
        await #expect(throws: MarketDataError.symbolNotFound(unknown)) {
            _ = try await source.bars(for: BarRequest(symbol: unknown, timeframe: .oneHour))
        }
    }
}
