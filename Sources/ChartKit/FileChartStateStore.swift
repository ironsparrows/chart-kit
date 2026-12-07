public import Foundation

/// Keeps a chart's snapshot in a JSON file.
public struct FileChartStateStore: ChartStateStore {
    private let url: URL

    /// Creates a store for the file at `url`. Saving creates its folder.
    public init(url: URL) {
        self.url = url
    }

    /// Reads the file, or returns `nil` when it does not exist. Reads and decodes off the caller's actor.
    @concurrent public func load() async throws -> ChartSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(ChartSnapshot.self, from: Data(contentsOf: url))
    }

    /// Writes the snapshot atomically. Encodes and writes off the caller's actor.
    @concurrent public func save(_ snapshot: ChartSnapshot) async throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    /// Copies the file to the same path with `.bak` appended, such as `main.json.bak`, replacing an earlier copy.
    /// Does nothing when the file does not exist. Copies off the caller's actor.
    @concurrent public func backUp() async throws {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try Data(contentsOf: url).write(to: url.appendingPathExtension("bak"), options: .atomic)
    }
}
