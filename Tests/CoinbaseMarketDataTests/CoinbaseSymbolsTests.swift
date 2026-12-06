import ChartKitCore
import ChartKitTestSupport
import Foundation
import Testing

@testable import CoinbaseMarketData

@Suite
struct CoinbaseSymbolsTests {
    private func source() throws -> CoinbaseMarketData {
        let body = try Fixtures.text("products")
        return CoinbaseMarketData(session: StubURLProtocol.session { request in
            if request.url?.path == "/products" { return StubURLProtocol.response(for: request, status: 200, body: body) }
            return StubURLProtocol.response(for: request, status: 404)
        })
    }

    @Test
    func `offline products are left out`() async throws {
        let symbols = try await source().symbols()
        #expect(Set(symbols.map(\.symbol.ticker)) == ["BTC-USD", "ETH-EUR"])
    }

    @Test
    func `a product becomes symbol facts with its quote increment`() async throws {
        let symbols = try await source().symbols()
        let btc = try #require(symbols.first { $0.symbol.ticker == "BTC-USD" })
        #expect(btc.symbol == "COINBASE:BTC-USD")
        #expect(btc.exchange == "Coinbase")
        #expect(btc.kind == .crypto)
        #expect(btc.priceIncrement == 0.01)
        #expect(btc.timeframes?.finest == .oneMinute)
    }

    @Test
    func `symbol info is found in the product list and nil for an unknown product`() async throws {
        let source = try source()
        #expect(try await source.symbolInfo(for: "COINBASE:ETH-EUR")?.priceIncrement == 0.01)
        #expect(try await source.symbolInfo(for: "COINBASE:MATIC-EUR") == nil)
        #expect(try await source.symbolInfo(for: "COINBASE:NOPE-USD") == nil)
    }
}
