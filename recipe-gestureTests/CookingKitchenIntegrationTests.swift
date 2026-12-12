import XCTest
@testable import recipe_gesture

final class MotionStillnessDetectorTests: XCTestCase {
    func testMovementPausesUntilStillForSettleTime() {
        var detector = MotionStillnessDetector()
        XCTAssertFalse(detector.update(acceleration: 0.01, rotation: 0.05, at: 0))
        XCTAssertTrue(detector.update(acceleration: 0.20, rotation: 0.0, at: 1), "Picked up")
        XCTAssertTrue(detector.update(acceleration: 0.01, rotation: 0.0, at: 1.5), "Still settling")
        XCTAssertFalse(detector.update(acceleration: 0.01, rotation: 0.0, at: 1.8), "Still for 0.8 s")
    }

    func testRotationAloneCountsAsMoving() {
        var detector = MotionStillnessDetector()
        XCTAssertTrue(detector.update(acceleration: 0.0, rotation: 1.0, at: 0))
    }
}

/// Cooking mode with a connected smart kitchen: suggestions, the timer light flash and the
/// motion pause.
@MainActor
final class CookingKitchenIntegrationTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 10_000)
    private var transport: FakeTransport!
    private var home: SmartHomeService!

    override func setUp() {
        super.setUp()
        transport = FakeTransport()
        home = SmartHomeService(clock: { [unowned self] in self.now })
        home.attach(transport)
        home.handle(.connected(secure: true))
        addDevice("light", "Kitchen light", kind: "light", level: true, confirm: false)
        addDevice("oven", "Oven", kind: "plug", level: false, confirm: true)
    }

    private func addDevice(_ id: String, _ name: String, kind: String, level: Bool, confirm: Bool) {
        func receive(_ channel: String, _ payload: String) {
            home.handle(.message(MQTTMessage(topic: "hfc/kitchen/\(id)/\(channel)", payload: Data(payload.utf8))))
        }
        receive("config", #"{"id":"\#(id)","name":"\#(name)","kind":"\#(kind)","level":\#(level),"confirm":\#(confirm)}"#)
        receive("state", #"{"on":false}"#)
        receive("availability", "online")
    }

    private func makeModel(steps: [RecipeStep]) -> CookingViewModel {
        let recipe = Recipe(id: "r", title: "R", summary: "", servings: 1, ingredients: ["x"], steps: steps)
        let model = CookingViewModel(recipe: recipe, clock: { [unowned self] in self.now })
        model.kitchen = home
        return model
    }

    private func command() throws -> (topic: String, command: DeviceCommand) {
        let message = try XCTUnwrap(transport.published.last)
        return (message.topic, try JSONDecoder().decode(DeviceCommand.self, from: message.payload))
    }

    private func gesture(_ type: GestureType) -> HandTrackingEvent {
        .gesture(RecognizedGesture(type: type, timestamp: 1, confidence: 0.9))
    }

    func testOvenStepSuggestionAcceptedWithPalm() throws {
        let model = makeModel(steps: [RecipeStep(text: "Preheat the oven to 200 °C.", timerSeconds: 60), RecipeStep(text: "Serve.")])
        model.tick()
        XCTAssertEqual(model.suggestion, .turnOnOven(stepIndex: 0))

        model.handle(gesture(.openPalm))

        XCTAssertNil(model.suggestion)
        XCTAssertEqual(try command().topic, "hfc/kitchen/oven/set")
        XCTAssertEqual(try command().command.on, true)
        XCTAssertEqual(model.currentTimer?.isRunning, false, "The palm went to the suggestion, not the timer")
        XCTAssertEqual(model.banner?.text, "Oven on")
    }

    func testFistDismissesSuggestionForThisStep() {
        let model = makeModel(steps: [RecipeStep(text: "Bake for 20 minutes."), RecipeStep(text: "Cool.")])
        model.tick()
        model.handle(gesture(.fist))
        XCTAssertNil(model.suggestion)
        XCTAssertTrue(transport.published.isEmpty)
        model.tick()
        XCTAssertNil(model.suggestion, "Stays dismissed on this step")
    }

    func testNoSuggestionsWhenDisabledOrDisconnected() {
        let model = makeModel(steps: [RecipeStep(text: "Preheat the oven."), RecipeStep(text: "Serve.")])
        model.suggestionsEnabled = false
        model.tick()
        XCTAssertNil(model.suggestion)

        model.suggestionsEnabled = true
        home.handle(.disconnected(reason: "gone", willRetry: true))
        model.tick()
        XCTAssertNil(model.suggestion)
    }

    func testDarkKitchenSuggestsLight() throws {
        let model = makeModel(steps: [RecipeStep(text: "Chop the onions."), RecipeStep(text: "Serve.")])
        for second in 0...4 {
            now = Date(timeIntervalSinceReferenceDate: 10_000 + Double(second))
            model.handle(.frame(FrameSample(hand: nil, timestamp: Double(second), latencyMs: 10, droppedFrames: 0, sceneBrightness: -2)))
            model.tick()
        }
        XCTAssertEqual(model.suggestion, .turnOnLight)
        model.acceptSuggestion(viaGesture: false)
        XCTAssertEqual(try command().topic, "hfc/kitchen/light/set")
    }

    func testFinishedTimerFlashesTheLight() throws {
        let model = makeModel(steps: [RecipeStep(text: "Simmer.", timerSeconds: 10), RecipeStep(text: "Serve.")])
        model.perform(.startTimer, viaGesture: false)
        now += 11
        model.tick()
        XCTAssertEqual(model.timerFinishedCount, 1)
        XCTAssertEqual(try command().topic, "hfc/kitchen/light/set")
        XCTAssertEqual(try command().command.alert, "flash")
        XCTAssertEqual(home.commands.last?.source, .automation)
    }

    func testGesturesAreIgnoredWhilePhoneMoves() {
        let model = makeModel(steps: [RecipeStep(text: "One."), RecipeStep(text: "Two.")])
        model.gesturesPaused = true
        model.handle(gesture(.swipeLeft))
        XCTAssertEqual(model.currentIndex, 0)
        model.gesturesPaused = false
        model.handle(gesture(.swipeLeft))
        XCTAssertEqual(model.currentIndex, 1)
    }
}
