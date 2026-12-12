import Foundation

/// Thresholds for the pinch-and-move level gesture.
nonisolated struct LevelControlConfig: Equatable, Sendable {
    /// Pinch starts when thumb tip – index tip distance is below this share of the hand size
    /// (wrist → middle knuckle).
    var pinchRatio: Double = 0.35
    /// …and ends when it grows above this share. The gap (hysteresis) stops flicker at the edge.
    var releaseRatio: Double = 0.55
    /// Consecutive pinched frames before adjusting starts (≈ 0.13 s at 30 fps).
    var startFrames: Int = 4
    /// Vertical hand travel (normalized image height) that sweeps the whole 0–100 range.
    var travelForFullRange: Double = 0.35
    var minimumJointConfidence: Double = 0.5
    var mirrorHorizontally: Bool = true

    static let `default` = LevelControlConfig()
}

/// Continuous control: pinch thumb and index finger together, then raise or lower the hand
/// to set a 0–100 level (brightness, fan speed, blinds). Release the pinch to finish.
///
/// Algorithm, per frame:
/// 1. Hand size = distance(wrist, middle-finger MCP); pinch ratio = distance(thumb tip,
///    index tip) ÷ hand size. Using a ratio makes it work at any distance from the camera.
/// 2. Ratio < 0.35 for 4 frames in a row → adjusting begins. The hand centre's height and the
///    device's current level are remembered.
/// 3. While adjusting: level = start level + (height now − start height) ÷ 0.35 × 100,
///    clamped to 0…100. Raising the hand (y grows in Vision's coordinates) increases it.
/// 4. Ratio > 0.55, or the hand is lost → adjusting ends with the last level.
///
/// Pure and deterministic like `GestureClassifier`; tested with synthetic hands.
nonisolated struct LevelControlTracker {
    enum Update: Equatable {
        case none
        case began(level: Int)
        case changed(level: Int)
        case ended(level: Int)
    }

    let config: LevelControlConfig
    private(set) var isAdjusting = false
    private var pinchedFrames = 0
    private var startY = 0.0
    private var startLevel = 0
    private var level = 0

    init(config: LevelControlConfig = .default) {
        precondition(config.travelForFullRange > 0, "travelForFullRange must be positive")
        precondition(config.releaseRatio >= config.pinchRatio, "releaseRatio must not be below pinchRatio")
        self.config = config
    }

    /// The thumb–index distance relative to hand size, or nil if the needed joints are missing.
    static func pinchRatio(of joints: [HandJoint: JointPoint]) -> Double? {
        guard let wrist = joints[.wrist], let middleMCP = joints[.middleMCP],
              let thumb = joints[.thumbTip], let index = joints[.indexTip] else { return nil }
        let handSize = wrist.distance(to: middleMCP)
        guard handSize > 0.01 else { return nil }
        return thumb.distance(to: index) / handSize
    }

    /// - Parameter currentLevel: the device's level now, used as the starting point.
    mutating func process(_ frame: HandFrame?, currentLevel: Int) -> Update {
        let joints = frame?.joints.filter { $0.value.confidence >= config.minimumJointConfidence } ?? [:]
        guard let ratio = Self.pinchRatio(of: joints),
              let centre = GestureClassifier.centre(of: joints, mirrored: config.mirrorHorizontally) else {
            return finish()
        }

        if isAdjusting {
            if ratio > config.releaseRatio { return finish() }
            let newLevel = Self.clamp(startLevel + Int(((centre.y - startY) / config.travelForFullRange * 100).rounded()))
            guard newLevel != level else { return .none }
            level = newLevel
            return .changed(level: level)
        }

        guard ratio < config.pinchRatio else {
            pinchedFrames = 0
            return .none
        }
        pinchedFrames += 1
        guard pinchedFrames >= config.startFrames else { return .none }
        isAdjusting = true
        startY = centre.y
        startLevel = Self.clamp(currentLevel)
        level = startLevel
        return .began(level: level)
    }

    mutating func reset() {
        isAdjusting = false
        pinchedFrames = 0
    }

    private mutating func finish() -> Update {
        pinchedFrames = 0
        guard isAdjusting else { return .none }
        isAdjusting = false
        return .ended(level: level)
    }

    private static func clamp(_ value: Int) -> Int {
        min(100, max(0, value))
    }
}
