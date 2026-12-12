import XCTest
@testable import recipe_gesture

/// Records what the service publishes instead of talking to a broker.
final class FakeTransport: MQTTTransport {
    private(set) var published: [MQTTMessage] = []
    private var nextPacketID: UInt16 = 0

    func start() -> AsyncStream<MQTTClientEvent> { AsyncStream { _ in } }
    func stop() {}

    func publish(_ message: MQTTMessage) -> UInt16? {
        published.append(message)
        nextPacketID += 1
        return nextPacketID
    }
}

@MainActor
final class SmartHomeServiceTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 1_000)
    private var transport: FakeTransport!
    private var service: SmartHomeService!

    override func setUp() {
        super.setUp()
        transport = FakeTransport()
        service = SmartHomeService(clock: { [unowned self] in self.now })
        service.attach(transport)
    }

    private func receive(_ topic: String, _ payload: String) {
        service.handle(.message(MQTTMessage(topic: topic, payload: Data(payload.utf8), qos: .atLeastOnce, retain: true)))
    }

    private func addLight(online: Bool = true) {
        receive("hfc/kitchen/light/config", #"{"id":"light","name":"Kitchen light","kind":"light","level":true,"confirm":false,"order":1}"#)
        receive("hfc/kitchen/light/state", #"{"on":false,"level":0}"#)
        receive("hfc/kitchen/light/availability", online ? "online" : "offline")
    }

    private func decodeCommand(_ message: MQTTMessage) throws -> DeviceCommand {
        try JSONDecoder().decode(DeviceCommand.self, from: message.payload)
    }

    // MARK: - Discovery

    func testDevicesAppearFromRetainedConfigInAnyOrder() {
        // State and availability arrive before the config.
        receive("hfc/kitchen/fan/state", #"{"on":true,"level":40}"#)
        receive("hfc/kitchen/fan/availability", "online")
        receive("hfc/kitchen/fan/config", #"{"id":"fan","name":"Extractor fan","kind":"fan","level":true,"confirm":false,"order":2}"#)
        addLight()

        XCTAssertEqual(service.devices.map(\.id), ["light", "fan"], "Sorted by order")
        let fan = service.device(id: "fan")
        XCTAssertEqual(fan?.state, DeviceState(on: true, level: 40, rid: nil))
        XCTAssertEqual(fan?.online, true)
        XCTAssertEqual(fan?.statusText, "On · 40%")
    }

    func testInvalidMessagesAreIgnored() {
        receive("hfc/kitchen/light/config", "not json")
        receive("hfc/kitchen/light/config", #"{"id":"other","name":"Mismatch","kind":"light","level":false,"confirm":false}"#)
        receive("hfc/kitchen/light/config", #"{"id":"light","name":"","kind":"light","level":false,"confirm":false}"#)
        receive("hfc/kitchen/light/config", #"{"id":"light","name":"Toaster","kind":"toaster","level":false,"confirm":false}"#)
        receive("hfc/kitchen/BAD/config", #"{"id":"BAD","name":"Bad","kind":"light","level":false,"confirm":false}"#)
        receive("hfc/kitchen/big/config", String(repeating: " ", count: 5_000))
        XCTAssertTrue(service.devices.isEmpty)
    }

    func testEmptyRetainedConfigRemovesDevice() {
        addLight()
        receive("hfc/kitchen/light/config", "")
        XCTAssertTrue(service.devices.isEmpty)
    }

    func testLastWillMarksDeviceOffline() {
        addLight()
        receive("hfc/kitchen/light/availability", "offline")
        XCTAssertEqual(service.device(id: "light")?.statusText, "Offline")
    }

    // MARK: - Commands

    func testPowerCommandIsPublishedAsQoS1JSON() throws {
        addLight()
        service.handle(.connected(secure: true))

        XCTAssertTrue(service.setPower(true, deviceID: "light", source: .gesture))

        let message = try XCTUnwrap(transport.published.last)
        XCTAssertEqual(message.topic, "hfc/kitchen/light/set")
        XCTAssertEqual(message.qos, .atLeastOnce)
        XCTAssertFalse(message.retain)
        let command = try decodeCommand(message)
        XCTAssertEqual(command.on, true)
        XCTAssertNil(command.level)
        XCTAssertEqual(service.commands.last?.outcome, .pending)
        XCTAssertEqual(service.commands.last?.source, .gesture)
    }

    func testLevelIsClampedAndImpliesOn() throws {
        addLight()
        service.handle(.connected(secure: true))
        service.setLevel(150, deviceID: "light", source: .touch)
        let command = try decodeCommand(try XCTUnwrap(transport.published.last))
        XCTAssertEqual(command.level, 100)
        XCTAssertEqual(command.on, true)
    }

    func testCommandIsConfirmedByEchoedRequestID() throws {
        addLight()
        service.handle(.connected(secure: true))
        service.setPower(true, deviceID: "light", source: .gesture)
        let rid = try decodeCommand(try XCTUnwrap(transport.published.last)).rid

        now += 0.012
        service.handle(.acknowledged(packetID: 1, roundTripMs: 8))
        now += 0.030
        receive("hfc/kitchen/light/state", #"{"on":true,"level":100,"rid":"\#(rid)"}"#)

        let record = try XCTUnwrap(service.commands.last)
        XCTAssertEqual(record.outcome, .confirmed)
        XCTAssertEqual(record.brokerAckMs, 8)
        XCTAssertEqual(record.roundTripMs ?? 0, 42, accuracy: 0.001)
        XCTAssertEqual(service.device(id: "light")?.lastRoundTripMs ?? 0, 42, accuracy: 0.001)
        XCTAssertNil(service.device(id: "light")?.pendingRequestID)
        XCTAssertEqual(service.device(id: "light")?.isOn, true)
    }

    func testUnconfirmedCommandTimesOut() {
        addLight()
        service.handle(.connected(secure: true))
        service.setPower(true, deviceID: "light", source: .gesture)

        now += 2.0
        service.tick()
        XCTAssertEqual(service.commands.last?.outcome, .pending)

        now += 1.0
        service.tick()
        XCTAssertEqual(service.commands.last?.outcome, .timedOut)
        XCTAssertEqual(service.notice?.text, "Kitchen light didn’t respond.")
        XCTAssertNil(service.device(id: "light")?.pendingRequestID)
    }

    func testBrokerNotAcknowledgingFailsCommand() {
        addLight()
        service.handle(.connected(secure: true))
        service.setPower(true, deviceID: "light", source: .touch)
        service.handle(.publishFailed(packetID: 1))
        XCTAssertEqual(service.commands.last?.outcome, .failed)
        XCTAssertEqual(service.notice?.isError, true)
    }

    func testCommandsAreRefusedWhenDisconnectedOrDeviceOffline() {
        addLight()
        XCTAssertFalse(service.setPower(true, deviceID: "light", source: .touch), "Not connected yet")
        XCTAssertEqual(service.notice?.text, "Not connected to the kitchen hub.")

        service.handle(.connected(secure: true))
        receive("hfc/kitchen/light/availability", "offline")
        XCTAssertFalse(service.setPower(true, deviceID: "light", source: .touch))
        XCTAssertEqual(service.notice?.text, "Kitchen light is offline.")
        XCTAssertTrue(transport.published.isEmpty)
    }

    func testNewerCommandReplacesPendingOne() {
        addLight()
        service.handle(.connected(secure: true))
        service.setPower(true, deviceID: "light", source: .gesture)
        service.setPower(false, deviceID: "light", source: .gesture)
        XCTAssertEqual(service.commands.map(\.outcome), [.superseded, .pending])
    }

    func testLostConnectionMarksDevicesOfflineAndFailsWaitingCommands() {
        addLight()
        service.handle(.connected(secure: true))
        service.setPower(true, deviceID: "light", source: .gesture)

        service.handle(.disconnected(reason: "Wi-Fi lost", willRetry: true))

        XCTAssertEqual(service.device(id: "light")?.online, false, "No hub, no live device state")
        XCTAssertEqual(service.commands.last?.outcome, .failed)
        XCTAssertNil(service.device(id: "light")?.pendingRequestID)
        XCTAssertEqual(service.notice?.isError, true)

        // Retained availability brings it back after reconnecting.
        service.handle(.connected(secure: true))
        receive("hfc/kitchen/light/availability", "online")
        XCTAssertEqual(service.device(id: "light")?.online, true)
    }

    func testDeliberateDisconnectIsQuiet() {
        addLight()
        service.handle(.connected(secure: true))
        service.setPower(true, deviceID: "light", source: .touch)
        service.disconnect()
        XCTAssertEqual(service.status, .disconnected)
        XCTAssertEqual(service.commands.last?.outcome, .failed)
        XCTAssertNil(service.notice, "Going to the background is not an error")
        now += 5
        service.tick()
        XCTAssertNil(service.notice, "No late 'didn't respond' for a command already closed")
    }

    // MARK: - Connection status

    func testConnectionStatusFollowsClientEvents() {
        service.handle(.connecting(attempt: 1))
        XCTAssertEqual(service.status, .connecting(attempt: 1))
        service.handle(.connected(secure: true))
        XCTAssertTrue(service.isConnected)
        service.handle(.disconnected(reason: "Connection refused", willRetry: true))
        XCTAssertEqual(service.status, .offline("Connection refused"))
        service.handle(.disconnected(reason: "Wrong username or password", willRetry: false))
        XCTAssertEqual(service.status, .failed("Wrong username or password"))
    }
}
