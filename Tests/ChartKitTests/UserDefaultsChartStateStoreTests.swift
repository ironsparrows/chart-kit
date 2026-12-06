import Foundation
import Testing

@testable import ChartKit

@Suite("User defaults chart state store")
struct UserDefaultsChartStateStoreTests {
    @Test func `it saves and loads through a suite`() async throws {
        let suite = "chartkit.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsChartStateStore(key: "state", suiteName: suite)
        #expect(try await store.load() == nil)
        let snapshot = ChartSnapshot(engine: "vela", engineVersion: "1", document: .string("s"))
        try await store.save(snapshot)
        #expect(try await store.load() == snapshot)
    }

    @Test func `a backup copies the data to the key with bak appended`() async throws {
        let suite = "chartkit.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsChartStateStore(key: "state", suiteName: suite)
        try await store.backUp()
        #expect(UserDefaults(suiteName: suite)?.data(forKey: "state.bak") == nil)

        let snapshot = ChartSnapshot(engine: "vela", engineVersion: "1", document: .string("s"))
        try await store.save(snapshot)
        try await store.backUp()
        try await store.save(ChartSnapshot(engine: "vela", engineVersion: "1", document: .null))
        let data = try #require(UserDefaults(suiteName: suite)?.data(forKey: "state.bak"))
        #expect(try JSONDecoder().decode(ChartSnapshot.self, from: data) == snapshot)
    }

    @Test func `the user defaults factory builds a user defaults store`() {
        let store: some ChartStateStore = .userDefaults(key: "k")
        #expect(store is UserDefaultsChartStateStore)
    }
}
