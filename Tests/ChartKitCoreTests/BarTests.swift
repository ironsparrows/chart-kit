import Foundation
import Testing

@testable import ChartKitCore

@Suite("Bar")
struct BarTests {
    @Test func `it round-trips through JSON with no volume`() throws {
        let bar = Bar(time: Date(timeIntervalSince1970: 1_700_000_000), open: 1, high: 3, low: 0.5, close: 2, volume: nil)
        let decoded = try JSONDecoder().decode(Bar.self, from: JSONEncoder().encode(bar))
        #expect(decoded == bar)
        #expect(decoded.volume == nil)
    }
}
