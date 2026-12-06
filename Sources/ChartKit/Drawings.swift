public import Foundation

/// A point on the chart in time and price.
public struct ChartPoint: Hashable, Sendable, Codable {
    /// When the point sits.
    public var time: Date
    /// The price the point sits at.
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

    /// A line through two points.
    public static let trendLine: DrawingTool = "trendline"
    /// A line from a point through another, extending one way.
    public static let ray: DrawingTool = "ray"
    /// A line through two points, extending both ways.
    public static let extendedLine: DrawingTool = "extendedline"
    /// A horizontal line at a price.
    public static let horizontalLine: DrawingTool = "hline"
    /// A vertical line at a time.
    public static let verticalLine: DrawingTool = "vline"
    /// A rectangle between two corners.
    public static let rectangle: DrawingTool = "box"
    /// An ellipse inside two corners.
    public static let ellipse: DrawingTool = "ellipse"
    /// An arrow between two points.
    public static let arrow: DrawingTool = "arrow"
    /// A path through several points.
    public static let polyline: DrawingTool = "polyline"
    /// A hand-drawn stroke.
    public static let freehand: DrawingTool = "freehand"
    /// A text label.
    public static let text: DrawingTool = "text"
    /// A text label with a pointer.
    public static let callout: DrawingTool = "callout"
    /// Fibonacci retracement levels.
    public static let fibRetracement: DrawingTool = "fibretracement"
    /// Fibonacci extension levels.
    public static let fibExtension: DrawingTool = "fibextension"
    /// An entry, stop and target box; the drag direction picks long or short.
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

    /// The drawing's identifier.
    public let id: ID
    /// The tool that made the drawing.
    public let tool: DrawingTool
    /// The pane the drawing sits in.
    public let pane: Pane.ID
    /// The points the drawing passes through.
    public let anchors: [ChartPoint]
    /// Whether the drawing is protected from editing.
    public let isLocked: Bool
    /// Whether the drawing is shown.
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
