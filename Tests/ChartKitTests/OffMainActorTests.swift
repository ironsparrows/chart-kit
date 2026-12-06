import ChartKit
import Foundation
import Testing

@Suite("Off main actor")
struct OffMainActorTests {
    @Test func `apps build values and serve bars from a detached task`() async throws {
        let (displayName, bars, spec) = try await Task.detached {
            let symbol = Symbol("BTCUSD", source: "example")
            let request = BarRequest(symbol: symbol, timeframe: .oneHour, range: .init(limit: 2))
            let source: any MarketDataSource = FixedSource()
            // A synchronous read without `await` compiles only while the protocol is nonisolated.
            let displayName = source.displayName
            let bars = try await source.bars(for: request)
            return (displayName, bars, IndicatorSpec.sma(length: 20))
        }.value

        #expect(displayName == "EXAMPLE")
        #expect(bars.map(\.close) == [101, 102])
        #expect(spec == .named(.sma, inputs: ["length": .int(20), "source": .string("Close")]))
    }
}

/// A source with no actor isolation, serving the last bars of a fixed hourly series.
private struct FixedSource: MarketDataSource {
    let name = "EXAMPLE"

    func bars(for request: BarRequest) async throws -> [Bar] {
        let bars = (0..<3).map { hour in
            Bar(
                time: Date(timeIntervalSince1970: Double(hour) * 3_600), open: 100, high: 103, low: 99,
                close: 100 + Double(hour))
        }
        return Array(bars.suffix(request.range.limit ?? bars.count))
    }
}
