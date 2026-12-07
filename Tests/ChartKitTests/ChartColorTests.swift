import Testing

@testable import ChartKit

@Suite("Chart color")
struct ChartColorTests {
    @Test(arguments: [
        (ChartColor(hex: 0x089981), "#089981ff"), (ChartColor(hex: 0xF23645, opacity: 0.5), "#f2364580"),
        (ChartColor(red: 1, green: 1, blue: 1, opacity: 0), "#ffffff00"),
    ])
    func `css value is lowercase rgba hex`(color: ChartColor, css: String) {
        #expect(color.cssValue == css)
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, 0.0 / 0.0])
    func `a component that is not finite becomes zero`(value: Double) {
        let color = ChartColor(red: value, green: 0.5, blue: value, opacity: value)
        #expect(color.red == 0)
        #expect(color.blue == 0)
        #expect(color.opacity == 0)
        #expect(color.cssValue == "#00800000")
    }

    @Test func `components outside the unit range are clamped`() {
        #expect(ChartColor(red: -1, green: 2, blue: 0.5, opacity: 7).cssValue == "#00ff80ff")
    }
}
