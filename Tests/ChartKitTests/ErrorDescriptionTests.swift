import ChartKit
import Foundation
import Testing

@Suite("Error descriptions")
struct ErrorDescriptionTests {
    @Test func `a chart error reads as its message`() {
        let error: any Error = ChartError(code: .engine, message: "The chart restarted before the command ran.")
        #expect(error.localizedDescription == "The chart restarted before the command ran.")
    }

    @Test(arguments: [
        (
            MarketDataError.timeframeUnavailable(finest: .oneDay, suggested: .oneDay),
            "The source has no bars at this timeframe; the finest it serves is 1D. Try 1D."
        ),
        (
            .timeframeUnavailable(finest: .oneHour, suggested: nil),
            "The source has no bars at this timeframe; the finest it serves is 1h."
        ),
        (.symbolNotFound("EXCHANGE:NOPE"), "The source does not know the symbol EXCHANGE:NOPE."),
    ])
    func `a market data error names what the source cannot serve`(error: MarketDataError, text: String) {
        #expect((error as any Error).localizedDescription == text)
    }
}
