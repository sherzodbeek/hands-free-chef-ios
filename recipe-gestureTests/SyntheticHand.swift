import Foundation
@testable import recipe_gesture

/// Builds plausible hand joint layouts in Vision's normalized space (y up, un-mirrored)
/// so classifier tests need no camera.
enum SyntheticHand {
    enum Pose {
        case openPalm
        case fist
        /// Index and middle extended, ring and little curled: neither palm nor fist.
        case neutral
    }

    static let frameInterval: TimeInterval = 1.0 / 30.0

    /// - Parameters:
    ///   - centerX/centerY: roughly where the knuckles are (raw camera x, not mirrored).
    ///   - confidence: applied to every joint.
    ///   - overrides: per-joint confidence overrides (e.g. `[.wrist: 0.2]`).
    ///   - removing: joints left out entirely.
    static func frame(
        at timestamp: TimeInterval,
        pose: Pose = .neutral,
        centerX: Double = 0.5,
        centerY: Double = 0.5,
        confidence: Double = 0.9,
        overrides: [HandJoint: Double] = [:],
        removing: Set<HandJoint> = []
    ) -> HandFrame {
        var joints: [HandJoint: JointPoint] = [:]
        func put(_ joint: HandJoint, _ dx: Double, _ dy: Double) {
            joints[joint] = JointPoint(x: centerX + dx, y: centerY + dy, confidence: overrides[joint] ?? confidence)
        }

        put(.wrist, 0, -0.10)
        put(.thumbCMC, -0.05, -0.07)
        put(.thumbMP, -0.07, -0.04)
        put(.thumbIP, -0.08, -0.01)
        put(.thumbTip, -0.09, 0.02)

        let fingers: [(mcp: HandJoint, pip: HandJoint, dip: HandJoint, tip: HandJoint, dx: Double)] = [
            (.indexMCP, .indexPIP, .indexDIP, .indexTip, -0.045),
            (.middleMCP, .middlePIP, .middleDIP, .middleTip, -0.015),
            (.ringMCP, .ringPIP, .ringDIP, .ringTip, 0.015),
            (.littleMCP, .littlePIP, .littleDIP, .littleTip, 0.045),
        ]
        for (index, finger) in fingers.enumerated() {
            let extended: Bool
            switch pose {
            case .openPalm: extended = true
            case .fist: extended = false
            case .neutral: extended = index < 2
            }
            put(finger.mcp, finger.dx, 0)
            put(finger.pip, finger.dx, 0.05)
            if extended {
                put(finger.dip, finger.dx, 0.085)
                put(finger.tip, finger.dx, 0.12)
            } else {
                // Curled back toward the palm: tip ends up closer to the wrist than the PIP.
                put(finger.dip, finger.dx, 0.03)
                put(finger.tip, finger.dx, 0.01)
            }
        }

        for joint in removing {
            joints[joint] = nil
        }
        return HandFrame(timestamp: timestamp, joints: joints)
    }

    /// `count` frames at 30 fps starting at `start`, moving the raw x linearly from `fromX` to `toX`
    /// and y from `fromY` to `toY`.
    static func motion(
        start: TimeInterval = 0,
        count: Int,
        fromX: Double,
        toX: Double,
        fromY: Double = 0.5,
        toY: Double = 0.5,
        pose: Pose = .neutral
    ) -> [HandFrame] {
        (0..<count).map { index in
            let progress = count > 1 ? Double(index) / Double(count - 1) : 1
            return frame(
                at: start + Double(index) * frameInterval,
                pose: pose,
                centerX: fromX + (toX - fromX) * progress,
                centerY: fromY + (toY - fromY) * progress
            )
        }
    }

    /// `count` stationary frames at 30 fps.
    static func hold(_ pose: Pose, start: TimeInterval = 0, count: Int, confidence: Double = 0.9) -> [HandFrame] {
        (0..<count).map { frame(at: start + Double($0) * frameInterval, pose: pose, confidence: confidence) }
    }
}

extension GestureClassifier {
    /// Feeds frames in order and returns every gesture recognised.
    mutating func feed(_ frames: [HandFrame?]) -> [RecognizedGesture] {
        frames.compactMap { process($0) }
    }
}
