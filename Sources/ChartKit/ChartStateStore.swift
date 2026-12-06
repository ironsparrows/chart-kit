public import Foundation

/// Somewhere a chart keeps its snapshot between launches.
public nonisolated protocol ChartStateStore: Sendable {
    /// Returns the saved snapshot, or `nil` when nothing is saved.
    func load() async throws -> ChartSnapshot?
    /// Replaces the saved snapshot.
    func save(_ snapshot: ChartSnapshot) async throws
}

extension ChartStateStore where Self == FileChartStateStore {
    /// A store that keeps the snapshot in the file at `url`.
    public static func file(at url: URL) -> Self {
        FileChartStateStore(url: url)
    }
}

extension ChartStateStore where Self == UserDefaultsChartStateStore {
    /// A store that keeps the snapshot in user defaults under `key`.
    public static func userDefaults(key: String, suiteName: String? = nil) -> Self {
        UserDefaultsChartStateStore(key: key, suiteName: suiteName)
    }
}
