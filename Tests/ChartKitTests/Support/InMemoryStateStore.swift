import ChartKit

@testable import ChartKit

/// A state store that keeps its snapshot in memory and records every save.
actor InMemoryStateStore: ChartStateStore {
    private(set) var stored: ChartSnapshot?
    private(set) var saves: [ChartSnapshot] = []
    private let loadError: (any Error)?

    init(stored: ChartSnapshot? = nil, loadError: (any Error)? = nil) {
        self.stored = stored
        self.loadError = loadError
    }

    func load() async throws -> ChartSnapshot? {
        if let loadError { throw loadError }
        return stored
    }

    func save(_ snapshot: ChartSnapshot) async throws {
        saves.append(snapshot)
        stored = snapshot
    }
}
