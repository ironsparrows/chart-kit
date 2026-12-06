import ChartKit

@testable import ChartKit

/// A state store that keeps its snapshot in memory and records every save and backup.
actor InMemoryStateStore: ChartStateStore {
    /// A call that changes the store.
    enum Call: Equatable {
        case save, backUp
    }

    private(set) var stored: ChartSnapshot?
    private(set) var saves: [ChartSnapshot] = []
    /// The snapshot the latest backup copied.
    private(set) var backup: ChartSnapshot?
    /// The saves and backups, in order.
    private(set) var calls: [Call] = []
    private let loadError: (any Error)?
    private let backUpError: (any Error)?

    init(stored: ChartSnapshot? = nil, loadError: (any Error)? = nil, backUpError: (any Error)? = nil) {
        self.stored = stored
        self.loadError = loadError
        self.backUpError = backUpError
    }

    func load() async throws -> ChartSnapshot? {
        if let loadError { throw loadError }
        return stored
    }

    func save(_ snapshot: ChartSnapshot) async throws {
        calls.append(.save)
        saves.append(snapshot)
        stored = snapshot
    }

    func backUp() async throws {
        calls.append(.backUp)
        if let backUpError { throw backUpError }
        backup = stored
    }
}
