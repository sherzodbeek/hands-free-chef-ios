import Foundation
import Observation

/// What the front camera is doing, for the corner preview and permission messaging.
enum CameraStatus: Equatable {
    case off
    case starting
    case running
    case denied
    case restricted
    case unavailable(String)
}

/// Live hand-tracking state shared by every hands-free screen (cooking mode and kitchen
/// control): camera status, the latest hand for the joint overlay, and fps / latency stats.
/// Updated about 30 times a second, so only small views should read it.
@Observable
final class HandTrackingMonitor {
    /// Rolling window used for the live fps / latency readout.
    private static let statsWindow: TimeInterval = 1.0
    private static let latencySampleCount = 30

    private(set) var cameraStatus: CameraStatus = .off
    private(set) var latestHand: HandFrame?
    private(set) var processedFrameRate: Double = 0
    private(set) var averageLatencyMs: Double = 0
    private(set) var captureFrameRate: Int32 = CameraService.nominalFrameRate
    private(set) var lastGesture: RecognizedGesture?
    /// Scene brightness from the camera (APEX Bv; below about 0 is a dark room), smoothed.
    private(set) var sceneBrightness: Double?

    @ObservationIgnored private var recentFrameTimestamps: [TimeInterval] = []
    @ObservationIgnored private var recentLatencies: [Double] = []

    func setCameraStatus(_ status: CameraStatus) {
        cameraStatus = status
        if status != .running {
            latestHand = nil
        }
    }

    func handle(_ event: HandTrackingEvent) {
        switch event {
        case .started:
            cameraStatus = .running
        case .failed(let message):
            cameraStatus = .unavailable(message)
            latestHand = nil
        case .frameRateChanged(let fps):
            captureFrameRate = fps
        case .frame(let sample):
            latestHand = sample.hand
            updateStats(with: sample)
        case .gesture(let gesture):
            lastGesture = gesture
        }
    }

    private func updateStats(with sample: FrameSample) {
        recentFrameTimestamps.append(sample.timestamp)
        recentFrameTimestamps.removeAll { sample.timestamp - $0 > Self.statsWindow }
        processedFrameRate = Double(recentFrameTimestamps.count) / Self.statsWindow

        recentLatencies.append(sample.latencyMs)
        if recentLatencies.count > Self.latencySampleCount {
            recentLatencies.removeFirst(recentLatencies.count - Self.latencySampleCount)
        }
        averageLatencyMs = recentLatencies.reduce(0, +) / Double(recentLatencies.count)

        if let brightness = sample.sceneBrightness {
            // Exponential smoothing over roughly a second, so one dark frame is ignored.
            sceneBrightness = sceneBrightness.map { $0 * 0.95 + brightness * 0.05 } ?? brightness
        }
    }
}
