import XCTest
@testable import recipe_gesture

final class GestureClassifierTests: XCTestCase {
    private let dt = SyntheticHand.frameInterval

    // MARK: - Pose rules

    func testPoseClassification() {
        XCTAssertEqual(GestureClassifier.pose(of: SyntheticHand.frame(at: 0, pose: .openPalm).joints), .openPalm)
        XCTAssertEqual(GestureClassifier.pose(of: SyntheticHand.frame(at: 0, pose: .fist).joints), .fist)
        XCTAssertEqual(GestureClassifier.pose(of: SyntheticHand.frame(at: 0, pose: .neutral).joints), .other)
        XCTAssertEqual(
            GestureClassifier.pose(of: SyntheticHand.frame(at: 0, pose: .openPalm, removing: [.ringTip]).joints),
            .other,
            "All four fingers are needed to decide"
        )
    }

    // MARK: - Static gestures

    func testOpenPalmFiresOnTwelfthConsecutiveFrame() {
        var classifier = GestureClassifier()
        let frames = SyntheticHand.hold(.openPalm, count: 12)

        XCTAssertTrue(classifier.feed(Array(frames.prefix(11))).isEmpty, "11 frames is not enough")
        let gesture = classifier.process(frames[11])

        XCTAssertEqual(gesture?.type, .openPalm)
        XCTAssertEqual(gesture?.timestamp ?? -1, frames[11].timestamp, accuracy: 1e-9)
        XCTAssertEqual(gesture?.confidence ?? 0, 0.9, accuracy: 1e-9)
    }

    func testFistFiresAfterHold() {
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.hold(.fist, count: 12))
        XCTAssertEqual(gestures.map(\.type), [.fist])
    }

    func testHoldFrameCountIsConfigurable() {
        var config = GestureConfig()
        config.staticHoldFrames = 5
        var classifier = GestureClassifier(config: config)
        let gestures = classifier.feed(SyntheticHand.hold(.fist, count: 5))
        XCTAssertEqual(gestures.map(\.type), [.fist])
    }

    func testStaticHoldIsBrokenByMissingHand() {
        var classifier = GestureClassifier()
        var frames: [HandFrame?] = SyntheticHand.hold(.openPalm, count: 11)
        frames.append(nil)
        frames += SyntheticHand.hold(.openPalm, start: 12 * dt, count: 11)
        XCTAssertTrue(classifier.feed(frames).isEmpty)
    }

    func testStaticHoldIsBrokenByPoseChange() {
        var classifier = GestureClassifier()
        var frames = SyntheticHand.hold(.openPalm, count: 8)
        frames += SyntheticHand.hold(.fist, start: 8 * dt, count: 8)
        XCTAssertTrue(classifier.feed(frames).isEmpty)
    }

    // MARK: - Swipes

    func testSwipeRightToLeftAsSeenByUserIsSwipeLeft() {
        // Front camera: the user's hand moving right→left in the mirrored preview moves
        // left→right (increasing x) in the raw, un-mirrored camera image.
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.motion(count: 10, fromX: 0.30, toX: 0.70))
        XCTAssertEqual(gestures.map(\.type), [.swipeLeft])
    }

    func testSwipeLeftToRightAsSeenByUserIsSwipeRight() {
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.motion(count: 10, fromX: 0.70, toX: 0.30))
        XCTAssertEqual(gestures.map(\.type), [.swipeRight])
    }

    func testMirroringCanBeDisabled() {
        var config = GestureConfig()
        config.mirrorHorizontally = false
        var classifier = GestureClassifier(config: config)
        let gestures = classifier.feed(SyntheticHand.motion(count: 10, fromX: 0.30, toX: 0.70))
        XCTAssertEqual(gestures.map(\.type), [.swipeRight])
    }

    func testSwipeFiresAsSoonAsThresholdIsCrossed() {
        var classifier = GestureClassifier()
        // 0.04 per frame: 0.24 after 6 frames, 0.28 after 7 → fires on index 7.
        let frames = SyntheticHand.motion(count: 9, fromX: 0.30, toX: 0.62)
        let gestures = frames.enumerated().compactMap { index, frame in
            classifier.process(frame).map { (index, $0.type) }
        }
        XCTAssertEqual(gestures.count, 1)
        XCTAssertEqual(gestures.first?.0, 7)
    }

    func testSlowDriftIsNotASwipe() {
        // 0.6 of the frame width over 3 s: only ~0.1 within any 0.5 s window.
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.motion(count: 90, fromX: 0.20, toX: 0.80))
        XCTAssertTrue(gestures.isEmpty, "Got \(gestures.map(\.type))")
    }

    func testMostlyVerticalMotionIsNotASwipe() {
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.motion(count: 10, fromX: 0.30, toX: 0.60, fromY: 0.2, toY: 0.6))
        XCTAssertTrue(gestures.isEmpty)
    }

    func testDiagonalMotionBelowVerticalRatioIsASwipe() {
        var classifier = GestureClassifier()
        // dx 0.4, dy 0.1 → ratio 0.25 < 0.5
        let gestures = classifier.feed(SyntheticHand.motion(count: 10, fromX: 0.30, toX: 0.70, fromY: 0.45, toY: 0.55))
        XCTAssertEqual(gestures.map(\.type), [.swipeLeft])
    }

    func testFastSwipeWithOpenHandIsOnlyASwipe() {
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.motion(count: 15, fromX: 0.25, toX: 0.75, pose: .openPalm))
        XCTAssertEqual(gestures.map(\.type), [.swipeLeft])
    }

    func testSwipeHistoryIsClearedWhenHandIsLost() {
        var classifier = GestureClassifier()
        var frames: [HandFrame?] = SyntheticHand.motion(count: 4, fromX: 0.30, toX: 0.45)
        frames.append(nil)
        frames += SyntheticHand.motion(start: 5 * dt, count: 4, fromX: 0.50, toX: 0.65)
        XCTAssertTrue(classifier.feed(frames).isEmpty, "Displacement must not be measured across a lost hand")
    }

    // MARK: - Confidence filtering

    func testLowConfidenceFramesAreIgnored() {
        var classifier = GestureClassifier()
        XCTAssertTrue(classifier.feed(SyntheticHand.hold(.openPalm, count: 30, confidence: 0.4)).isEmpty)
        XCTAssertTrue(classifier.feed(
            SyntheticHand.motion(count: 10, fromX: 0.3, toX: 0.7).map {
                HandFrame(timestamp: $0.timestamp, joints: $0.joints.mapValues { JointPoint(x: $0.x, y: $0.y, confidence: 0.3) })
            }
        ).isEmpty)
    }

    func testFrameWithoutConfidentWristIsIgnored() {
        var classifier = GestureClassifier()
        let frames = (0..<20).map { SyntheticHand.frame(at: Double($0) * dt, pose: .openPalm, overrides: [.wrist: 0.49]) }
        XCTAssertTrue(classifier.feed(frames).isEmpty)
    }

    func testFrameWithoutMiddleMCPIsIgnored() {
        var classifier = GestureClassifier()
        let frames = (0..<20).map { SyntheticHand.frame(at: Double($0) * dt, pose: .fist, removing: [.middleMCP]) }
        XCTAssertTrue(classifier.feed(frames).isEmpty)
    }

    func testLowConfidenceFingertipPreventsPose() {
        var classifier = GestureClassifier()
        let frames = (0..<20).map { SyntheticHand.frame(at: Double($0) * dt, pose: .openPalm, overrides: [.littleTip: 0.2]) }
        XCTAssertTrue(classifier.feed(frames).isEmpty)
    }

    func testJointExactlyAtThresholdIsUsed() {
        var classifier = GestureClassifier()
        let gestures = classifier.feed(SyntheticHand.hold(.fist, count: 12, confidence: 0.5))
        XCTAssertEqual(gestures.map(\.type), [.fist])
    }

    // MARK: - Cooldown

    func testCooldownSuppressesGesturesForOneSecond() {
        var classifier = GestureClassifier()
        let first = classifier.feed(SyntheticHand.hold(.openPalm, count: 12))
        XCTAssertEqual(first.map(\.type), [.openPalm])
        let firedAt = first[0].timestamp

        // Keep holding, then swipe, all inside the cooldown.
        var during = SyntheticHand.hold(.openPalm, start: firedAt + dt, count: 15)
        during += SyntheticHand.motion(start: firedAt + 16 * dt, count: 10, fromX: 0.3, toX: 0.7)
        XCTAssertTrue(during.allSatisfy { $0.timestamp < firedAt + 1.0 })
        XCTAssertTrue(classifier.feed(during).isEmpty, "Nothing may fire during the cooldown")

        // After the cooldown a fresh hold fires again.
        let after = SyntheticHand.hold(.fist, start: firedAt + 1.0, count: 12)
        XCTAssertEqual(classifier.feed(after).map(\.type), [.fist])
    }

    func testCooldownAfterSwipePreventsReturnStroke() {
        var classifier = GestureClassifier()
        let swipe = SyntheticHand.motion(count: 10, fromX: 0.3, toX: 0.7)
        let returnStroke = SyntheticHand.motion(start: 10 * dt, count: 10, fromX: 0.7, toX: 0.3)
        XCTAssertEqual(classifier.feed(swipe + returnStroke).map(\.type), [.swipeLeft])
    }

    func testCooldownIsConfigurable() {
        var config = GestureConfig()
        config.cooldown = 0.2
        var classifier = GestureClassifier(config: config)
        let first = classifier.feed(SyntheticHand.hold(.openPalm, count: 12))
        let second = classifier.feed(SyntheticHand.hold(.openPalm, start: first[0].timestamp + 0.2, count: 12))
        XCTAssertEqual((first + second).map(\.type), [.openPalm, .openPalm])
    }

    // MARK: - Config

    func testHoldFramesScaleWithFrameRate() {
        XCTAssertEqual(GestureConfig.default.adjusted(forFrameRate: 30).staticHoldFrames, 12)
        XCTAssertEqual(GestureConfig.default.adjusted(forFrameRate: 15).staticHoldFrames, 6)
        XCTAssertEqual(GestureConfig.default.adjusted(forFrameRate: 1).staticHoldFrames, 2, "Never below 2 frames")
    }

    @MainActor
    func testGestureMapsToCookingAction() {
        XCTAssertEqual(CookingViewModel.action(for: .swipeLeft), .nextStep)
        XCTAssertEqual(CookingViewModel.action(for: .swipeRight), .previousStep)
        XCTAssertEqual(CookingViewModel.action(for: .openPalm), .startTimer)
        XCTAssertEqual(CookingViewModel.action(for: .fist), .pauseTimer)
    }
}
