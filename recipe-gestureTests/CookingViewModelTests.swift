import XCTest
@testable import recipe_gesture

@MainActor
final class CookingViewModelTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 0)

    private func makeModel() -> CookingViewModel {
        let recipe = Recipe(
            id: "r", title: "R", summary: "", servings: 1, ingredients: ["x"],
            steps: [
                RecipeStep(text: "one"),
                RecipeStep(text: "two", timerSeconds: 30),
                RecipeStep(text: "three"),
                RecipeStep(text: "four", timerSeconds: 10),
            ]
        )
        return CookingViewModel(recipe: recipe, clock: { [unowned self] in self.now })
    }

    func testNavigationIsClampedToRecipeBounds() {
        let model = makeModel()
        model.perform(.previousStep, viaGesture: false)
        XCTAssertEqual(model.currentIndex, 0)

        for _ in 0..<10 { model.perform(.nextStep, viaGesture: false) }
        XCTAssertEqual(model.currentIndex, 3)
        XCTAssertEqual(model.stepCounterText, "4 / 4")
        XCTAssertTrue(model.isLastStep)
    }

    func testGestureShowsBannerAndFiresFeedbackButTouchDoesNot() {
        let model = makeModel()
        model.perform(.nextStep, viaGesture: false)
        XCTAssertNil(model.banner)
        XCTAssertEqual(model.gestureFeedbackCount, 0)

        model.perform(.nextStep, viaGesture: true)
        XCTAssertEqual(model.banner?.text, "Next step →")
        XCTAssertEqual(model.gestureFeedbackCount, 1)
    }

    func testTimerGesturesOnStepWithoutTimerGiveNegativeBanner() {
        let model = makeModel()
        model.perform(.startTimer, viaGesture: true)
        XCTAssertEqual(model.banner?.isPositive, false)
        XCTAssertNil(model.currentTimer)
    }

    func testStartPauseResumeTimerOnCurrentStep() {
        let model = makeModel()
        model.perform(.nextStep, viaGesture: false)

        model.perform(.startTimer, viaGesture: true)
        XCTAssertEqual(model.banner?.text, "Timer started")
        now += 10
        model.perform(.pauseTimer, viaGesture: true)
        XCTAssertEqual(model.banner?.text, "Timer paused")
        XCTAssertEqual(model.currentTimer?.state, .paused(remaining: 20))

        model.perform(.startTimer, viaGesture: true)
        XCTAssertEqual(model.banner?.text, "Timer resumed")
    }

    func testTimerKeepsRunningOnOtherStepsAndFinishes() {
        let model = makeModel()
        model.perform(.nextStep, viaGesture: false)
        model.perform(.startTimer, viaGesture: false)
        model.perform(.nextStep, viaGesture: false)

        XCTAssertEqual(model.backgroundTimers.map(\.stepIndex), [1])

        now += 31
        model.tick()
        XCTAssertEqual(model.timerFinishedCount, 1)
        XCTAssertEqual(model.banner?.text, "Step 2 timer done!")

        model.tick()
        XCTAssertEqual(model.timerFinishedCount, 1, "A finished timer must alert only once")
    }

    func testToggleTimerFromTouch() {
        let model = makeModel()
        model.perform(.nextStep, viaGesture: false)
        model.toggleTimer()
        XCTAssertEqual(model.currentTimer?.isRunning, true)
        model.toggleTimer()
        XCTAssertEqual(model.currentTimer?.isRunning, false)
    }

    func testGestureEventsDriveNavigationAndTimer() {
        let model = makeModel()
        model.handle(.gesture(RecognizedGesture(type: .swipeLeft, timestamp: 1, confidence: 0.9)))
        XCTAssertEqual(model.currentIndex, 1)
        XCTAssertEqual(model.lastGesture?.type, .swipeLeft)
        XCTAssertEqual(model.gestureFeedbackCount, 1)

        model.handle(.gesture(RecognizedGesture(type: .openPalm, timestamp: 3, confidence: 0.9)))
        XCTAssertEqual(model.currentTimer?.isRunning, true)

        model.handle(.gesture(RecognizedGesture(type: .fist, timestamp: 5, confidence: 0.9)))
        XCTAssertEqual(model.currentTimer?.isRunning, false)

        model.handle(.gesture(RecognizedGesture(type: .swipeRight, timestamp: 7, confidence: 0.9)))
        XCTAssertEqual(model.currentIndex, 0)
        XCTAssertEqual(model.banner?.text, "← Previous step")
    }

    func testFrameEventsUpdateLiveStats() {
        let model = makeModel()
        model.handle(.started)
        XCTAssertEqual(model.cameraStatus, .running)
        for index in 0..<30 {
            model.handle(.frame(FrameSample(hand: nil, timestamp: Double(index) / 30, latencyMs: 10, droppedFrames: 0)))
        }
        XCTAssertEqual(model.processedFrameRate, 30, accuracy: 1)
        XCTAssertEqual(model.averageLatencyMs, 10, accuracy: 0.001)

        model.handle(.failed("boom"))
        XCTAssertEqual(model.cameraStatus, .unavailable("boom"))
    }
}
