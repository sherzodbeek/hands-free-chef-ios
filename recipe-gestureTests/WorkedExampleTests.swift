import XCTest
@testable import recipe_gesture

/// The exact numbers used in the README's and the presentation's worked examples.
/// If one of these fails, the documentation no longer matches the code.
final class WorkedExampleTests: XCTestCase {
    private func point(_ x: Double, _ y: Double, _ confidence: Double = 0.9) -> JointPoint {
        JointPoint(x: x, y: y, confidence: confidence)
    }

    // MARK: - Step 3: hand centre

    func testHandCentreExample() throws {
        let joints: [HandJoint: JointPoint] = [
            .wrist: point(0.62, 0.30),
            .indexMCP: point(0.55, 0.45),
            .middleMCP: point(0.60, 0.47),
            .ringMCP: point(0.65, 0.46),
            .littleMCP: point(0.70, 0.43),
        ]

        let raw = try XCTUnwrap(GestureClassifier.centre(of: joints, mirrored: false))
        XCTAssertEqual(raw.x, 3.12 / 5, accuracy: 1e-9)   // 0.624
        XCTAssertEqual(raw.y, 2.11 / 5, accuracy: 1e-9)   // 0.422

        let mirrored = try XCTUnwrap(GestureClassifier.centre(of: joints, mirrored: true))
        XCTAssertEqual(mirrored.x, 0.376, accuracy: 1e-9) // 1 − 0.624
        XCTAssertEqual(mirrored.y, 0.422, accuracy: 1e-9)
    }

    // MARK: - Step 4: swipe, frame by frame

    func testSwipeExampleFiresOnFrameSeven() {
        // Hand centre as the user sees it (mirrored x) on 7 frames at 30 fps.
        let xs = [0.75, 0.75, 0.71, 0.65, 0.58, 0.52, 0.47]
        let ys = [0.42, 0.42, 0.43, 0.43, 0.44, 0.44, 0.45]
        var classifier = GestureClassifier()

        var results: [RecognizedGesture?] = []
        for index in xs.indices {
            // All centre joints at one point, so the centre is exactly that point. Raw x = 1 − x′.
            let p = point(1 - xs[index], ys[index])
            let joints: [HandJoint: JointPoint] = [.wrist: p, .indexMCP: p, .middleMCP: p, .ringMCP: p, .littleMCP: p]
            results.append(classifier.process(HandFrame(timestamp: Double(index) / 30, joints: joints)))
        }

        XCTAssertTrue(results.prefix(6).allSatisfy { $0 == nil }, "Frame 6 has |dx| = 0.23, below 0.25")
        XCTAssertEqual(results[6]?.type, .swipeLeft, "Frame 7: dx = 0.47 − 0.75 = −0.28, dy = 0.03 < 0.14")
        XCTAssertEqual(results[6]?.timestamp ?? -1, 0.2, accuracy: 1e-9)
    }

    // MARK: - Step 5: finger distances

    private let wrist = (0.50, 0.30)
    private let pips: [(HandJoint, Double, Double)] = [
        (.indexPIP, 0.44, 0.52), (.middlePIP, 0.50, 0.55), (.ringPIP, 0.56, 0.53), (.littlePIP, 0.61, 0.48),
    ]
    private let openTips: [(HandJoint, Double, Double)] = [
        (.indexTip, 0.42, 0.64), (.middleTip, 0.50, 0.70), (.ringTip, 0.58, 0.66), (.littleTip, 0.64, 0.58),
    ]
    private let fistTips: [(HandJoint, Double, Double)] = [
        (.indexTip, 0.46, 0.42), (.middleTip, 0.51, 0.43), (.ringTip, 0.55, 0.42), (.littleTip, 0.59, 0.40),
    ]

    private func hand(tips: [(HandJoint, Double, Double)]) -> [HandJoint: JointPoint] {
        var joints: [HandJoint: JointPoint] = [.wrist: point(wrist.0, wrist.1)]
        for (joint, x, y) in pips + tips {
            joints[joint] = point(x, y)
        }
        return joints
    }

    func testFingerDistanceExample() {
        let w = point(wrist.0, wrist.1)
        XCTAssertEqual(point(0.44, 0.52).distance(to: w), 0.228, accuracy: 0.001)  // index PIP
        XCTAssertEqual(point(0.42, 0.64).distance(to: w), 0.349, accuracy: 0.001)  // index tip, open
        XCTAssertEqual(point(0.46, 0.42).distance(to: w), 0.126, accuracy: 0.001)  // index tip, fist
        XCTAssertEqual(point(0.50, 0.55).distance(to: w), 0.250, accuracy: 0.001)  // middle PIP
        XCTAssertEqual(point(0.50, 0.70).distance(to: w), 0.400, accuracy: 0.001)  // middle tip, open
    }

    func testPoseExamples() {
        XCTAssertEqual(GestureClassifier.pose(of: hand(tips: openTips)), .openPalm)
        XCTAssertEqual(GestureClassifier.pose(of: hand(tips: fistTips)), .fist)
        // Pointing: index extended, the other three curled → no pose.
        XCTAssertEqual(GestureClassifier.pose(of: hand(tips: [openTips[0]] + fistTips.dropFirst())), .other)
    }

    // MARK: - Steps 6–7: hold timing and cooldown

    func testHoldExampleTiming() throws {
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.hold(.openPalm, start: 10, count: 12))
        let fired = try XCTUnwrap(gestures.first)
        XCTAssertEqual(fired.timestamp, 10 + 11.0 / 30, accuracy: 1e-9) // 12th frame = 11 intervals ≈ 0.367 s
        XCTAssertEqual(GestureConfig.default.adjusted(forFrameRate: 15).staticHoldFrames, 6) // 12 × 15 / 30
    }

    // MARK: - Evaluation metrics

    func testEvaluationMetricsExample() {
        // 20 ground-truth taps, 10 s apart: 16 recognised correctly, 1 recognised as the wrong
        // gesture, 3 missed; plus 2 recognitions with no tap near them (false positives).
        var truth: [GroundTruthRecord] = []
        var recognised: [GestureRecord] = []
        for index in 0..<20 {
            let tapTime = Double(index) * 10
            truth.append(GroundTruthRecord(time: tapTime, type: .swipeLeft))
            if index < 16 {
                recognised.append(GestureRecord(time: tapTime - 0.7, type: .swipeLeft, confidence: 0.9, frameTimestamp: 0))
            } else if index == 16 {
                recognised.append(GestureRecord(time: tapTime - 0.7, type: .swipeRight, confidence: 0.9, frameTimestamp: 0))
            }
        }
        recognised.append(GestureRecord(time: 205, type: .fist, confidence: 0.8, frameTimestamp: 0))
        recognised.append(GestureRecord(time: 255, type: .openPalm, confidence: 0.8, frameTimestamp: 0))

        let summary = EvaluationMetrics().evaluate(groundTruth: truth, recognized: recognised).summary

        XCTAssertEqual(summary.correct, 16)
        XCTAssertEqual(summary.misclassified, 1)
        XCTAssertEqual(summary.missed, 3)
        XCTAssertEqual(summary.falsePositives, 2)
        XCTAssertEqual(summary.accuracy ?? -1, 16.0 / 20.0, accuracy: 1e-9)  // 80 %
        XCTAssertEqual(summary.precision ?? -1, 16.0 / 19.0, accuracy: 1e-9) // 84.2 %
    }
}
