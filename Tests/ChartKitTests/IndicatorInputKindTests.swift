import Testing

import ChartKit

@Suite("Indicator input kind")
struct IndicatorInputKindTests {
    @Test func `a choice lists its options in order`() {
        #expect(IndicatorInput.Kind.choice(["Close", "HL2", "Open"]).options == ["Close", "HL2", "Open"])
    }

    @Test(arguments: [IndicatorInput.Kind.int, .double, .string, .bool, .color])
    func `other kinds have no options`(kind: IndicatorInput.Kind) {
        #expect(kind.options == nil)
    }

    @Test func `a choice is none of the other kinds`() {
        let choice = IndicatorInput.Kind.choice(["Close"])
        #expect(![IndicatorInput.Kind.int, .double, .string, .bool, .color].contains(choice))
    }
}
