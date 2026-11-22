import CoreMedia
import Foundation
import QuartzCore
import Vision

/// Result of running Vision on one frame.
nonisolated struct HandDetection: Sendable {
    /// `nil` when no hand was found.
    let hand: HandFrame?
    /// Wall time spent inside `VNImageRequestHandler.perform`, in milliseconds.
    let latencyMs: Double
}

/// Wraps `VNDetectHumanHandPoseRequest`. Not thread-safe: call it from one serial queue.
///
/// ## What kind of algorithm this is
///
/// **Machine-learning keypoint detection, done by Apple's Vision framework.** Vision runs a
/// pre-trained neural network on the camera image, fully on-device (Vision decides whether it
/// runs on the Neural Engine, GPU or CPU). It finds a hand and estimates **21 landmarks**: the
/// wrist plus 4 joints on each of the five fingers (thumb: CMC, MP, IP, tip; other fingers:
/// MCP, PIP, DIP, tip). For each landmark it
/// returns a 2D position, normalized to 0…1 with the origin at the image's bottom-left, and a
/// confidence from 0 to 1. The app does not train or ship its own model.
///
/// This class only (1) runs the request on one frame, (2) measures how long that took, and
/// (3) copies the 21 points into the plain `HandFrame` struct so the rest of the app never
/// depends on Vision types. `maximumHandCount = 1` makes Vision look for a single hand, which
/// is faster and avoids having to choose between hands.
nonisolated final class HandPoseDetector {
    private let request: VNDetectHumanHandPoseRequest

    init() {
        request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
    }

    /// The buffer is expected to be upright already (the capture connection rotates it),
    /// so Vision gets orientation `.up` and joint coordinates match the portrait image.
    func detect(in sampleBuffer: CMSampleBuffer) throws -> HandDetection {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up, options: [:])

        let start = CACurrentMediaTime()
        try handler.perform([request])
        let latencyMs = (CACurrentMediaTime() - start) * 1000

        guard let observation = request.results?.first else {
            return HandDetection(hand: nil, latencyMs: latencyMs)
        }
        let points = try observation.recognizedPoints(.all)
        var joints: [HandJoint: JointPoint] = [:]
        for (name, point) in points {
            guard let joint = Self.joint(for: name) else { continue }
            joints[joint] = JointPoint(
                x: Double(point.location.x),
                y: Double(point.location.y),
                confidence: Double(point.confidence)
            )
        }
        return HandDetection(hand: HandFrame(timestamp: timestamp, joints: joints), latencyMs: latencyMs)
    }

    private static func joint(for name: VNHumanHandPoseObservation.JointName) -> HandJoint? {
        switch name {
        case .wrist: return .wrist
        case .thumbCMC: return .thumbCMC
        case .thumbMP: return .thumbMP
        case .thumbIP: return .thumbIP
        case .thumbTip: return .thumbTip
        case .indexMCP: return .indexMCP
        case .indexPIP: return .indexPIP
        case .indexDIP: return .indexDIP
        case .indexTip: return .indexTip
        case .middleMCP: return .middleMCP
        case .middlePIP: return .middlePIP
        case .middleDIP: return .middleDIP
        case .middleTip: return .middleTip
        case .ringMCP: return .ringMCP
        case .ringPIP: return .ringPIP
        case .ringDIP: return .ringDIP
        case .ringTip: return .ringTip
        case .littleMCP: return .littleMCP
        case .littlePIP: return .littlePIP
        case .littleDIP: return .littleDIP
        case .littleTip: return .littleTip
        default: return nil
        }
    }
}
