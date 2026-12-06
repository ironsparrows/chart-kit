import Foundation

/// A horizontal band of the chart: the price pane or a study pane.
public struct Pane: Identifiable, Hashable, Sendable {
    /// Identifies a pane.
    public struct ID: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral {
        /// The engine's identifier.
        public let rawValue: String

        /// Wraps the engine's identifier.
        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// Creates an identifier from a string literal.
        public init(stringLiteral value: String) {
            rawValue = value
        }

        /// The pane that holds the price series.
        public static let price: ID = "price"
    }

    /// What a pane holds.
    public struct Kind: Hashable, Sendable {
        private let rawValue: String

        private init(_ rawValue: String) {
            self.rawValue = rawValue
        }

        /// The pane with the price series.
        public static let price = Kind("price")
        /// A pane that holds indicators.
        public static let study = Kind("study")
    }

    /// The pane's identifier.
    public let id: ID
    /// What the pane holds.
    public let kind: Kind
    /// Whether the pane is folded to its header.
    public let isCollapsed: Bool
    /// The pane's share of the chart height, relative to the other panes.
    public let heightWeight: Double
    /// The indicators drawn in this pane.
    public let indicators: [Indicator.ID]
}

/// Which way `ChartPanes.move(_:_:)` shifts a pane.
public enum PaneMoveDirection: Sendable {
    /// Toward the top of the chart.
    case up
    /// Toward the bottom of the chart.
    case down
}

/// Reads and changes the chart's panes. Reached via `ChartController.panes`.
@MainActor
public struct ChartPanes {
    let controller: ChartController

    /// The panes from top to bottom.
    public var all: [Pane] { controller.paneList }

    /// Moves a pane one place up or down.
    public func move(_ id: Pane.ID, _ direction: PaneMoveDirection) async throws(ChartError) {
        try await controller.perform(.movePane(id, direction))
    }

    /// Removes a study pane together with its indicators.
    public func remove(_ id: Pane.ID) async throws(ChartError) {
        try await controller.perform(.removePane(id))
    }

    /// Collapses or expands a pane.
    public func setCollapsed(_ id: Pane.ID, _ isCollapsed: Bool) async throws(ChartError) {
        try await controller.perform(.setPaneCollapsed(id, isCollapsed))
    }

    /// Sets a pane's share of the chart height.
    public func setHeightWeight(_ id: Pane.ID, _ weight: Double) async throws(ChartError) {
        try await controller.perform(.setPaneHeightWeight(id, weight))
    }
}
