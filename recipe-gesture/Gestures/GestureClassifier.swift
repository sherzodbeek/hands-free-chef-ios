import Foundation

/// Turns a stream of `HandFrame`s (21 hand joints per camera frame) into `RecognizedGesture`s.
///
/// ## What kind of algorithm this is
///
/// A **rule-based (geometric) classifier with temporal filtering**. There is no machine learning
/// here: the learning happens earlier, in Apple's Vision hand-pose model, which finds the joints.
/// This type only does geometry on those joints plus a little bookkeeping over time, so every
/// decision can be explained and unit-tested with synthetic hands.
///
/// It is pure and deterministic: no Vision or AVFoundation imports, and time comes only from
/// frame timestamps. Feed it every processed frame in order (pass `nil` when no hand was found)
/// from one thread.
///
/// ## Per-frame steps (`process(_:)`)
///
/// 1. **Confidence filter.** Drop joints whose Vision confidence is below
///    `minimumJointConfidence` (0.5). If the wrist or the middle-finger MCP knuckle is gone, the
///    frame is unusable: skip it and break any static hold.
/// 2. **Cooldown (refractory period).** Within `cooldown` (1 s) after a gesture, ignore everything.
/// 3. **Feature: hand centre.** Average (centroid) of the wrist and the four finger MCP knuckles.
///    These joints barely move when the fingers bend, so the centre follows the whole hand.
///    x is flipped (`1 − x`) because the front-camera image is not mirrored but the preview the
///    user watches is.
/// 4. **Swipe = sliding-window displacement test.** Keep the centres from the last
///    `swipeWindow` (0.5 s ≈ 15 frames). Compare the newest centre with the one in the window that
///    is farthest away horizontally. If `|dx| > 0.25` of the frame width and
///    `|dy| < 0.5·|dx|`, it is a swipe; the sign of `dx` gives the direction.
///    A slow drift never covers 0.25 inside 0.5 s, so it is rejected.
/// 5. **Static pose = distance rule per finger.** For index, middle, ring and little finger,
///    compare `distance(tip, wrist)` with `distance(PIP, wrist)`:
///    all four tips farther → open palm; all four closer → fist; anything else → no pose.
///    (A straight finger's tip is beyond its middle joint; a curled one folds back toward the palm.)
/// 6. **Debounce = consecutive-frame counter.** A pose counts only after `staticHoldFrames`
///    (12 ≈ 0.4 s) frames in a row with the same pose *and* the hand centre staying within
///    `staticMaxMovement` (0.08) of where the hold started. Any other frame restarts the count.
///    The movement limit stops an open-hand swipe from also counting as "open palm held".
/// 7. **Fire.** Emit the gesture with a confidence (mean joint confidence of the frames used),
///    start the cooldown and clear the history so stale motion can't trigger again.
///
/// Swipes are checked before static poses on every frame. Cost per frame is tiny: at most ~15
/// history samples and 9 joints, so it adds microseconds next to Vision's milliseconds.
nonisolated struct GestureClassifier {
    enum HandPose: Equatable {
        case openPalm
        case fist
        case other
    }

    /// One hand-centre position in the swipe history.
    private struct CenterSample {
        let timestamp: TimeInterval
        /// x as the user sees it (un-mirrored when `mirrorHorizontally`).
        let x: Double
        let y: Double
        let confidence: Double
    }

    /// The pose currently being held and how long it has been held (step 6).
    private struct StaticHold {
        let pose: HandPose
        let anchorX: Double
        let anchorY: Double
        var frameCount: Int
        var confidenceSum: Double
    }

    let config: GestureConfig
    /// Hand centres from the last `swipeWindow` seconds, oldest first (step 4).
    private var history: [CenterSample] = []
    /// The static pose being counted, if any (step 6).
    private var hold: StaticHold?
    /// Frames before this timestamp are ignored (step 2).
    private var cooldownEnd: TimeInterval = -.infinity

    init(config: GestureConfig = .default) {
        precondition(config.staticHoldFrames > 0, "staticHoldFrames must be positive")
        precondition(config.swipeWindow > 0, "swipeWindow must be positive")
        self.config = config
    }

    /// Clears all in-progress tracking (the cooldown is kept).
    mutating func reset() {
        history.removeAll()
        hold = nil
    }

    /// Processes one frame. Returns a gesture on the frame that completes it.
    mutating func process(_ frame: HandFrame?) -> RecognizedGesture? {
        guard let frame else {
            reset() // hand lost: a swipe or hold cannot continue across the gap
            return nil
        }

        // Step 1: keep only joints Vision is reasonably sure about.
        let joints = frame.joints.filter { $0.value.confidence >= config.minimumJointConfidence }
        guard joints[.wrist] != nil, joints[.middleMCP] != nil else {
            hold = nil
            return nil
        }

        // Step 2: refractory period after the last gesture.
        guard frame.timestamp >= cooldownEnd else {
            return nil
        }

        // Steps 3–7. Swipes win over static poses.
        let center = handCenter(of: joints, at: frame.timestamp)
        if let swipe = detectSwipe(adding: center) {
            return fire(swipe, confidence: swipeConfidence(), at: frame.timestamp)
        }
        if let (pose, confidence) = detectStaticHold(joints: joints, center: center) {
            return fire(pose == .openPalm ? .openPalm : .fist, confidence: confidence, at: frame.timestamp)
        }
        return nil
    }

    // MARK: - Pose

    /// Step 5. Classifies a hand from confident joints only. Needs the wrist and all four
    /// fingertip/PIP pairs; Euclidean distances in normalized image coordinates.
    static func pose(of joints: [HandJoint: JointPoint]) -> HandPose {
        guard let wrist = joints[.wrist] else { return .other }
        var extended = 0
        var curled = 0
        for (tipJoint, pipJoint) in HandJoint.fingerTipsAndPIPs {
            guard let tip = joints[tipJoint], let pip = joints[pipJoint] else { return .other }
            let tipDistance = tip.distance(to: wrist)
            let pipDistance = pip.distance(to: wrist)
            if tipDistance > pipDistance {
                extended += 1
            } else if tipDistance < pipDistance {
                curled += 1
            }
        }
        if extended == 4 { return .openPalm }
        if curled == 4 { return .fist }
        return .other
    }

    /// Step 3. Centroid of the wrist and finger MCP knuckles that are present, with x mirrored
    /// when `mirrored` is true: `x = 1 − mean(x)`, `y = mean(y)`, `confidence = mean(confidence)`.
    /// Returns `nil` if none of those joints is present.
    static func centre(of joints: [HandJoint: JointPoint], mirrored: Bool) -> JointPoint? {
        let points = HandJoint.centerJoints.compactMap { joints[$0] }
        guard !points.isEmpty else { return nil }
        let count = Double(points.count)
        let x = points.map(\.x).reduce(0, +) / count
        let y = points.map(\.y).reduce(0, +) / count
        let confidence = points.map(\.confidence).reduce(0, +) / count
        return JointPoint(x: mirrored ? 1 - x : x, y: y, confidence: confidence)
    }

    // MARK: - Private

    private func handCenter(of joints: [HandJoint: JointPoint], at timestamp: TimeInterval) -> CenterSample {
        // `process` has already checked that the wrist and middle MCP are present.
        guard let centre = Self.centre(of: joints, mirrored: config.mirrorHorizontally) else {
            preconditionFailure("handCenter called without centre joints")
        }
        return CenterSample(timestamp: timestamp, x: centre.x, y: centre.y, confidence: centre.confidence)
    }

    /// Step 4. Sliding-window displacement test. Returns the swipe direction or `nil`.
    private mutating func detectSwipe(adding sample: CenterSample) -> GestureType? {
        history.append(sample)
        history.removeAll { sample.timestamp - $0.timestamp > config.swipeWindow }

        // Compare against the sample in the window that is farthest away horizontally.
        guard let start = history.max(by: { abs(sample.x - $0.x) < abs(sample.x - $1.x) }) else { return nil }
        let dx = sample.x - start.x
        let dy = sample.y - start.y
        guard abs(dx) > config.swipeMinHorizontalDisplacement,
              abs(dy) < config.swipeMaxVerticalRatio * abs(dx) else { return nil }
        // Smaller x = further left on screen, so a negative dx is a right → left swipe.
        return dx < 0 ? .swipeLeft : .swipeRight
    }

    /// Mean joint confidence of the centres that made up the swipe.
    private func swipeConfidence() -> Double {
        guard !history.isEmpty else { return 0 }
        return history.map(\.confidence).reduce(0, +) / Double(history.count)
    }

    /// Steps 5–6. Counts consecutive frames of the same pose while the hand stays still.
    /// Returns the pose and its mean confidence once the count reaches `staticHoldFrames`.
    private mutating func detectStaticHold(joints: [HandJoint: JointPoint], center: CenterSample) -> (HandPose, Double)? {
        let pose = Self.pose(of: joints)
        guard pose != .other else {
            hold = nil
            return nil
        }
        let frameConfidence = Self.poseConfidence(joints)

        if var current = hold, current.pose == pose,
           hypot(center.x - current.anchorX, center.y - current.anchorY) <= config.staticMaxMovement {
            current.frameCount += 1
            current.confidenceSum += frameConfidence
            hold = current
        } else {
            hold = StaticHold(pose: pose, anchorX: center.x, anchorY: center.y, frameCount: 1, confidenceSum: frameConfidence)
        }

        guard let hold, hold.frameCount >= config.staticHoldFrames else { return nil }
        return (pose, hold.confidenceSum / Double(hold.frameCount))
    }

    private static func poseConfidence(_ joints: [HandJoint: JointPoint]) -> Double {
        let used = [HandJoint.wrist] + HandJoint.fingerTipsAndPIPs.flatMap { [$0.tip, $0.pip] }
        let values = used.compactMap { joints[$0]?.confidence }
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    /// Step 7. Emits the gesture, starts the cooldown and forgets in-progress motion.
    private mutating func fire(_ type: GestureType, confidence: Double, at timestamp: TimeInterval) -> RecognizedGesture {
        cooldownEnd = timestamp + config.cooldown
        reset()
        return RecognizedGesture(type: type, timestamp: timestamp, confidence: confidence)
    }
}
