import ChartKit
import Testing

@Suite("Exports")
struct ExportsTests {
    @Test func `importing ChartKit alone exposes the core values`() {
        let request = BarRequest(symbol: "BINANCE:BTCUSDT", timeframe: .oneHour, range: .init(limit: 10))
        #expect(request.symbol.ticker == "BTCUSDT")
    }
}
