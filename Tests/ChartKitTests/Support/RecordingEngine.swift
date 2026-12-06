import ChartKit
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@testable import ChartKit

/// An engine that records what it is given and replays scripted events and replies.
@MainActor
final class RecordingEngine: ChartEngine {
    var name = "vela"
    private(set) var startCount = 0
    private(set) var stopCount = 0
    let platformView = PlatformView()
    let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation

    private(set) var commands: [EngineCommand] = []
    private(set) var setup: EngineSetup?
    var replies: [EngineReply] = []
    /// What a `.snapshot` command returns when no scripted reply is queued.
    var snapshotReply = ChartSnapshot(engine: "vela", engineVersion: "test", document: .null)
    var startError: ChartError?
    /// Whether `start` reports that it restored the snapshot it was given.
    var restoresSnapshot = true
    /// While true, `start` suspends until `releaseStart()`.
    var holdsStart = false
    private var startGate: CheckedContinuation<Void, Never>?
    var performError: ChartError?
    weak var controller: ChartController?
    private var emitted = 0
    /// While true, `perform` records its command and then waits for `release()`.
    var isHolding = false
    private var held: CheckedContinuation<Void, Never>?

    init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    func start(_ setup: EngineSetup) async throws(ChartError) -> Bool {
        self.setup = setup
        startCount += 1
        if holdsStart { await withCheckedContinuation { startGate = $0 } }
        if let startError { throw startError }
        return setup.snapshot != nil && restoresSnapshot
    }

    func releaseStart() {
        holdsStart = false
        startGate?.resume()
        startGate = nil
    }

    func stop() { stopCount += 1 }

    func perform(_ command: EngineCommand) async throws(ChartError) -> EngineReply {
        commands.append(command)
        if isHolding { await withCheckedContinuation { held = $0 } }
        if let performError { throw performError }
        if replies.isEmpty { return command == .snapshot ? .snapshot(snapshotReply) : .none }
        return replies.removeFirst()
    }

    func emit(_ event: EngineEvent) {
        emitted += 1
        continuation.yield(event)
    }

    /// Lets a held command finish and stops holding.
    func release() {
        isHolding = false
        held?.resume()
        held = nil
    }

    func clearCommands() {
        commands.removeAll()
    }

    /// Waits until the controller has handled every emitted event and run every queued command.
    func settle() async {
        while let controller, controller.handledEvents < emitted || controller.pendingCommands > 0 {
            await Task.yield()
        }
    }
}

extension EngineEvent: Equatable {
    static func == (lhs: EngineEvent, rhs: EngineEvent) -> Bool {
        switch (lhs, rhs) {
        case (.ready, .ready), (.loading, .loading), (.loaded, .loaded), (.noData, .noData),
            (.stateChanged, .stateChanged):
            true
        case (.failed(let a), .failed(let b)): a == b
        case (.marketChanged(let s1, let t1), .marketChanged(let s2, let t2)): s1 == s2 && t1 == t2
        case (.seriesStyleChanged(let a), .seriesStyleChanged(let b)): a == b
        default: false
        }
    }
}
