import XCTest
@testable import recipe_gesture

final class StepTimerTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    func testIdleTimerShowsFullDuration() {
        let timer = StepTimer(duration: 60)
        XCTAssertEqual(timer.state, .idle)
        XCTAssertEqual(timer.remaining(at: t0), 60)
    }

    func testRunningTimerCountsDown() {
        var timer = StepTimer(duration: 60)
        timer.start(at: t0)
        XCTAssertTrue(timer.isRunning)
        XCTAssertEqual(timer.remaining(at: t0 + 15), 45, accuracy: 0.001)
    }

    func testPauseFreezesRemainingAndResumeContinues() {
        var timer = StepTimer(duration: 60)
        timer.start(at: t0)
        XCTAssertTrue(timer.pause(at: t0 + 20))
        XCTAssertEqual(timer.state, .paused(remaining: 40))
        XCTAssertEqual(timer.remaining(at: t0 + 500), 40, accuracy: 0.001, "Paused time must not elapse")

        timer.start(at: t0 + 500)
        XCTAssertEqual(timer.remaining(at: t0 + 510), 30, accuracy: 0.001)
    }

    func testPauseWhenNotRunningReturnsFalse() {
        var timer = StepTimer(duration: 60)
        XCTAssertFalse(timer.pause(at: t0))
        XCTAssertEqual(timer.state, .idle)
    }

    func testStartWhileRunningDoesNotRestart() {
        var timer = StepTimer(duration: 60)
        timer.start(at: t0)
        timer.start(at: t0 + 30)
        XCTAssertEqual(timer.remaining(at: t0 + 30), 30, accuracy: 0.001)
    }

    func testUpdateFinishedFiresExactlyOnce() {
        var timer = StepTimer(duration: 10)
        timer.start(at: t0)
        XCTAssertFalse(timer.updateFinished(at: t0 + 9.9))
        XCTAssertTrue(timer.updateFinished(at: t0 + 10))
        XCTAssertFalse(timer.updateFinished(at: t0 + 11))
        XCTAssertTrue(timer.isFinished)
        XCTAssertEqual(timer.remaining(at: t0 + 11), 0)
    }

    func testStartAfterFinishRestartsFullDuration() {
        var timer = StepTimer(duration: 10)
        timer.start(at: t0)
        _ = timer.updateFinished(at: t0 + 10)
        timer.start(at: t0 + 20)
        XCTAssertEqual(timer.remaining(at: t0 + 20), 10, accuracy: 0.001)
    }

    func testPausingPastTheEndFinishes() {
        var timer = StepTimer(duration: 10)
        timer.start(at: t0)
        XCTAssertTrue(timer.pause(at: t0 + 12))
        XCTAssertEqual(timer.state, .finished)
    }

    func testResetReturnsToIdle() {
        var timer = StepTimer(duration: 10)
        timer.start(at: t0)
        timer.reset()
        XCTAssertEqual(timer.state, .idle)
        XCTAssertEqual(timer.remaining(at: t0 + 5), 10)
    }

    func testFormatter() {
        XCTAssertEqual(TimerFormatter.string(from: 0), "0:00")
        XCTAssertEqual(TimerFormatter.string(from: 59.2), "1:00", "Rounds up so a running timer never shows 0:00 early")
        XCTAssertEqual(TimerFormatter.string(from: 245), "4:05")
        XCTAssertEqual(TimerFormatter.string(from: 3723), "1:02:03")
    }
}
