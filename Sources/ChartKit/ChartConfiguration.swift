public import CoreGraphics
public import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// An image the chart hands to the host to share.
public struct ChartShareItem: Sendable {
    /// The image to share.
    public let image: CGImage
    /// A file name without extension to offer with the image.
    public let suggestedName: String

    /// Creates a share item.
    public init(image: CGImage, suggestedName: String) {
        self.image = image
        self.suggestedName = suggestedName
    }
}

/// Options for a chart that stay fixed while it runs.
public struct ChartConfiguration: Sendable {
    /// How the chart arranges its controls.
    public var layoutMode: LayoutMode
    /// The timeframes the chart offers.
    public var timeframes: [Timeframe]
    /// The locale used for labels.
    public var locale: Locale
    /// The time zone of the time axis.
    public var timeZone: TimeZone
    /// Indicators added the first time the chart is ready without saved state.
    public var initialIndicators: [IndicatorSpec]
    /// Where the chart keeps its state between launches. Defaults to nowhere.
    public var stateStore: (any ChartStateStore)?
    /// Called when the user follows a link in the chart. Defaults to opening it with the system.
    public var openURL: @MainActor @Sendable (URL) -> Void
    /// Called when the user shares a chart image. Defaults to the share sheet on iOS and a save panel on macOS.
    public var share: @MainActor @Sendable (ChartShareItem) -> Void

    /// Creates a configuration; every option has a default.
    public init(
        layoutMode: LayoutMode = .automatic,
        timeframes: [Timeframe] = [
            .oneMinute, .fiveMinutes, .fifteenMinutes, .thirtyMinutes, .oneHour, .fourHours, .oneDay, .oneWeek, .oneMonth,
        ],
        locale: Locale = .current,
        timeZone: TimeZone = .current,
        initialIndicators: [IndicatorSpec] = [],
        stateStore: (any ChartStateStore)? = nil,
        openURL: (@MainActor @Sendable (URL) -> Void)? = nil,
        share: (@MainActor @Sendable (ChartShareItem) -> Void)? = nil
    ) {
        self.layoutMode = layoutMode
        self.timeframes = timeframes
        self.locale = locale
        self.timeZone = timeZone
        self.initialIndicators = initialIndicators
        self.stateStore = stateStore
        self.openURL = openURL ?? { Self.openWithSystem($0) }
        self.share = share ?? { ChartShare.present($0) }
    }

    /// How the chart arranges its controls. New modes can be added without breaking `switch` statements.
    public struct LayoutMode: Hashable, Sendable {
        /// Every mode there is, so an engine can map each one in an exhaustive `switch`.
        enum Name: Sendable {
            case automatic, compact, regular
        }

        let name: Name

        private init(_ name: Name) {
            self.name = name
        }

        /// Choose from the available width.
        public static let automatic = LayoutMode(.automatic)
        /// Always use the compact arrangement.
        public static let compact = LayoutMode(.compact)
        /// Always use the regular arrangement.
        public static let regular = LayoutMode(.regular)
    }

    @MainActor
    private static func openWithSystem(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
    }
}
