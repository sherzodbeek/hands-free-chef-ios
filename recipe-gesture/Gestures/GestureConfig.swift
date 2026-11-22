import Foundation

/// Every tunable threshold of the gesture recogniser in one place.
/// Distances are in normalized image units (0…1 of the frame width/height).
nonisolated struct GestureConfig: Equatable, Sendable {
    /// Joints below this Vision confidence are ignored.
    var minimumJointConfidence: Double = 0.5

    /// Consecutive matching frames required for open palm / fist (12 ≈ 0.4 s at 30 fps).
    var staticHoldFrames: Int = 12

    /// Frame rate `staticHoldFrames` was tuned for; used to rescale it when the camera slows down.
    var nominalFrameRate: Double = 30

    /// Maximum hand-centre travel during a static hold. Stops a slow open-hand swipe
    /// from also counting as "open palm held".
    var staticMaxMovement: Double = 0.08

    /// Minimum horizontal travel of the hand centre for a swipe.
    var swipeMinHorizontalDisplacement: Double = 0.25

    /// Sliding window in which that travel must happen.
    var swipeWindow: TimeInterval = 0.5

    /// Vertical travel must stay below this fraction of horizontal travel.
    var swipeMaxVerticalRatio: Double = 0.5

    /// Quiet period after any recognised gesture, to prevent double fires.
    var cooldown: TimeInterval = 1.0

    /// Front-camera buffers are not mirrored but the user sees a mirrored preview.
    /// When `true`, x is flipped so "right→left" means right→left *as the user sees it*.
    var mirrorHorizontally: Bool = true

    static let `default` = GestureConfig()

    /// Same thresholds, with `staticHoldFrames` rescaled so a hold still lasts the same
    /// time at a different camera frame rate (e.g. 6 frames at 15 fps).
    func adjusted(forFrameRate frameRate: Double) -> GestureConfig {
        precondition(frameRate > 0, "Frame rate must be positive, got \(frameRate)")
        var copy = self
        let scaled = (Double(staticHoldFrames) * frameRate / nominalFrameRate).rounded()
        copy.staticHoldFrames = max(2, Int(scaled))
        return copy
    }
}
