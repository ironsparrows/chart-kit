public import Foundation

/// The point the crosshair rests on.
public struct Crosshair: Sendable, Equatable {
    /// The time under the crosshair.
    public let time: Date
    /// The price under the crosshair.
    public let price: Double
    /// The pane the crosshair is in.
    public let pane: Pane.ID?
    /// The bar at `time`, when there is one.
    public let bar: Bar?
    /// Each series' value at `time`, keyed by the series identifier.
    public let values: [String: Double]

    /// Creates a crosshair reading.
    public init(
        time: Date, price: Double, pane: Pane.ID? = nil, bar: Bar? = nil, values: [String: Double] = [:]
    ) {
        self.time = time
        self.price = price
        self.pane = pane
        self.bar = bar
        self.values = values
    }
}

/// A tap on the chart.
public struct ChartTap: Sendable, Equatable {
    /// The time under the tap, when it landed on the plot.
    public let time: Date?
    /// The price under the tap, when it landed on the plot.
    public let price: Double?
    /// The pane that was tapped.
    public let pane: Pane.ID?

    /// Creates a tap.
    public init(time: Date? = nil, price: Double? = nil, pane: Pane.ID? = nil) {
        self.time = time
        self.price = price
        self.pane = pane
    }
}

/// A data source that failed to deliver, or a symbol whose source is not one of the chart's data sources.
public struct DataSourceFailure: Sendable {
    /// The name of the failing source, or the source the symbol names.
    public let source: String
    /// The symbol being loaded.
    public let symbol: Symbol
    /// The timeframe being loaded.
    public let timeframe: Timeframe
    /// What the source threw, or an error saying the chart has no data source by that name.
    public let error: any Error
    /// The error's `localizedDescription`.
    public var message: String { error.localizedDescription }

    /// Creates a failure report.
    public init(source: String, symbol: Symbol, timeframe: Timeframe, error: any Error) {
        self.source = source
        self.symbol = symbol
        self.timeframe = timeframe
        self.error = error
    }
}
