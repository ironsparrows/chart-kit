import ChartKit
import Foundation
import Testing

@testable import ChartKit

extension ChartControllerTests {
    @Suite("State") @MainActor struct State {
        static let saved = ChartSnapshot(
            engine: "vela", engineVersion: "0.11.1", document: .object(["workspace": .string("w")]))

        @Test func `a saved snapshot reaches the engine before it starts`() async {
            let store = InMemoryStateStore(stored: Self.saved)
            let (controller, engine) = await ChartControllerTests.started(
                configuration: ChartConfiguration(stateStore: store))
            #expect(engine.setup?.snapshot == Self.saved)
            #expect(controller.restoredFromStore)
        }

        @Test func `no store means no snapshot`() async {
            let (controller, engine) = await ChartControllerTests.started()
            #expect(engine.setup?.snapshot == nil)
            #expect(!controller.restoredFromStore)
        }

        @Test func `initial indicators are added only without saved state`() async {
            let configuration = { (store: InMemoryStateStore) in
                ChartConfiguration(initialIndicators: [.rsi(length: 14)], stateStore: store)
            }
            let (freshController, fresh) = await ChartControllerTests.started(
                configuration: configuration(InMemoryStateStore()), clearing: false)
            fresh.emit(.ready)
            fresh.emit(.ready)
            await fresh.settle()
            #expect(fresh.commands == [.addIndicator(.rsi(length: 14))])
            withExtendedLifetime(freshController) {}

            let (restoredController, restored) = await ChartControllerTests.started(
                configuration: configuration(InMemoryStateStore(stored: Self.saved)), clearing: false)
            restored.emit(.ready)
            await restored.settle()
            #expect(restored.commands.isEmpty)
            withExtendedLifetime(restoredController) {}
        }

        @Test func `state changes are saved once after a burst`() async throws {
            let store = InMemoryStateStore()
            let (controller, engine) = await ChartControllerTests.started(
                configuration: ChartConfiguration(stateStore: store))
            controller.saveDelay = .milliseconds(20)
            engine.replies = []
            for _ in 0..<5 { engine.emit(.stateChanged) }
            await engine.settle()
            try await until { engine.commands.contains(.snapshot) }
            let deadline = ContinuousClock.now + .seconds(5)
            while await store.saves.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            // Long enough for a second save, had the burst scheduled one.
            try await Task.sleep(for: .milliseconds(100))
            await engine.settle()
            #expect(engine.commands.filter { $0 == .snapshot }.count == 1)
            #expect(await store.saves.count == 1)
        }

        @Test func `a snapshot from another engine is refused`() async {
            let (controller, engine) = await ChartControllerTests.started()
            let other = ChartSnapshot(engine: "other", engineVersion: "1", document: .null)
            await #expect(throws: ChartError.self) { try await controller.restore(other) }
            await #expect { try await controller.restore(other) } throws: {
                ($0 as? ChartError)?.code == .incompatibleSnapshot
            }
            #expect(engine.commands.isEmpty)
        }

        @Test func `a snapshot from a newer format is refused`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            let json = #"{"format":99,"engine":"vela","engineVersion":"1","document":null}"#
            let newer = try JSONDecoder().decode(ChartSnapshot.self, from: Data(json.utf8))
            await #expect { try await controller.restore(newer) } throws: {
                ($0 as? ChartError)?.code == .incompatibleSnapshot
            }
            #expect(engine.commands.isEmpty)
        }

        @Test func `restore sends the snapshot to the engine`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            try await controller.restore(Self.saved)
            #expect(engine.commands == [.restore(Self.saved)])
        }

        @Test func `snapshot returns the engine's snapshot`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            engine.replies = [.snapshot(Self.saved)]
            #expect(try await controller.snapshot() == Self.saved)
        }

        @Test func `a failing store still starts the chart`() async {
            struct Boom: Error {}
            let store = InMemoryStateStore(loadError: Boom())
            let (controller, engine) = await ChartControllerTests.started(
                configuration: ChartConfiguration(stateStore: store))
            #expect(engine.setup?.snapshot == nil)
            #expect(!controller.restoredFromStore)
            #expect(controller.phase == .starting)
            #expect(engine.startCount == 1)
        }

        @Test func `an incompatible stored snapshot starts with no snapshot`() async {
            let other = ChartSnapshot(engine: "other", engineVersion: "1", document: .null)
            let (controller, engine) = await ChartControllerTests.started(
                configuration: ChartConfiguration(stateStore: InMemoryStateStore(stored: other)))
            #expect(engine.setup?.snapshot == nil)
            #expect(!controller.restoredFromStore)
            #expect(engine.startCount == 1)
        }

        @Test func `reload restarts the engine from a fresh snapshot`() async {
            let store = InMemoryStateStore(stored: Self.saved)
            let (controller, engine) = await ChartControllerTests.started(
                configuration: ChartConfiguration(stateStore: store))
            let fresh = ChartSnapshot(engine: "vela", engineVersion: "1", document: .string("fresh"))
            engine.snapshotReply = fresh
            await controller.reload()
            #expect(engine.stopCount == 1)
            #expect(engine.startCount == 2)
            #expect(engine.setup?.snapshot == fresh)
        }

        @Test func `reload without a store restarts from the engine's snapshot`() async {
            let (controller, engine) = await ChartControllerTests.started()
            engine.snapshotReply = Self.saved
            await controller.reload()
            #expect(engine.setup?.snapshot == Self.saved)
        }

        @Test func `reload falls back to the snapshot saved by the last burst`() async throws {
            let (controller, engine) = await ChartControllerTests.started()
            controller.saveDelay = .milliseconds(10)
            engine.snapshotReply = Self.saved
            engine.emit(.stateChanged)
            await engine.settle()
            try await until { engine.commands.contains(.snapshot) }
            await engine.settle()
            try await Task.sleep(for: .milliseconds(50))
            engine.performError = ChartError(code: .engine, message: "busy")
            await controller.reload()
            #expect(engine.setup?.snapshot == Self.saved)
        }

        @Test func `commands and events flow after a reload`() async {
            let (controller, engine) = await ChartControllerTests.started()
            await controller.reload()
            engine.clearCommands()
            controller.seriesStyle = .line
            engine.emit(.loading)
            await engine.settle()
            #expect(engine.commands == [.setSeriesStyle(.line)])
            #expect(controller.phase == .loading)
        }

        @Test func `a reload while the chart is starting does nothing`() async {
            let engine = RecordingEngine()
            engine.holdsStart = true
            let controller = ChartController(
                engine: engine, symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            engine.controller = controller
            let starting = Task { await controller.start() }
            while engine.startCount == 0 { await Task.yield() }
            await controller.reload()
            #expect(engine.startCount == 1)
            #expect(engine.stopCount == 0)
            engine.releaseStart()
            await starting.value
        }
    }
}
