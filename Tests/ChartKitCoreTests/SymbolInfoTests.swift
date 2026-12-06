import Foundation
import Testing

@testable import ChartKitCore

@Suite("Symbol info")
struct SymbolInfoTests {
    @Test func `a regular session round-trips through JSON`() throws {
        let session = TradingSession.regular(
            opens: TimeOfDay(hour: 9, minute: 30), closes: TimeOfDay(hour: 16, minute: 0),
            extended: TimeOfDay(hour: 4, minute: 0)...TimeOfDay(hour: 20, minute: 0))
        let decoded = try JSONDecoder().decode(TradingSession.self, from: JSONEncoder().encode(session))
        #expect(decoded == session)
    }

    @Test func `a continuous session round-trips through JSON`() throws {
        let decoded = try JSONDecoder().decode(
            TradingSession.self, from: JSONEncoder().encode(TradingSession.continuous))
        #expect(decoded == .continuous)
    }

    @Test(arguments: [
        #"{"opens":{"hour":9,"minute":30}}"#,
        #"{"closes":{"hour":16,"minute":0}}"#,
        #"{"extended":[{"hour":4,"minute":0},{"hour":20,"minute":0}]}"#,
    ])
    func `a half-set session throws`(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(TradingSession.self, from: Data(json.utf8))
        }
    }

    @Test func `symbol info round-trips through JSON`() throws {
        let info = SymbolInfo(symbol: "BINANCE:BTCUSDT", kind: .crypto, hasVolume: false)
        let decoded = try JSONDecoder().decode(SymbolInfo.self, from: JSONEncoder().encode(info))
        #expect(decoded == info)
    }
}
