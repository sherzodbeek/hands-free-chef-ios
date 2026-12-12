import CoreMotion
import Foundation
import Observation

/// Decides from the motion sensors whether the phone is lying or standing still.
/// Hand gestures only make sense when the phone is propped up: while someone carries or
/// holds it, the camera image moves and swipes would fire by accident.
///
/// Moving = user acceleration above 0.06 g or rotation above 0.35 rad/s. Still again only
/// after 0.8 s below both (hysteresis, so a small knock doesn't flicker).
nonisolated struct MotionStillnessDetector {
    var accelerationThreshold = 0.06
    var rotationThreshold = 0.35
    var settleTime: TimeInterval = 0.8

    private(set) var isMoving = false
    private var lastMotionAt: TimeInterval = -.infinity

    /// - Parameters:
    ///   - acceleration: magnitude of user acceleration (gravity removed), in g.
    ///   - rotation: magnitude of the rotation rate, in rad/s.
    @discardableResult
    mutating func update(acceleration: Double, rotation: Double, at time: TimeInterval) -> Bool {
        if acceleration > accelerationThreshold || rotation > rotationThreshold {
            lastMotionAt = time
            isMoving = true
        } else if time - lastMotionAt >= settleTime {
            isMoving = false
        }
        return isMoving
    }
}

/// Feeds Core Motion's device-motion updates (10 per second) into `MotionStillnessDetector`.
/// On devices without motion sensors (the simulator) the phone is treated as still.
@Observable
final class MotionMonitor {
    private(set) var isMoving = false

    /// Created on first start, not at init (views may create this object many times).
    @ObservationIgnored private var manager: CMMotionManager?
    @ObservationIgnored private var detector = MotionStillnessDetector()

    func start() {
        let manager = self.manager ?? CMMotionManager()
        self.manager = manager
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 0.1
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let a = motion.userAcceleration
            let r = motion.rotationRate
            let moving = detector.update(
                acceleration: (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot(),
                rotation: (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot(),
                at: motion.timestamp
            )
            if moving != isMoving { isMoving = moving }
        }
    }

    func stop() {
        manager?.stopDeviceMotionUpdates()
        isMoving = false
    }
}
