public import ChartKitCore
public import SwiftUI

extension ChartColor {
    /// Creates a color from a SwiftUI color, resolved in the default environment and converted to sRGB.
    public init(_ color: Color) {
        let resolved = color.resolve(in: EnvironmentValues())
        self.init(
            red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue),
            opacity: Double(resolved.opacity))
    }
}
