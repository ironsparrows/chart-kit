import Foundation
import Testing

@testable import ChartKit

@Suite("File chart state store")
struct FileChartStateStoreTests {
    static let snapshot = ChartSnapshot(
        engine: "vela", engineVersion: "0.11.1", document: .object(["k": .number(1)]))

    @Test func `it saves, creating the folder, and loads back`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileChartStateStore(url: folder.appending(path: "nested/state.json"))
        try await store.save(Self.snapshot)
        #expect(try await store.load() == Self.snapshot)
    }

    @Test func `a backup copies the file beside it and survives the next save`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "chart.json")
        let store = FileChartStateStore(url: url)
        try await store.save(Self.snapshot)

        try await store.backUp()
        try await store.save(ChartSnapshot(engine: "vela", engineVersion: "0.11.1", document: .null))
        let backup = try JSONDecoder().decode(
            ChartSnapshot.self, from: Data(contentsOf: folder.appending(path: "chart.json.bak")))
        #expect(backup == Self.snapshot)
    }

    @Test func `backing up a missing file does nothing`() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try await FileChartStateStore(url: url).backUp()
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("bak").path(percentEncoded: false)))
    }

    @Test func `a missing file loads as nil`() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        #expect(try await FileChartStateStore(url: url).load() == nil)
    }

    @Test func `the file factory builds a file store`() {
        let store: some ChartStateStore = .file(at: URL(filePath: "/tmp/x.json"))
        #expect(store is FileChartStateStore)
    }
}
