import Foundation
import Observation
import QuartzCore

/// One processed camera frame in evaluation mode.
nonisolated struct FrameRecord: Equatable, Sendable {
    let time: TimeInterval
    let frameTimestamp: TimeInterval
    let latencyMs: Double
    let handDetected: Bool
    let droppedFrames: Int
    let captureFrameRate: Int32
}

/// Collects the evaluation session: per-frame Vision latency, recognised gestures
/// and tester ground truth. Every record is stamped with the same monotonic clock
/// when it reaches the UI, so ground-truth taps and recognitions are comparable.
@Observable
final class EvaluationLogger {
    private(set) var frames: [FrameRecord] = []
    private(set) var gestures: [GestureRecord] = []
    private(set) var groundTruth: [GroundTruthRecord] = []
    /// Wall-clock time of the first record, for the CSV.
    private(set) var sessionStartDate: Date?

    @ObservationIgnored private var sessionStartTime: TimeInterval?
    @ObservationIgnored private var captureFrameRate: Int32 = CameraService.nominalFrameRate
    @ObservationIgnored private let clock: () -> TimeInterval
    @ObservationIgnored private let wallClock: () -> Date
    @ObservationIgnored var metrics = EvaluationMetrics()

    init(clock: @escaping () -> TimeInterval = CACurrentMediaTime, wallClock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.wallClock = wallClock
    }

    var isEmpty: Bool { frames.isEmpty && gestures.isEmpty && groundTruth.isEmpty }

    var evaluation: EvaluationMetrics.Result {
        metrics.evaluate(groundTruth: groundTruth, recognized: gestures)
    }

    var latencyStats: LatencyStats { LatencyStats(latencies: frames.map(\.latencyMs)) }

    // MARK: - Recording

    func record(_ event: HandTrackingEvent) {
        switch event {
        case .frame(let sample):
            frames.append(FrameRecord(
                time: now(),
                frameTimestamp: sample.timestamp,
                latencyMs: sample.latencyMs,
                handDetected: sample.hand != nil,
                droppedFrames: sample.droppedFrames,
                captureFrameRate: captureFrameRate
            ))
        case .gesture(let gesture):
            gestures.append(GestureRecord(time: now(), type: gesture.type, confidence: gesture.confidence, frameTimestamp: gesture.timestamp))
        case .frameRateChanged(let fps):
            captureFrameRate = fps
        case .started, .failed:
            break
        }
    }

    func recordGroundTruth(_ type: GestureType) {
        groundTruth.append(GroundTruthRecord(time: now(), type: type))
    }

    func reset() {
        frames.removeAll()
        gestures.removeAll()
        groundTruth.removeAll()
        sessionStartDate = nil
        sessionStartTime = nil
    }

    /// Seconds since the session started (the first record).
    func sessionTime(_ time: TimeInterval) -> TimeInterval {
        time - (sessionStartTime ?? time)
    }

    func wallDate(_ time: TimeInterval) -> Date? {
        sessionStartDate.map { $0.addingTimeInterval(sessionTime(time)) }
    }

    private func now() -> TimeInterval {
        let time = clock()
        if sessionStartTime == nil {
            sessionStartTime = time
            sessionStartDate = wallClock()
        }
        return time
    }
}

nonisolated struct LatencyStats: Equatable, Sendable {
    let count: Int
    let mean: Double
    let median: Double
    let p95: Double
    let max: Double

    init(latencies: [Double]) {
        count = latencies.count
        guard !latencies.isEmpty else {
            mean = 0; median = 0; p95 = 0; max = 0
            return
        }
        let sorted = latencies.sorted()
        mean = sorted.reduce(0, +) / Double(sorted.count)
        median = Self.percentile(sorted, 0.5)
        p95 = Self.percentile(sorted, 0.95)
        max = sorted[sorted.count - 1]
    }

    /// Nearest-rank percentile of an already sorted array.
    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[Swift.max(0, Swift.min(sorted.count - 1, rank - 1))]
    }
}
