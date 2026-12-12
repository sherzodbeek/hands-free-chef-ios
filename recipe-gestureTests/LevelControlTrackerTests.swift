import XCTest
@testable import recipe_gesture

final class LevelControlTrackerTests: XCTestCase {
    private let dt = 1.0 / 30

    /// A hand whose centre is at height `y`, with the thumb and index tips `gap` apart.
    /// Hand size (wrist → middle MCP) is √(0.015² + 0.10²) ≈ 0.1011 in this layout, so gap 0.02 → ratio ≈ 0.198.
    private func hand(at time: TimeInterval, y: Double, gap: Double, confidence: Double = 0.9) -> HandFrame {
        var frame = SyntheticHand.frame(at: time, pose: .neutral, centerY: y, confidence: confidence)
        var joints = frame.joints
        joints[.indexTip] = JointPoint(x: 0.40, y: y + 0.05, confidence: confidence)
        joints[.thumbTip] = JointPoint(x: 0.40 + gap, y: y + 0.05, confidence: confidence)
        frame = HandFrame(timestamp: time, joints: joints)
        return frame
    }

    private func run(_ tracker: inout LevelControlTracker, _ frames: [HandFrame?], level: Int) -> [LevelControlTracker.Update] {
        frames.map { tracker.process($0, currentLevel: level) }.filter { $0 != .none }
    }

    func testPinchRatioIsRelativeToHandSize() throws {
        let ratio = try XCTUnwrap(LevelControlTracker.pinchRatio(of: hand(at: 0, y: 0.5, gap: 0.02).joints))
        XCTAssertEqual(ratio, 0.02 / 0.1011, accuracy: 0.001)
    }

    func testPinchMustBeHeldFourFramesBeforeAdjusting() {
        var tracker = LevelControlTracker()
        let frames = (0..<4).map { hand(at: Double($0) * dt, y: 0.5, gap: 0.02) }
        XCTAssertEqual(run(&tracker, Array(frames.prefix(3)), level: 40), [])
        XCTAssertEqual(tracker.process(frames[3], currentLevel: 40), .began(level: 40))
        XCTAssertTrue(tracker.isAdjusting)
    }

    func testRaisingTheHandIncreasesLevel() {
        var tracker = LevelControlTracker()
        var frames = (0..<4).map { hand(at: Double($0) * dt, y: 0.40, gap: 0.02) }
        // Raise by 0.07 = 20 % of the 0.35 travel → +20.
        frames.append(hand(at: 4 * dt, y: 0.47, gap: 0.02))
        XCTAssertEqual(run(&tracker, frames, level: 40), [.began(level: 40), .changed(level: 60)])
    }

    func testLoweringClampsAtZero() {
        var tracker = LevelControlTracker()
        var frames = (0..<4).map { hand(at: Double($0) * dt, y: 0.60, gap: 0.02) }
        frames.append(hand(at: 4 * dt, y: 0.10, gap: 0.02))
        XCTAssertEqual(run(&tracker, frames, level: 30), [.began(level: 30), .changed(level: 0)])
    }

    func testOpeningTheFingersEndsAdjusting() {
        var tracker = LevelControlTracker()
        var frames = (0..<4).map { hand(at: Double($0) * dt, y: 0.40, gap: 0.02) }
        frames.append(hand(at: 4 * dt, y: 0.4175, gap: 0.02)) // +5
        frames.append(hand(at: 5 * dt, y: 0.4175, gap: 0.045)) // ratio 0.45: still inside the hysteresis band
        frames.append(hand(at: 6 * dt, y: 0.4175, gap: 0.08))  // ratio 0.8 > 0.55: released
        XCTAssertEqual(run(&tracker, frames, level: 50), [.began(level: 50), .changed(level: 55), .ended(level: 55)])
        XCTAssertFalse(tracker.isAdjusting)
    }

    func testLosingTheHandEndsAdjusting() {
        var tracker = LevelControlTracker()
        var frames: [HandFrame?] = (0..<4).map { hand(at: Double($0) * dt, y: 0.4, gap: 0.02) }
        frames.append(nil)
        XCTAssertEqual(run(&tracker, frames, level: 70), [.began(level: 70), .ended(level: 70)])
    }

    func testOpenHandNeverStartsAdjusting() {
        var tracker = LevelControlTracker()
        let frames = (0..<20).map { hand(at: Double($0) * dt, y: 0.4, gap: 0.08) }
        XCTAssertEqual(run(&tracker, frames, level: 50), [])
    }

    func testLowConfidenceThumbIsIgnored() {
        var tracker = LevelControlTracker()
        let frames = (0..<10).map { index -> HandFrame in
            var frame = hand(at: Double(index) * dt, y: 0.4, gap: 0.02)
            var joints = frame.joints
            joints[.thumbTip]?.confidence = 0.3
            frame = HandFrame(timestamp: frame.timestamp, joints: joints)
            return frame
        }
        XCTAssertEqual(run(&tracker, frames, level: 50), [])
    }
}
