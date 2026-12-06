import Foundation
import Testing

@testable import ChartKitCore

@Suite("Symbol")
struct SymbolTests {
    @Test(arguments: [
        ("BINANCE:BTCUSDT", "BINANCE", "BTCUSDT"), ("binance:BTCUSDT", "BINANCE", "BTCUSDT"),
        ("hyperliquid:xyz:TSLA", "HYPERLIQUID", "xyz:TSLA"), ("PURR/USDC", nil, "PURR/USDC"),
        ("BTCUSDT.P", nil, "BTCUSDT.P"),
    ])
    func `parsing splits at the first colon`(text: String, source: String?, ticker: String) {
        let symbol = Symbol(parsing: text)
        #expect(symbol.source == source)
        #expect(symbol.ticker == ticker)
    }

    @Test func `it encodes as its text`() throws {
        let data = try JSONEncoder().encode(["s": Symbol("BTCUSDT", source: "binance")])
        #expect(String(decoding: data, as: UTF8.self) == #"{"s":"BINANCE:BTCUSDT"}"#)
    }

    @Test func `it round-trips through JSON`() throws {
        let symbol = Symbol("xyz:TSLA", source: "hyperliquid")
        let decoded = try JSONDecoder().decode([String: Symbol].self, from: JSONEncoder().encode(["s": symbol]))
        #expect(decoded["s"] == symbol)
    }
}
