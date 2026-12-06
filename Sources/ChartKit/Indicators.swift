import ChartKitCore
import Foundation

/// A kind of indicator, named by the chart's key. Any key the chart supports can be used.
public struct IndicatorKind: Hashable, Sendable, Codable, RawRepresentable, ExpressibleByStringLiteral {
    /// The chart's indicator key.
    public let rawValue: String

    /// Wraps an indicator key.
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Creates a kind from a string literal.
    public init(stringLiteral value: String) {
        rawValue = value
    }

    public static let volume: IndicatorKind = "volume"
    public static let sma: IndicatorKind = "sma"
    public static let ema: IndicatorKind = "ema"
    public static let movingAverage: IndicatorKind = "moving-average"
    public static let rsi: IndicatorKind = "rsi"
    public static let macd: IndicatorKind = "macd"
    public static let bollingerBands: IndicatorKind = "bollinger-bands"
    public static let vwap: IndicatorKind = "vwap"
    public static let averageTrueRange: IndicatorKind = "average-true-range"
    public static let stochastic: IndicatorKind = "stochastic"
    public static let ichimokuCloud: IndicatorKind = "ichimoku-cloud"
}

/// The value of one indicator input.
public enum IndicatorValue: Hashable, Sendable, Codable {
    case int(Int)
    case double(Double)
    case string(String)
    case bool(Bool)
    case color(ChartColor)
}

/// The price an indicator reads from each bar.
public struct PriceSource: Hashable, Sendable {
    /// The label the chart shows for the source.
    public let rawValue: String

    private init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public static let open = PriceSource("Open")
    public static let high = PriceSource("High")
    public static let low = PriceSource("Low")
    public static let close = PriceSource("Close")
    public static let hl2 = PriceSource("HL2")
    public static let hlc3 = PriceSource("HLC3")
    public static let ohlc4 = PriceSource("OHLC4")
}

/// An indicator to add: its kind and the inputs that differ from the chart's defaults.
public struct IndicatorSpec: Hashable, Sendable {
    public var kind: IndicatorKind
    public var inputs: [String: IndicatorValue]

    /// An indicator of any `kind` with raw `inputs`.
    public static func named(_ kind: IndicatorKind, inputs: [String: IndicatorValue] = [:]) -> Self {
        Self(kind: kind, inputs: inputs)
    }

    /// A simple moving average.
    public static func sma(length: Int = 9, source: PriceSource = .close) -> Self {
        .named(.sma, inputs: ["length": .int(length), "source": .string(source.rawValue)])
    }

    /// An exponential moving average.
    public static func ema(length: Int = 9, source: PriceSource = .close) -> Self {
        .named(.ema, inputs: ["length": .int(length), "source": .string(source.rawValue)])
    }

    /// The relative strength index.
    public static func rsi(length: Int = 14, source: PriceSource = .close) -> Self {
        .named(.rsi, inputs: ["length": .int(length), "source": .string(source.rawValue)])
    }

    /// Moving average convergence divergence.
    public static func macd(fast: Int = 12, slow: Int = 26, signal: Int = 9) -> Self {
        .named(.macd, inputs: ["fast": .int(fast), "slow": .int(slow), "signal": .int(signal)])
    }

    /// Bollinger Bands.
    public static func bollingerBands(length: Int = 20, deviations: Double = 2) -> Self {
        .named(.bollingerBands, inputs: ["length": .int(length), "deviations": .double(deviations)])
    }

    /// Volume-weighted average price.
    public static var vwap: Self { .named(.vwap) }

    /// Traded volume.
    public static var volume: Self { .named(.volume) }
}

/// An indicator on the chart.
public struct Indicator: Identifiable, Hashable, Sendable {
    /// Identifies an indicator.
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
    public let kind: IndicatorKind
    public let title: String
    public let inputs: [String: IndicatorValue]
    /// The inputs the indicator accepts.
    public let schema: [IndicatorInput]
    public let isVisible: Bool
    public let pane: Pane.ID
}

/// One adjustable input of an indicator.
public struct IndicatorInput: Hashable, Sendable {
    /// How an input is edited.
    public struct Kind: Hashable, Sendable {
        private enum Storage: Hashable, Sendable {
            case int, double, string, bool, color
            case choice([String])
        }

        private let storage: Storage

        private init(_ storage: Storage) {
            self.storage = storage
        }

        public static let int = Kind(.int)
        public static let double = Kind(.double)
        public static let string = Kind(.string)
        public static let bool = Kind(.bool)
        public static let color = Kind(.color)

        /// One of `options`.
        public static func choice(_ options: [String]) -> Kind { Kind(.choice(options)) }
    }

    public let key: String
    public let title: String
    public let kind: Kind
    public let defaultValue: IndicatorValue
    public let range: ClosedRange<Double>?
}

/// An indicator the chart offers.
public struct IndicatorDescriptor: Hashable, Sendable {
    public let kind: IndicatorKind
    public let title: String
    /// Whether the chart can hold several of this indicator.
    public let allowsMultiple: Bool
    public let isBeta: Bool
}

/// Where an indicator is drawn.
public enum IndicatorPlacement: Hashable, Sendable {
    /// In an existing pane.
    case pane(Pane.ID)
    /// In a new pane below the others.
    case newPane
}

/// Reads and changes the chart's indicators. Reached via `ChartController.indicators`.
@MainActor
public struct ChartIndicators {
    let controller: ChartController

    /// The indicators on the chart.
    public var all: [Indicator] { controller.indicatorList }

    /// The indicators the chart offers.
    public func catalog() async throws(ChartError) -> [IndicatorDescriptor] {
        try await controller.expect(.indicatorCatalog) {
            if case .catalog(let catalog) = $0 { catalog } else { nil }
        }
    }

    /// Adds an indicator and returns its id.
    @discardableResult
    public func add(_ spec: IndicatorSpec) async throws(ChartError) -> Indicator.ID {
        try await controller.expect(.addIndicator(spec)) {
            if case .id(let id) = $0 { Indicator.ID(rawValue: id) } else { nil }
        }
    }

    /// Changes the given inputs of an indicator.
    public func update(_ id: Indicator.ID, inputs: [String: IndicatorValue]) async throws(ChartError) {
        try await controller.perform(.updateIndicator(id, inputs))
    }

    /// Shows or hides an indicator.
    public func setVisible(_ id: Indicator.ID, _ isVisible: Bool) async throws(ChartError) {
        try await controller.perform(.setIndicatorVisible(id, isVisible))
    }

    /// Moves an indicator to another pane.
    public func move(_ id: Indicator.ID, to placement: IndicatorPlacement) async throws(ChartError) {
        try await controller.perform(.moveIndicator(id, placement))
    }

    /// Removes an indicator.
    public func remove(_ id: Indicator.ID) async throws(ChartError) {
        try await controller.perform(.removeIndicator(id))
    }
}
