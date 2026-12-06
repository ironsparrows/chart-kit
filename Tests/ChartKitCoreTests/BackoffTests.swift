import Testing

@testable import ChartKitCore

@Suite
struct BackoffTests {
    @Test(arguments: [(0, 1), (1, 2), (2, 4), (3, 8), (4, 16), (5, 30), (12, 30)])
    func `delays double from one second and cap at thirty`(attempt: Int, seconds: Int) {
        #expect(Backoff.standard.delay(forAttempt: attempt) == .seconds(seconds))
    }

    @Test
    func `wait sleeps for the delay through the injected sleep`() async throws {
        let slept = Slept()
        let backoff = Backoff { await slept.record($0) }
        try await backoff.wait(forAttempt: 2)
        #expect(await slept.durations == [.seconds(4)])
    }
}

private actor Slept {
    var durations: [Duration] = []
    func record(_ duration: Duration) { durations.append(duration) }
}
