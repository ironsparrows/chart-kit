import Testing

@testable import ChartKitCore

@Suite("Chart color")
struct ChartColorTests {
    @Test(arguments: [
        (ChartColor(hex: 0x089981), "#089981ff"), (ChartColor(hex: 0xF23645, opacity: 0.5), "#f2364580"),
        (ChartColor(red: 1, green: 1, blue: 1, opacity: 0), "#ffffff00"),
    ])
    func `css value is lowercase rgba hex`(color: ChartColor, css: String) {
        #expect(color.cssValue == css)
    }
}
