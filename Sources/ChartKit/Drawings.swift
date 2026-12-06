public import Foundation

/// A point on the chart in time and price.
public struct ChartPoint: Hashable, Sendable, Codable {
    public var time: Date
    public var price: Double

    /// Creates a point at `time` and `price`.
    public init(time: Date, price: Double) {
        self.time = time
        self.price = price
    }
}

/// A kind of drawing, named by the chart's tool key. Any key the chart supports can be used.
public struct DrawingTool: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral {
    /// The chart's tool key.
    public let rawValue: String

    /// Wraps a tool key.
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Creates a tool from a string literal.
    public init(stringLiteral value: String) {
        rawValue = value
    }

    public static let trendLine: DrawingTool = "trendline"
    public static let ray: DrawingTool = "ray"
    public static let extendedLine: DrawingTool = "extendedline"
    public static let horizontalLine: DrawingTool = "hline"
    public static let verticalLine: DrawingTool = "vline"
    public static let rectangle: DrawingTool = "box"
    public static let ellipse: DrawingTool = "ellipse"
    public static let arrow: DrawingTool = "arrow"
    public static let polyline: DrawingTool = "polyline"
    public static let freehand: DrawingTool = "freehand"
    public static let text: DrawingTool = "text"
    public static let callout: DrawingTool = "callout"
    public static let fibRetracement: DrawingTool = "fibretracement"
    public static let fibExtension: DrawingTool = "fibextension"
    public static let position: DrawingTool = "position"
}

/// A drawing on the chart.
public struct Drawing: Identifiable, Hashable, Sendable {
    /// Identifies a drawing.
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
    }

    public let id: ID
    public let tool: DrawingTool
    public let pane: Pane.ID
    public let anchors: [ChartPoint]
    public let isLocked: Bool
    public let isVisible: Bool
}

/// Reads and changes the chart's drawings. Reached via `ChartController.drawings`.
@MainActor
public struct ChartDrawings {
    let controller: ChartController

    /// The drawings on the chart.
    public var all: [Drawing] { controller.drawingList }

    /// The tool waiting for the user to draw with it, if any.
    public var activeTool: DrawingTool? { controller.activeDrawingTool }

    /// Arms `tool` so the user's next gestures draw with it.
    public func begin(_ tool: DrawingTool) async throws(ChartError) {
        try await controller.perform(.beginDrawing(tool))
    }

    /// Disarms the active tool.
    public func cancel() async throws(ChartError) {
        try await controller.perform(.cancelDrawing)
    }

    /// Adds a drawing of `tool` through `anchors` and returns its id.
    @discardableResult
    public func add(
        _ tool: DrawingTool, at anchors: [ChartPoint], in pane: Pane.ID = .price
    ) async throws(ChartError) -> Drawing.ID {
        try await controller.expect(.addDrawing(tool, anchors, pane)) {
            if case .id(let id) = $0 { Drawing.ID(rawValue: id) } else { nil }
        }
    }

    /// Moves a drawing's anchors.
    public func move(_ id: Drawing.ID, to anchors: [ChartPoint]) async throws(ChartError) {
        try await controller.perform(.moveDrawing(id, anchors))
    }

    /// Locks or unlocks a drawing against editing.
    public func setLocked(_ id: Drawing.ID, _ isLocked: Bool) async throws(ChartError) {
        try await controller.perform(.setDrawingLocked(id, isLocked))
    }

    /// Shows or hides a drawing.
    public func setVisible(_ id: Drawing.ID, _ isVisible: Bool) async throws(ChartError) {
        try await controller.perform(.setDrawingVisible(id, isVisible))
    }

    /// Removes a drawing.
    public func remove(_ id: Drawing.ID) async throws(ChartError) {
        try await controller.perform(.removeDrawing(id))
    }

    /// Removes every drawing.
    public func removeAll() async throws(ChartError) {
        try await controller.perform(.removeAllDrawings)
    }

    /// Undoes the last drawing change.
    public func undo() async throws(ChartError) {
        try await controller.perform(.undoDrawing)
    }

    /// Redoes the last undone drawing change.
    public func redo() async throws(ChartError) {
        try await controller.perform(.redoDrawing)
    }
}
