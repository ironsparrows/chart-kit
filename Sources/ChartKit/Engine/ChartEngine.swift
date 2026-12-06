import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
typealias PlatformView = UIView
#elseif canImport(AppKit)
import AppKit
typealias PlatformView = NSView
#endif

/// The charting backend the controller drives: it draws, takes commands and reports events.
@MainActor
protocol ChartEngine: AnyObject {
    /// The engine's name, written into every snapshot it produces.
    var name: String { get }
    /// The view that shows the chart.
    var platformView: PlatformView { get }
    /// Everything the chart reports, in order.
    ///
    /// One stream serves the engine's whole life, across `stop` and a later `start`: the controller reads it once
    /// and stops only when it is released.
    var events: AsyncStream<EngineEvent> { get }
    /// Loads the chart and shows `setup`, and returns whether it restored `setup.snapshot`: `false` without one, or
    /// when the chart could not apply it and started without it.
    @discardableResult
    func start(_ setup: EngineSetup) async throws(ChartError) -> Bool
    /// Tears the chart down.
    func stop()
    /// Runs one command and returns its reply.
    func perform(_ command: EngineCommand) async throws(ChartError) -> EngineReply
}

/// Everything an engine needs to show the first frame.
struct EngineSetup: Sendable {
    var sources: [any MarketDataSource]
    var symbol: Symbol
    var timeframe: Timeframe
    var seriesStyle: SeriesStyle
    var theme: ChartTheme.Resolved
    var configuration: ChartConfiguration
    /// Saved state to restore while loading, if any.
    var snapshot: ChartSnapshot?
}

/// A request from the controller to the engine.
enum EngineCommand: Sendable, Equatable {
    case setMarket(Symbol, Timeframe, force: Bool)
    case setSeriesStyle(SeriesStyle)
    case setTheme(ChartTheme.Resolved)
    case indicatorCatalog
    case addIndicator(IndicatorSpec)
    case updateIndicator(Indicator.ID, [String: IndicatorValue])
    case setIndicatorVisible(Indicator.ID, Bool)
    case moveIndicator(Indicator.ID, IndicatorPlacement)
    case removeIndicator(Indicator.ID)
    case beginDrawing(DrawingTool)
    case cancelDrawing
    case addDrawing(DrawingTool, [ChartPoint], Pane.ID)
    case moveDrawing(Drawing.ID, [ChartPoint])
    case setDrawingLocked(Drawing.ID, Bool)
    case setDrawingVisible(Drawing.ID, Bool)
    case removeDrawing(Drawing.ID)
    case removeAllDrawings
    case undoDrawing
    case redoDrawing
    case movePane(Pane.ID, PaneMoveDirection)
    case removePane(Pane.ID)
    case setPaneCollapsed(Pane.ID, Bool)
    case setPaneHeightWeight(Pane.ID, Double)
    case showRange(DateInterval)
    case showPreset(VisibleRangePreset)
    case scroll(bars: Int)
    case scrollToLatest
    case snapshot
    case restore(ChartSnapshot)
    case screenshot
}

/// An engine's answer to a command.
enum EngineReply: Sendable, Equatable {
    case none
    case id(String)
    case catalog([IndicatorDescriptor])
    case snapshot(ChartSnapshot)
    case image(CGImage)
}

/// Something the engine reports to the controller.
enum EngineEvent: Sendable {
    /// The chart finished its start; it can follow the end of the load it waited for.
    case ready
    case loading
    /// A load ended with bars, or with none while its source reported no failure.
    case loaded
    /// A load ended without bars because its source failed or is not one of the chart's sources.
    case noData
    case failed(ChartError)
    case marketChanged(Symbol, Timeframe)
    case seriesStyleChanged(SeriesStyle)
    case stateChanged
    case share(ChartShareItem)
    case indicatorsChanged([Indicator])
    case drawingsChanged([Drawing])
    case drawingToolChanged(DrawingTool?)
    case panesChanged([Pane])
    case visibleRangeChanged(DateInterval?)
    case crosshair(Crosshair?)
    case tap(ChartTap)
    case dataSourceFailed(DataSourceFailure)
}
