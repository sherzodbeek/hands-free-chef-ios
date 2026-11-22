import Foundation

/// Countdown for one recipe step. A pure state machine: every mutation takes `now`
/// explicitly, so tests can drive it with fixed dates.
nonisolated struct StepTimer: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        case running(endDate: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    let duration: TimeInterval
    private(set) var state: State = .idle

    init(duration: TimeInterval) {
        precondition(duration > 0, "StepTimer duration must be positive, got \(duration)")
        self.duration = duration
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    var isFinished: Bool { state == .finished }

    /// Starts from idle, resumes from paused, restarts from finished. No-op while running.
    mutating func start(at now: Date) {
        switch state {
        case .idle, .finished:
            state = .running(endDate: now.addingTimeInterval(duration))
        case .paused(let remaining):
            state = .running(endDate: now.addingTimeInterval(remaining))
        case .running:
            break
        }
    }

    /// Pauses a running timer. Returns `false` if there was nothing to pause.
    @discardableResult
    mutating func pause(at now: Date) -> Bool {
        guard case .running(let endDate) = state else { return false }
        let remaining = endDate.timeIntervalSince(now)
        state = remaining > 0 ? .paused(remaining: remaining) : .finished
        return true
    }

    mutating func reset() {
        state = .idle
    }

    func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .idle:
            return duration
        case .running(let endDate):
            return max(0, endDate.timeIntervalSince(now))
        case .paused(let remaining):
            return remaining
        case .finished:
            return 0
        }
    }

    /// Moves a running timer to `.finished` once its end date has passed.
    /// Returns `true` only on the call that performs that transition, so the
    /// caller can play the alert exactly once.
    mutating func updateFinished(at now: Date) -> Bool {
        guard case .running(let endDate) = state, now >= endDate else { return false }
        state = .finished
        return true
    }
}

nonisolated enum TimerFormatter {
    /// "4:05", "12:00" or "1:02:03". Rounds up so a timer never shows 0:00 while still running.
    static func string(from seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.up))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
