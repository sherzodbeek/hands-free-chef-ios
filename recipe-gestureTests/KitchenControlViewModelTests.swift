import XCTest
@testable import recipe_gesture

@MainActor
final class KitchenControlViewModelTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 5_000)
    private var transport: FakeTransport!
    private var home: SmartHomeService!
    private var model: KitchenControlViewModel!

    override func setUp() {
        super.setUp()
        transport = FakeTransport()
        home = SmartHomeService(clock: { [unowned self] in self.now })
        home.attach(transport)
        home.handle(.connected(secure: true))
        addDevice("light", "Kitchen light", kind: "light", level: true, confirm: false, order: 1)
        addDevice("fan", "Extractor fan", kind: "fan", level: true, confirm: false, order: 2)
        addDevice("oven", "Oven", kind: "plug", level: false, confirm: true, order: 3)
        model = KitchenControlViewModel(home: home, clock: { [unowned self] in self.now })
    }

    private func addDevice(_ id: String, _ name: String, kind: String, level: Bool, confirm: Bool, order: Int) {
        func receive(_ channel: String, _ payload: String) {
            home.handle(.message(MQTTMessage(topic: "hfc/kitchen/\(id)/\(channel)", payload: Data(payload.utf8))))
        }
        receive("config", #"{"id":"\#(id)","name":"\#(name)","kind":"\#(kind)","level":\#(level),"confirm":\#(confirm),"order":\#(order)}"#)
        receive("state", #"{"on":false,"level":40}"#)
        receive("availability", "online")
    }

    private func lastCommand() throws -> (topic: String, command: DeviceCommand) {
        let message = try XCTUnwrap(transport.published.last)
        return (message.topic, try JSONDecoder().decode(DeviceCommand.self, from: message.payload))
    }

    private func gesture(_ type: GestureType, at time: TimeInterval = 100) -> HandTrackingEvent {
        .gesture(RecognizedGesture(type: type, timestamp: time, confidence: 0.9))
    }

    func testSwipesCycleThroughDevices() {
        XCTAssertEqual(model.selectedDevice?.id, "light")
        model.handle(gesture(.swipeLeft))
        XCTAssertEqual(model.selectedDevice?.id, "fan")
        XCTAssertEqual(model.banner?.text, "Extractor fan →")
        model.handle(gesture(.swipeRight))
        model.handle(gesture(.swipeRight))
        XCTAssertEqual(model.selectedDevice?.id, "oven", "Wraps around")
    }

    func testPalmAndFistSwitchTheSelectedDevice() throws {
        model.handle(gesture(.openPalm))
        XCTAssertEqual(try lastCommand().topic, "hfc/kitchen/light/set")
        XCTAssertEqual(try lastCommand().command.on, true)
        XCTAssertEqual(model.banner?.text, "Kitchen light on")

        model.handle(gesture(.fist))
        XCTAssertEqual(try lastCommand().command.on, false)
        XCTAssertEqual(home.commands.last?.source, .gesture)
    }

    func testOvenNeedsASecondPalmWithinFiveSeconds() throws {
        model.select("oven")
        model.handle(gesture(.openPalm))
        XCTAssertTrue(transport.published.isEmpty, "First palm only asks for confirmation")
        XCTAssertEqual(model.banner?.text, "Oven: hold ✋ again to switch on")

        now += 4
        model.handle(gesture(.openPalm))
        XCTAssertEqual(try lastCommand().topic, "hfc/kitchen/oven/set")
        XCTAssertEqual(try lastCommand().command.on, true)
    }

    func testOvenConfirmationExpires() {
        model.select("oven")
        model.handle(gesture(.openPalm))
        now += 6
        model.handle(gesture(.openPalm))
        XCTAssertTrue(transport.published.isEmpty, "Too late: asks again instead of switching on")
        XCTAssertNotNil(model.pendingConfirmation)
    }

    func testTurningOffNeedsNoConfirmation() throws {
        model.select("oven")
        model.handle(gesture(.fist))
        XCTAssertEqual(try lastCommand().command.on, false)
    }

    func testPinchSetsLevelAndSuppressesGestures() throws {
        // Pinch held at height 0.40, then raised by 0.07 (= +20 %).
        func pinchFrame(_ index: Int, y: Double) -> HandTrackingEvent {
            var joints = SyntheticHand.frame(at: Double(index) / 30, centerY: y).joints
            joints[.indexTip] = JointPoint(x: 0.4, y: y + 0.05, confidence: 0.9)
            joints[.thumbTip] = JointPoint(x: 0.42, y: y + 0.05, confidence: 0.9)
            return .frame(FrameSample(hand: HandFrame(timestamp: Double(index) / 30, joints: joints), timestamp: Double(index) / 30, latencyMs: 10, droppedFrames: 0))
        }
        for index in 0..<4 { model.handle(pinchFrame(index, y: 0.40)) }
        XCTAssertEqual(model.adjustingLevel, 40, "Starts from the light's current level")

        model.handle(gesture(.fist, at: 0.15))
        XCTAssertTrue(transport.published.isEmpty, "Gestures are ignored while pinching")

        now += 0.3
        model.handle(pinchFrame(4, y: 0.47))
        XCTAssertEqual(model.adjustingLevel, 60)
        XCTAssertEqual(try lastCommand().command.level, 60)

        model.handle(.frame(FrameSample(hand: nil, timestamp: 0.2, latencyMs: 10, droppedFrames: 0)))
        XCTAssertNil(model.adjustingLevel)
        XCTAssertEqual(model.banner?.text, "Kitchen light · 60%")

        model.handle(gesture(.fist, at: 0.5))
        XCTAssertEqual(transport.published.count, 1, "Quiet period right after the pinch")
    }

    func testOfflineDeviceShowsWhyNothingHappened() {
        home.handle(.message(MQTTMessage(topic: "hfc/kitchen/light/availability", payload: Data("offline".utf8))))
        model.handle(gesture(.openPalm))
        XCTAssertEqual(model.banner?.text, "Kitchen light is offline.")
        XCTAssertEqual(model.banner?.isPositive, false)
    }

    func testSameLevelIsStillSentToAnotherDevice() throws {
        func pinch(_ index: Int, y: Double) -> HandTrackingEvent {
            var joints = SyntheticHand.frame(at: Double(index) / 30, centerY: y).joints
            joints[.indexTip] = JointPoint(x: 0.4, y: y + 0.05, confidence: 0.9)
            joints[.thumbTip] = JointPoint(x: 0.42, y: y + 0.05, confidence: 0.9)
            return .frame(FrameSample(hand: HandFrame(timestamp: Double(index) / 30, joints: joints), timestamp: Double(index) / 30, latencyMs: 10, droppedFrames: 0))
        }
        let released = HandTrackingEvent.frame(FrameSample(hand: nil, timestamp: 1, latencyMs: 10, droppedFrames: 0))

        // Light: 40 → 60.
        for index in 0..<4 { model.handle(pinch(index, y: 0.40)) }
        model.handle(pinch(4, y: 0.47))
        model.handle(released)
        XCTAssertEqual(try lastCommand().topic, "hfc/kitchen/light/set")

        // Fan (also at 40) → 60: the same value must still be sent, to the fan.
        model.select("fan")
        now += 1
        for index in 10..<14 { model.handle(pinch(index, y: 0.40)) }
        model.handle(pinch(14, y: 0.47))
        model.handle(released)
        XCTAssertEqual(try lastCommand().topic, "hfc/kitchen/fan/set")
        XCTAssertEqual(try lastCommand().command.level, 60)
    }
}
