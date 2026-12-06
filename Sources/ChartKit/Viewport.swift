public import Foundation

/// A named span of time to bring into view.
public struct VisibleRangePreset: Hashable, Sendable {
    /// The label the chart shows for the preset.
    public let rawValue: String

    private init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public static let oneDay = VisibleRangePreset("1D")
    public static let oneWeek = VisibleRangePreset("1W")
    public static let oneMonth = VisibleRangePreset("1M")
    public static let threeMonths = VisibleRangePreset("3M")
    public static let sixMonths = VisibleRangePreset("6M")
    public static let oneYear = VisibleRangePreset("1Y")
    public static let fiveYears = VisibleRangePreset("5Y")
    public static let yearToDate = VisibleRangePreset("YTD")
    public static let all = VisibleRangePreset("ALL")
}

/// Reads and changes the time span on screen. Reached via `ChartController.viewport`.
@MainActor
public struct ChartViewport {
    let controller: ChartController

    /// The time span on screen, once bars are loaded.
    public var visibleRange: DateInterval? { controller.visibleRange }

    /// Brings `range` into view.
    public func show(_ range: DateInterval) async throws(ChartError) {
        try await controller.perform(.showRange(range))
    }

    /// Brings a preset span, ending at the latest bar, into view.
    public func show(_ preset: VisibleRangePreset) async throws(ChartError) {
        try await controller.perform(.showPreset(preset))
    }

    /// Scrolls by a number of bars; positive moves toward newer bars.
    public func scroll(by bars: Int) async throws(ChartError) {
        try await controller.perform(.scroll(bars: bars))
    }

    /// Scrolls to the newest bar.
    public func scrollToLatest() async throws(ChartError) {
        try await controller.perform(.scrollToLatest)
    }
}
