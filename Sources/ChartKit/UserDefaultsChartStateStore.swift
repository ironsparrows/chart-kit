import Foundation

/// Keeps a chart's snapshot in user defaults.
public nonisolated struct UserDefaultsChartStateStore: ChartStateStore {
    private let key: String
    private let suiteName: String?

    /// Creates a store that uses `key` in the suite named `suiteName`, or the standard defaults.
    public init(key: String, suiteName: String? = nil) {
        self.key = key
        self.suiteName = suiteName
    }

    /// Reads the saved snapshot, or returns `nil` when the key is unset.
    public func load() async throws -> ChartSnapshot? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try JSONDecoder().decode(ChartSnapshot.self, from: data)
    }

    /// Writes the snapshot under the key.
    public func save(_ snapshot: ChartSnapshot) async throws {
        defaults.set(try JSONEncoder().encode(snapshot), forKey: key)
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
}
