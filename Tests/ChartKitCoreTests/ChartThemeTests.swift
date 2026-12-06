import Testing

@testable import ChartKitCore

@Suite("Chart theme")
struct ChartThemeTests {
    @Test func `automatic follows the appearance`() {
        #expect(ChartTheme.automatic.resolved(isDark: true) == .builtIn("dark"))
        #expect(ChartTheme.automatic.resolved(isDark: false) == .builtIn("light"))
    }

    @Test func `a custom theme ignores the appearance`() {
        let colors = ChartTheme.Colors(
            background: .init(hex: 0), text: .init(hex: 0xFFFFFF), grid: .init(hex: 0x222222),
            border: .init(hex: 0x222222), up: .init(hex: 0x00FF00), down: .init(hex: 0xFF0000), fontFamily: "Menlo")
        #expect(ChartTheme.custom(colors).resolved(isDark: false) == .custom(colors))
    }
}
