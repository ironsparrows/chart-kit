import ChartKitCore
import Foundation
#if canImport(UIKit)
import UIKit
typealias PlatformView = UIView
#elseif canImport(AppKit)
import AppKit
typealias PlatformView = NSView
#endif

/// The charting backend the controller drives: it draws, takes commands and reports events.
protocol ChartEngine: AnyObject {
    /// The view that shows the chart.
    var platformView: PlatformView { get }
    /// Everything the chart reports, in order.
    var events: AsyncStream<EngineEvent> { get }
    /// Loads the chart and shows `setup`.
    func start(_ setup: EngineSetup) async throws(ChartError)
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
}

/// A request from the controller to the engine.
enum EngineCommand: Sendable, Equatable {
    case setMarket(Symbol, Timeframe, force: Bool)
    case setSeriesStyle(SeriesStyle)
    case setTheme(ChartTheme.Resolved)
}

/// An engine's answer to a command.
enum EngineReply: Sendable, Equatable {
    case none
}

/// Something the engine reports to the controller.
enum EngineEvent: Sendable {
    case ready
    case loading
    case loaded(barCount: Int)
    case noData
    case failed(ChartError)
    case marketChanged(Symbol, Timeframe)
    case seriesStyleChanged(SeriesStyle)
    case stateChanged
    case share(ChartShareItem)
}
