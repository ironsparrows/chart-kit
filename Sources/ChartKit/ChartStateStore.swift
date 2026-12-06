public import Foundation

/// Somewhere a chart keeps its snapshot between launches.
public protocol ChartStateStore: Sendable {
    /// Returns the saved snapshot, or `nil` when nothing is saved.
    func load() async throws -> ChartSnapshot?
    /// Replaces the saved snapshot.
    func save(_ snapshot: ChartSnapshot) async throws
    /// Keeps a copy of the saved snapshot where later saves leave it alone, replacing an earlier copy. Does nothing
    /// when nothing is saved.
    ///
    /// A chart that cannot restore the saved snapshot, such as one an older engine version wrote, starts fresh. It
    /// calls this before its first save replaces that snapshot, and saves nothing when the call throws, so the
    /// snapshot stays recoverable.
    func backUp() async throws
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
