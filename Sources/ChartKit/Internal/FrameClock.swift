import Foundation
import QuartzCore

/// Calls back on the next screen frame, so work that arrives faster than the screen refreshes runs once per frame.
@MainActor
protocol FrameClock: AnyObject {
    /// Runs `action` once, on the next frame. Actions requested before a frame run in that frame, in order.
    func onNextFrame(_ action: @escaping () -> Void)
}

/// The screen's frames: a `CADisplayLink` on iOS and a 16 ms timer on macOS. Neither runs while no action waits.
@MainActor
final class ScreenFrameClock: FrameClock {
    private var actions: [() -> Void] = []

    #if canImport(UIKit)
    private var link: CADisplayLink?

    isolated deinit {
        link?.invalidate()
    }

    func onNextFrame(_ action: @escaping () -> Void) {
        actions.append(action)
        if link == nil {
            let link = CADisplayLink(target: FrameTarget(self), selector: #selector(FrameTarget.frame))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.isPaused = false
    }

    fileprivate func frame() {
        link?.isPaused = true
        runActions()
    }
    #else
    private var timer: Task<Void, Never>?

    isolated deinit {
        timer?.cancel()
    }

    func onNextFrame(_ action: @escaping () -> Void) {
        actions.append(action)
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            self?.timer = nil
            self?.runActions()
        }
    }
    #endif

    private func runActions() {
        let due = actions
        actions = []
        for action in due { action() }
    }
}

#if canImport(UIKit)
/// Receives a display link's frames without the link keeping the clock alive.
@MainActor
private final class FrameTarget: NSObject {
    private weak var clock: ScreenFrameClock?

    init(_ clock: ScreenFrameClock) {
        self.clock = clock
    }

    @objc func frame() {
        clock?.frame()
    }
}
#endif
