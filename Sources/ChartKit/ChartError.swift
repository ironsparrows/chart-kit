public import Foundation

/// A failure the chart reports: loading its web content, the engine, or an unsupported request.
///
/// Its `localizedDescription` is its `message`.
public struct ChartError: LocalizedError, Sendable, Equatable {
    /// What kind of failure this is.
    public let code: Code
    /// A readable description of what went wrong.
    public let message: String

    /// Creates an error of `code` described by `message`.
    ///
    /// ChartKit's methods throw `ChartError` alone, so a test double standing in for them builds its errors with
    /// this.
    public init(code: Code, message: String) {
        self.code = code
        self.message = message
    }

    /// The error's `message`.
    public var errorDescription: String? { message }

    /// The kind of a `ChartError`. New kinds can be added without breaking `switch` statements.
    public struct Code: Hashable, Sendable {
        private let rawValue: String

        private init(_ rawValue: String) {
            self.rawValue = rawValue
        }

        /// The chart's web content failed to load.
        public static let webContentFailed = Code("webContentFailed")
        /// The charting engine reported a failure.
        public static let engine = Code("engine")
        /// The request is not supported.
        public static let unsupported = Code("unsupported")
        /// A saved snapshot cannot be restored by this version.
        public static let incompatibleSnapshot = Code("incompatibleSnapshot")
        /// The chart was used before `start()` finished.
        public static let notStarted = Code("notStarted")
    }
}

/// Where the chart is in loading its data.
public enum ChartPhase: Sendable, Equatable {
    /// The engine is starting.
    case starting
    /// Bars are loading.
    case loading
    /// The current market has loaded. Its chart is empty when the source answered with no bars.
    case ready
    /// The current market has no bars because its source failed or is not one of the chart's data sources;
    /// `ChartController.dataSourceErrors()` reports why.
    case noData
    /// The chart cannot show data.
    case failed(ChartError)
}
