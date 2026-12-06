public import Foundation

/// Keeps a chart's snapshot in a JSON file.
public nonisolated struct FileChartStateStore: ChartStateStore {
    private let url: URL

    /// Creates a store for the file at `url`. Saving creates its folder.
    public init(url: URL) {
        self.url = url
    }

    /// Reads the file, or returns `nil` when it does not exist.
    public func load() async throws -> ChartSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(ChartSnapshot.self, from: Data(contentsOf: url))
    }

    /// Writes the snapshot atomically.
    public func save(_ snapshot: ChartSnapshot) async throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }
}
