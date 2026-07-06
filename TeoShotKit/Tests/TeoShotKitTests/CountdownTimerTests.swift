import Foundation
import Testing
@testable import TeoShotKit

@MainActor
struct CountdownTimerTests {
    @Test func countsEverySecondThenFires() async {
        // Instant sleeper that records each requested sleep.
        let recorded = SleepRecorder()
        let timer = CountdownTimer(seconds: 3, sleeper: { await recorded.add($0) })

        var observed: [Int] = [timer.remaining]
        let fired = await timer.run()
        observed.append(timer.remaining)

        #expect(fired)
        #expect(timer.phase == .fired)
        #expect(observed == [3, 0])
        #expect(await recorded.sleeps == [1, 1, 1], "one 1s tick per remaining second")
    }

    @Test func cancelMidCountdownNeverFires() async {
        // Sleeper that parks until cancellation propagates.
        let timer = CountdownTimer(seconds: 5, sleeper: { _ in
            try await Task.sleep(for: .seconds(600))
        })

        let runTask = Task { await timer.run() }
        // Let the run start and park in the first tick.
        await Task.yield()
        while timer.phase != .running { await Task.yield() }

        timer.cancel()
        let fired = await runTask.value

        #expect(!fired)
        #expect(timer.phase == .cancelled)
        #expect(timer.remaining == 5, "cancel during the first tick leaves the count untouched")
    }

    @Test func cancelAfterFiringIsIgnored() async {
        let timer = CountdownTimer(seconds: 1, sleeper: { _ in })
        let fired = await timer.run()
        timer.cancel()
        #expect(fired)
        #expect(timer.phase == .fired, "firing is final; a late Esc must not rewrite history")
    }

    @Test func zeroOrNegativeSecondsStillTickOnce() async {
        let timer = CountdownTimer(seconds: 0, sleeper: { _ in })
        #expect(timer.remaining == 1, "a countdown always shows at least one beat")
        let fired = await timer.run()
        #expect(fired)
    }

    @Test func repeatRunReturnsTheFirstOutcome() async {
        let timer = CountdownTimer(seconds: 2, sleeper: { _ in })
        let first = await timer.run()
        let second = await timer.run()
        #expect(first && second)
        #expect(timer.phase == .fired)
    }
}

private actor SleepRecorder {
    private(set) var sleeps: [Double] = []
    func add(_ seconds: Double) { sleeps.append(seconds) }
}
