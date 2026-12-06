import Foundation
import Testing

/// Recorded Coinbase payloads under `Fixtures/`.
enum Fixtures {
    static func text(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }
}

extension Tag {
    /// Tests that reach the real exchange.
    @Tag static var live: Self
}

extension ProcessInfo {
    /// Whether `CHARTKIT_LIVE_TESTS=1`.
    static var runsLiveTests: Bool { processInfo.environment["CHARTKIT_LIVE_TESTS"] == "1" }
}
