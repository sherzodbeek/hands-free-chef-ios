import Network
import XCTest
@testable import recipe_gesture

/// End-to-end tests against the real kitchen simulator (broker + devices) on this Mac.
///
/// Skipped unless the broker password is given, so normal test runs need no network:
///
///     ./simulator/run.sh            # in another terminal
///     TEST_RUNNER_HFC_MQTT_PASSWORD=<hfc-app password> xcodebuild test …
///
/// (xcodebuild passes TEST_RUNNER_-prefixed variables to the tests without the prefix.)
@MainActor
final class MQTTIntegrationTests: XCTestCase {
    private var password: String!
    private var service: SmartHomeService?

    override func setUpWithError() throws {
        guard let password = ProcessInfo.processInfo.environment["HFC_MQTT_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_HFC_MQTT_PASSWORD and start ./simulator/run.sh to run the integration tests.")
        }
        self.password = password
    }

    override func tearDown() {
        service?.disconnect()
        service = nil
        super.tearDown()
    }

    private func makeService(password: String, pinnedCA: SecCertificate?) -> SmartHomeService {
        let options = MQTTConnectOptions(clientID: "hfc-test-\(SmartHomeService.makeRequestID())", username: "hfc-app", password: password, keepAlive: 30)
        let client = MQTTClient(configuration: MQTTClient.Configuration(
            endpoint: .hostPort(host: "127.0.0.1", port: 8883),
            useTLS: true,
            pinnedCA: pinnedCA,
            tlsServerName: BrokerSettings.tlsServerName,
            options: options,
            subscriptions: KitchenTopics.subscriptions
        ))
        let service = SmartHomeService()
        service.attach(client)
        self.service = service
        return service
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool, _ message: String) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out: \(message)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func testCommandRoundTripOverPinnedTLS() async throws {
        let ca = try XCTUnwrap(BrokerSettings.loadPinnedCA(), "Run ./simulator/setup.sh so the CA is bundled")
        let service = makeService(password: password, pinnedCA: ca)

        try await waitUntil({ service.status == .connected(secure: true) }, "connect over TLS")
        try await waitUntil({ service.devices.count == 5 && service.devices.allSatisfy(\.online) }, "discover 5 online devices")
        XCTAssertEqual(service.devices.map(\.id), ["light", "fan", "oven", "kettle", "blinds"])

        XCTAssertTrue(service.setLevel(35, deviceID: "fan", source: .touch))
        try await waitUntil({ service.commands.last?.outcome == .confirmed }, "fan confirms the command")
        XCTAssertEqual(service.device(id: "fan")?.state?.level, 35)
        XCTAssertEqual(service.device(id: "fan")?.isOn, true)
        let record = try XCTUnwrap(service.commands.last)
        XCTAssertNotNil(record.brokerAckMs)
        XCTAssertLessThan(record.roundTripMs ?? .infinity, 1_000)

        XCTAssertTrue(service.setPower(false, deviceID: "fan", source: .touch))
        try await waitUntil({ service.device(id: "fan")?.isOn == false }, "fan turns off")
    }

    func testWrongPasswordStopsRetrying() async throws {
        let service = makeService(password: "definitely-wrong", pinnedCA: BrokerSettings.loadPinnedCA())
        try await waitUntil({ if case .failed = service.status { return true }; return false }, "permanent failure")
        XCTAssertEqual(service.status, .failed("Not authorised"))
    }

    func testBrokerIsRejectedWithoutThePinnedCA() async throws {
        // System trust only: our private CA is not trusted, so TLS must fail.
        let service = makeService(password: password, pinnedCA: nil)
        try await waitUntil({ if case .offline = service.status { return true }; return false }, "TLS rejected")
        guard case .offline(let reason) = service.status else { return XCTFail("Expected offline") }
        XCTAssertTrue(reason.contains("Secure connection failed"), reason)
        XCTAssertTrue(service.devices.isEmpty, "No data may arrive over an untrusted connection")
    }
}
