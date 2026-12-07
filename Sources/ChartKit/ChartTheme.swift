public import SwiftUI

/// An sRGB color with opacity, every component in `0...1`.
public struct ChartColor: Hashable, Sendable, Codable {
    /// Red component.
    public let red: Double
    /// Green component.
    public let green: Double
    /// Blue component.
    public let blue: Double
    /// Opacity, where 1 is opaque.
    public let opacity: Double

    /// Creates a color; components outside `0...1` are clamped, and a component that is not finite becomes 0.
    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = ChartColor.clamped(red)
        self.green = ChartColor.clamped(green)
        self.blue = ChartColor.clamped(blue)
        self.opacity = ChartColor.clamped(opacity)
    }

    /// Creates a color from `0xRRGGBB`.
    public init(hex: UInt32, opacity: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    /// Creates a color from a SwiftUI color, resolved in the default environment and converted to sRGB.
    public init(_ color: Color) {
        let resolved = color.resolve(in: EnvironmentValues())
        self.init(
            red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue),
            opacity: Double(resolved.opacity))
    }

    private enum CodingKeys: String, CodingKey {
        case red, green, blue, opacity
    }

    /// Throws `DecodingError` when a component is outside `0...1`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        for key in [CodingKeys.red, .green, .blue, .opacity] {
            let component = try container.decode(Double.self, forKey: key)
            guard (0...1).contains(component) else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "A color component must be within 0...1.")
            }
        }
        self.init(
            red: try container.decode(Double.self, forKey: .red), green: try container.decode(Double.self, forKey: .green),
            blue: try container.decode(Double.self, forKey: .blue), opacity: try container.decode(Double.self, forKey: .opacity))
    }

    /// The color as lowercase `#rrggbbaa`; each component rounds to the nearest byte.
    var cssValue: String {
        let bytes = [red, green, blue, opacity].map { UInt8(($0 * 255).rounded()) }
        return "#" + bytes.map { String($0, radix: 16).leftPadded(to: 2) }.joined()
    }

    private static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(0, length - count)) + self
    }
}

/// The look of the chart: a built-in theme, one that follows the appearance, or custom colors.
public struct ChartTheme: Hashable, Sendable {
    private enum Storage: Hashable, Sendable {
        case dark, light, automatic
        case custom(Colors)
    }

    private let storage: Storage

    private init(_ storage: Storage) {
        self.storage = storage
    }

    /// The built-in dark theme.
    public static let dark = ChartTheme(.dark)
    /// The built-in light theme.
    public static let light = ChartTheme(.light)
    /// Dark or light, following the system appearance.
    public static let automatic = ChartTheme(.automatic)

    /// A theme drawn with `colors`, whatever the appearance.
    public static func custom(_ colors: Colors) -> ChartTheme {
        ChartTheme(.custom(colors))
    }

    /// The colors and font of a custom theme.
    public struct Colors: Hashable, Sendable {
        /// Fill behind the plot.
        public var background: ChartColor
        /// Axis labels and other text.
        public var text: ChartColor
        /// Grid lines.
        public var grid: ChartColor
        /// Axis and pane borders.
        public var border: ChartColor
        /// Color of rising bars.
        public var up: ChartColor
        /// Color of falling bars.
        public var down: ChartColor
        /// CSS font family for chart text.
        public var fontFamily: String

        /// Creates a color set.
        public init(
            background: ChartColor, text: ChartColor, grid: ChartColor, border: ChartColor,
            up: ChartColor, down: ChartColor, fontFamily: String
        ) {
            self.background = background
            self.text = text
            self.grid = grid
            self.border = border
            self.up = up
            self.down = down
            self.fontFamily = fontFamily
        }
    }

    /// What the chart is given to draw.
    enum Resolved: Equatable, Sendable {
        /// The chart's built-in dark theme.
        case dark
        /// The chart's built-in light theme.
        case light
        /// The chart drawn with these colors.
        case custom(Colors)
    }

    /// Settles the theme for the current appearance.
    func resolved(isDark: Bool) -> Resolved {
        switch storage {
        case .dark: .dark
        case .light: .light
        case .automatic: isDark ? .dark : .light
        case .custom(let colors): .custom(colors)
        }
    }
}
