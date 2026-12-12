import Foundation
import Network
import Observation

/// The app's view of the smart kitchen: which devices exist, their state, the connection,
/// and the commands sent to them.
///
/// Command flow: the app publishes a `DeviceCommand` with a random request ID (`rid`) to
/// `…/<device>/set` at QoS 1. The broker acknowledges it (PUBACK, "broker ack" time); the
/// device applies it and publishes its new state with the same `rid` ("round trip" time).
/// Only then does the UI show the new state. With no confirmation within 2.5 s, the command
/// is reported as failed.
@Observable
final class SmartHomeService {
    enum ConnectionStatus: Equatable {
        case notConfigured
        /// Closed on purpose (the app went to the background); reconnects when it returns.
        case disconnected
        case searching
        case connecting(attempt: Int)
        case connected(secure: Bool)
        /// Lost or not yet reached; retrying automatically.
        case offline(String)
        /// Will not retry until the settings change (e.g. wrong password).
        case failed(String)
    }

    enum CommandSource: String, Sendable {
        case touch, gesture, automation
    }

    enum CommandOutcome: String, Sendable {
        case pending, confirmed, timedOut = "timed_out", failed
        /// Replaced by a newer command for the same device before it was confirmed (e.g. the
        /// stream of level updates while pinching). Not a failure.
        case superseded
    }

    struct CommandRecord: Identifiable, Equatable {
        let id: String // request ID
        let deviceID: String
        let deviceName: String
        let summary: String
        let source: CommandSource
        let sentAt: Date
        var brokerAckMs: Double?
        var roundTripMs: Double?
        var outcome: CommandOutcome
    }

    struct Notice: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    static let commandTimeout: TimeInterval = 2.5
    static let maxPayloadBytes = 4096
    private static let maxCommandHistory = 1000

    private(set) var status: ConnectionStatus = .notConfigured
    private(set) var devices: [SmartDevice] = []
    private(set) var commands: [CommandRecord] = []
    private(set) var notice: Notice?

    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var transport: MQTTTransport?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var discovery: BrokerDiscovery?
    @ObservationIgnored private var packetToRequest: [UInt16: String] = [:]
    // State or availability that arrived before the device's config (retained messages have no order).
    @ObservationIgnored private var earlyStates: [String: DeviceState] = [:]
    @ObservationIgnored private var earlyAvailability: [String: Bool] = [:]

    init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
    }

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    func device(id: String) -> SmartDevice? {
        devices.first { $0.id == id }
    }

    // MARK: - Connection

    /// Connects with the saved settings, finding the broker with Bonjour if asked to.
    func connect(settings: BrokerSettings) {
        disconnect()
        guard settings.isConfigured else {
            status = .notConfigured
            return
        }
        let password: String?
        do {
            password = try settings.password()
        } catch {
            status = .failed("Could not read the saved password: \(error.localizedDescription)")
            return
        }
        let options = MQTTConnectOptions(
            clientID: "hfc-app-\(Self.makeRequestID())",
            username: settings.username,
            password: password,
            keepAlive: 30,
            cleanSession: true
        )
        let pinnedCA = settings.useTLS ? BrokerSettings.loadPinnedCA() : nil
        let makeClient = { (endpoint: NWEndpoint) in
            MQTTClient(configuration: MQTTClient.Configuration(
                endpoint: endpoint,
                useTLS: settings.useTLS,
                pinnedCA: pinnedCA,
                tlsServerName: BrokerSettings.tlsServerName,
                options: options,
                subscriptions: KitchenTopics.subscriptions,
                // A command the app already reported as failed must never run later.
                messageTimeToLive: Self.commandTimeout
            ))
        }

        if settings.autoDiscover {
            status = .searching
            let discovery = BrokerDiscovery(serviceType: BrokerSettings.bonjourServiceType)
            self.discovery = discovery
            discovery.start(onFound: { [weak self] endpoint in
                guard let self, self.discovery === discovery else { return }
                self.discovery = nil
                self.attach(makeClient(endpoint))
            }, onProblem: { [weak self] problem in
                guard let self, self.discovery === discovery else { return }
                // Keep browsing: Bonjour resumes by itself once the problem is fixed.
                self.status = .offline(problem)
            })
        } else {
            let host = settings.host.trimmingCharacters(in: .whitespaces)
            let port = NWEndpoint.Port(rawValue: UInt16(clamping: settings.port)) ?? 8883
            attach(makeClient(.hostPort(host: NWEndpoint.Host(host), port: port)))
        }
    }

    /// Starts listening to a transport. Tests pass a fake one.
    func attach(_ transport: MQTTTransport) {
        self.transport = transport
        let events = transport.start()
        eventTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    func disconnect() {
        discovery?.stop()
        discovery = nil
        eventTask?.cancel()
        eventTask = nil
        transport?.stop()
        transport = nil
        packetToRequest.removeAll()
        earlyStates.removeAll()
        earlyAvailability.removeAll()
        status = .disconnected
        markDevicesUnreachable(failPendingCommands: true)
    }

    /// With no connection to the hub, nothing is known about the devices: show them offline
    /// (their retained "online" comes back on reconnect) and end waiting commands.
    private func markDevicesUnreachable(failPendingCommands: Bool) {
        for index in devices.indices {
            devices[index].online = false
        }
        guard failPendingCommands else { return }
        for record in commands where record.outcome == .pending {
            finish(record.id, outcome: .failed)
        }
    }

    // MARK: - Events

    func handle(_ event: MQTTClientEvent) {
        switch event {
        case .connecting(let attempt):
            status = .connecting(attempt: attempt)
        case .connected(let secure):
            status = .connected(secure: secure)
        case .disconnected(let reason, let willRetry):
            status = willRetry ? .offline(reason) : .failed(reason)
            let hadPendingCommands = commands.contains { $0.outcome == .pending }
            markDevicesUnreachable(failPendingCommands: true)
            if hadPendingCommands {
                show("Lost the connection to the kitchen hub; the last command may not have arrived.", isError: true)
            }
        case .message(let message):
            handle(message)
        case .acknowledged(let packetID, let roundTripMs):
            guard let rid = packetToRequest.removeValue(forKey: packetID),
                  let index = commands.lastIndex(where: { $0.id == rid }) else { return }
            commands[index].brokerAckMs = roundTripMs
        case .publishFailed(let packetID):
            guard let rid = packetToRequest.removeValue(forKey: packetID) else { return }
            finish(rid, outcome: .failed)
            show("The kitchen hub did not receive the command.", isError: true)
        }
    }

    private func handle(_ message: MQTTMessage) {
        guard let (deviceID, channel) = KitchenTopics.parse(message.topic),
              message.payload.count <= Self.maxPayloadBytes else { return }
        switch channel {
        case .config:
            handleConfig(message.payload, deviceID: deviceID)
        case .state:
            guard let state = try? JSONDecoder().decode(DeviceState.self, from: message.payload) else { return }
            handleState(state, deviceID: deviceID)
        case .availability:
            let online = String(decoding: message.payload, as: UTF8.self) == "online"
            if let index = devices.firstIndex(where: { $0.id == deviceID }) {
                devices[index].online = online
            } else {
                earlyAvailability[deviceID] = online
            }
        case .set:
            break // the app's own commands are not subscribed to
        }
    }

    private func handleConfig(_ payload: Data, deviceID: String) {
        // An empty retained message deletes the device.
        guard !payload.isEmpty else {
            devices.removeAll { $0.id == deviceID }
            return
        }
        guard let config = try? JSONDecoder().decode(DeviceConfig.self, from: payload),
              config.id == deviceID,
              (1...40).contains(config.name.count) else { return }
        if let index = devices.firstIndex(where: { $0.id == deviceID }) {
            devices[index].config = config
        } else {
            guard devices.count < KitchenTopics.maxDevices else { return }
            devices.append(SmartDevice(
                config: config,
                state: earlyStates.removeValue(forKey: deviceID),
                online: earlyAvailability.removeValue(forKey: deviceID) ?? false
            ))
        }
        devices.sort { ($0.config.order ?? Int.max, $0.config.name) < ($1.config.order ?? Int.max, $1.config.name) }
    }

    private func handleState(_ incoming: DeviceState, deviceID: String) {
        var state = incoming
        if let level = state.level { state.level = min(100, max(0, level)) }
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else {
            earlyStates[deviceID] = state
            return
        }
        devices[index].state = state
        if let rid = state.rid, devices[index].pendingRequestID == rid {
            devices[index].pendingRequestID = nil
            if let record = commands.last(where: { $0.id == rid }) {
                let roundTrip = clock().timeIntervalSince(record.sentAt) * 1000
                devices[index].lastRoundTripMs = roundTrip
                finish(rid, outcome: .confirmed, roundTripMs: roundTrip)
            }
        }
    }

    // MARK: - Commands

    @discardableResult
    func setPower(_ on: Bool, deviceID: String, source: CommandSource) -> Bool {
        send(.power(on, rid: Self.makeRequestID()), to: deviceID, summary: on ? "on" : "off", source: source)
    }

    @discardableResult
    func setLevel(_ level: Int, deviceID: String, source: CommandSource) -> Bool {
        let clamped = min(100, max(0, level))
        return send(.level(clamped, rid: Self.makeRequestID()), to: deviceID, summary: "level \(clamped)", source: source)
    }

    /// Blinks a light (e.g. when a recipe timer ends); the light returns to its previous state.
    @discardableResult
    func flash(deviceID: String) -> Bool {
        send(.flash(rid: Self.makeRequestID()), to: deviceID, summary: "flash", source: .automation)
    }

    private func send(_ command: DeviceCommand, to deviceID: String, summary: String, source: CommandSource) -> Bool {
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else { return false }
        let name = devices[index].config.name
        guard isConnected, let transport else {
            show("Not connected to the kitchen hub.", isError: true)
            return false
        }
        guard devices[index].online else {
            show("\(name) is offline.", isError: true)
            return false
        }
        let payload: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            payload = try encoder.encode(command)
        } catch {
            show("Could not encode the command: \(error.localizedDescription)", isError: true)
            return false
        }

        // A newer command replaces an unconfirmed older one for the same device.
        if let previous = devices[index].pendingRequestID {
            finish(previous, outcome: .superseded)
        }
        let record = CommandRecord(
            id: command.rid, deviceID: deviceID, deviceName: name, summary: summary,
            source: source, sentAt: clock(), outcome: .pending
        )
        commands.append(record)
        if commands.count > Self.maxCommandHistory {
            commands.removeFirst(commands.count - Self.maxCommandHistory)
        }
        devices[index].pendingRequestID = command.rid
        let message = MQTTMessage(topic: KitchenTopics.topic(deviceID, .set), payload: payload, qos: .atLeastOnce)
        if let packetID = transport.publish(message) {
            packetToRequest[packetID] = command.rid
        }
        return true
    }

    /// Expires commands the device never confirmed. Call regularly (the views do, 4× a second).
    func tick() {
        let now = clock()
        for record in commands where record.outcome == .pending && now.timeIntervalSince(record.sentAt) > Self.commandTimeout {
            finish(record.id, outcome: .timedOut)
            show("\(record.deviceName) didn’t respond.", isError: true)
        }
    }

    func clearNotice(id: Notice.ID) {
        if notice?.id == id { notice = nil }
    }

    func clearCommandHistory() {
        commands.removeAll()
    }

    private func finish(_ rid: String, outcome: CommandOutcome, roundTripMs: Double? = nil) {
        if let index = commands.lastIndex(where: { $0.id == rid }) {
            commands[index].outcome = outcome
            commands[index].roundTripMs = roundTripMs
        }
        if outcome != .confirmed, let index = devices.firstIndex(where: { $0.pendingRequestID == rid }) {
            devices[index].pendingRequestID = nil
        }
    }

    private func show(_ text: String, isError: Bool) {
        notice = Notice(text: text, isError: isError)
    }

    static func makeRequestID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }
}

/// Finds the kitchen hub on the local network with Bonjour (`_mqtt._tcp`), so nobody has to
/// type an IP address. iOS asks the user for local-network permission the first time.
final class BrokerDiscovery {
    private let browser: NWBrowser
    private var found = false

    init(serviceType: String) {
        browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: NWParameters())
    }

    /// - Parameters:
    ///   - onFound: called once, with the first hub found.
    ///   - onProblem: called when browsing can't proceed (e.g. Local Network access denied).
    func start(onFound: @escaping (NWEndpoint) -> Void, onProblem: @escaping (String) -> Void) {
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, !found, let result = results.first else { return }
            found = true
            browser.cancel()
            Task { @MainActor in onFound(result.endpoint) }
        }
        browser.stateUpdateHandler = { state in
            let error: NWError
            switch state {
            case .waiting(let e), .failed(let e): error = e
            default: return
            }
            let message = Self.describe(error)
            Task { @MainActor in onProblem(message) }
        }
        browser.start(queue: .main)
    }

    func stop() {
        browser.cancel()
    }

    private static func describe(_ error: NWError) -> String {
        // kDNSServiceErr_PolicyDenied: the user declined (or hasn't yet allowed) Local Network access.
        if case .dns(let code) = error, code == -65570 {
            return "Allow Local Network access: Settings → Privacy & Security → Local Network → HandsFree Chef."
        }
        return "Can’t search this network for the hub (\(error.localizedDescription)). Enter the Mac’s address in Settings."
    }
}
