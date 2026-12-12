import Foundation
import Network
import os
import Security

/// Everything the smart-home layer needs from an MQTT connection. `MQTTClient` is the real
/// one; tests use a fake.
nonisolated protocol MQTTTransport: AnyObject {
    func start() -> AsyncStream<MQTTClientEvent>
    func stop()
    /// QoS 1 messages published while offline are queued and sent after reconnecting.
    @discardableResult func publish(_ message: MQTTMessage) -> UInt16?
}

nonisolated enum MQTTClientEvent: Sendable, Equatable {
    case connecting(attempt: Int)
    case connected(secure: Bool)
    /// `willRetry` is false after a permanent error such as wrong credentials.
    case disconnected(reason: String, willRetry: Bool)
    case message(MQTTMessage)
    /// The broker acknowledged a QoS 1 publish.
    case acknowledged(packetID: UInt16, roundTripMs: Double)
    /// A QoS 1 publish was not acknowledged after every retry.
    case publishFailed(packetID: UInt16)
}

/// MQTT 3.1.1 client on Apple's Network framework (`NWConnection`), with optional TLS.
///
/// Reliability features:
/// - **Keep-alive:** sends PINGREQ every `keepAlive / 2` seconds and drops the connection if the
///   broker is silent for `keepAlive * 1.5` seconds (a dead Wi-Fi link is noticed within ~45 s).
/// - **QoS 1 delivery:** unacknowledged publishes are resent (with the DUP flag) up to 3 times;
///   publishes made while offline are queued (at most 50) and sent after reconnecting.
/// - **Message lifetime:** with `messageTimeToLive` set, a publish older than that is never
///   queued, retried or resent after a reconnect. A device command must not run long after the
///   user was told it failed (e.g. an oven switching on half a minute late).
/// - **Reconnect:** exponential back-off 1, 2, 4, 8, 16, 30 s with ±20 % jitter, unless the
///   broker refused the credentials (retrying cannot help, so it stops and reports why).
///
/// All state lives on one private serial queue.
nonisolated final class MQTTClient: MQTTTransport, @unchecked Sendable {
    struct Configuration {
        var endpoint: NWEndpoint
        var useTLS: Bool
        /// When set, the broker's certificate must chain to this CA (certificate pinning) and
        /// carry `tlsServerName`. When nil, the system's trusted CAs are used.
        var pinnedCA: SecCertificate?
        var tlsServerName: String
        var options: MQTTConnectOptions
        var subscriptions: [MQTTSubscription]
        /// QoS 1 publishes older than this are dropped instead of being (re)sent; nil keeps them.
        var messageTimeToLive: TimeInterval? = nil
    }

    private static let logger = Logger(subsystem: "aut.recipe-gesture", category: "MQTT")
    private static let backoffSeconds: [Double] = [1, 2, 4, 8, 16, 30]
    /// Without a time-to-live, resend every 5 s; with one, retry three times within it.
    private var retryInterval: TimeInterval {
        configuration.messageTimeToLive.map { max(0.5, $0 / 3) } ?? 5
    }
    private static let maxAttempts = 3
    private static let maxQueued = 50
    private static let connackTimeout: TimeInterval = 10

    private let configuration: Configuration
    private let queue = DispatchQueue(label: "HandsFreeChef.mqtt")

    // Queue-confined state.
    private var connection: NWConnection?
    private var parser = MQTTFrameParser()
    private var continuation: AsyncStream<MQTTClientEvent>.Continuation?
    private var isRunning = false
    private var isSessionOpen = false
    private var attempt = 0
    private var nextPacketID: UInt16 = 0
    private var inflight: [UInt16: Inflight] = [:]
    private var queued: [(message: MQTTMessage, queuedAt: Date)] = []
    private var lastReceived = Date()
    private var timer: DispatchSourceTimer?
    private var lastPing = Date.distantPast
    private var connectStarted = Date()

    private struct Inflight {
        let message: MQTTMessage
        var sentAt: Date
        let firstSentAt: Date
        var attempts: Int
    }

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    // MARK: - MQTTTransport

    func start() -> AsyncStream<MQTTClientEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: MQTTClientEvent.self, bufferingPolicy: .bufferingNewest(256))
        continuation.onTermination = { [weak self] _ in self?.stop() }
        queue.async { [self] in
            self.continuation = continuation
            isRunning = true
            attempt = 0
            startTimer()
            connect()
        }
        return stream
    }

    func stop() {
        queue.async { [self] in
            guard isRunning else { return }
            isRunning = false
            if isSessionOpen { send(.disconnect) }
            closeConnection()
            timer?.cancel()
            timer = nil
            continuation?.finish()
            continuation = nil
        }
    }

    @discardableResult
    func publish(_ message: MQTTMessage) -> UInt16? {
        queue.sync {
            guard message.qos == .atLeastOnce else {
                if isSessionOpen { send(.publish(message, packetID: nil, dup: false)) }
                return nil
            }
            guard isSessionOpen else {
                if queued.count >= Self.maxQueued { queued.removeFirst() }
                queued.append((message, Date()))
                return nil
            }
            return sendQoS1(message)
        }
    }

    // MARK: - Connection

    private func connect() {
        guard isRunning else { return }
        attempt += 1
        emit(.connecting(attempt: attempt))
        parser = MQTTFrameParser()
        connectStarted = Date()

        let parameters: NWParameters
        if configuration.useTLS {
            parameters = NWParameters(tls: makeTLSOptions(), tcp: NWProtocolTCP.Options())
        } else {
            parameters = .tcp
        }
        let connection = NWConnection(to: configuration.endpoint, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state, of: connection)
        }
        connection.start(queue: queue)
    }

    private func handle(_ state: NWConnection.State, of connection: NWConnection) {
        guard connection === self.connection else { return }
        switch state {
        case .ready:
            lastReceived = Date()
            receive(on: connection)
            send(.connect(configuration.options))
        case .waiting(let error):
            // e.g. connection refused or no route: don't wait for the network to change, retry on our schedule.
            dropConnection(reason: Self.describe(error), retry: true)
        case .failed(let error):
            dropConnection(reason: Self.describe(error), retry: true)
        default:
            break
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self, connection === self.connection else { return }
            if let data, !data.isEmpty {
                lastReceived = Date()
                do {
                    for packet in try parser.append(data) {
                        handle(packet)
                    }
                } catch {
                    dropConnection(reason: "Protocol error: \(error.localizedDescription)", retry: true)
                    return
                }
            }
            if let error {
                dropConnection(reason: Self.describe(error), retry: true)
            } else if isComplete {
                dropConnection(reason: "The broker closed the connection", retry: true)
            } else {
                receive(on: connection)
            }
        }
    }

    private func handle(_ packet: MQTTPacket) {
        switch packet {
        case .connack(_, let code):
            guard code == 0 else {
                let reason = MQTTConnectReturnCode.describe(code)
                dropConnection(reason: reason, retry: !MQTTConnectReturnCode.isPermanent(code))
                return
            }
            isSessionOpen = true
            attempt = 0
            emit(.connected(secure: configuration.useTLS))
            if !configuration.subscriptions.isEmpty {
                send(.subscribe(packetID: makePacketID(), subscriptions: configuration.subscriptions))
            }
            // Resend unacknowledged QoS 1 publishes, then anything queued while offline.
            let now = Date()
            for (id, entry) in inflight.sorted(by: { $0.key < $1.key }) {
                if isExpired(entry.firstSentAt, now: now) {
                    inflight[id] = nil
                    emit(.publishFailed(packetID: id))
                } else {
                    send(.publish(entry.message, packetID: id, dup: true))
                    inflight[id]?.sentAt = now
                }
            }
            let pending = queued
            queued.removeAll()
            for item in pending where !isExpired(item.queuedAt, now: now) {
                _ = sendQoS1(item.message)
            }

        case .publish(let message, let packetID, _):
            if message.qos == .atLeastOnce, let packetID {
                send(.puback(packetID: packetID))
            }
            emit(.message(message))

        case .puback(let packetID):
            if let entry = inflight.removeValue(forKey: packetID) {
                emit(.acknowledged(packetID: packetID, roundTripMs: Date().timeIntervalSince(entry.firstSentAt) * 1000))
            }

        case .suback(_, let codes):
            if codes.contains(0x80) {
                Self.logger.error("The broker refused a subscription: \(codes, privacy: .public)")
            }

        case .pingresp:
            break

        case .connect, .subscribe, .pingreq, .disconnect:
            dropConnection(reason: "Unexpected packet from the broker", retry: true)
        }
    }

    private func dropConnection(reason: String, retry: Bool) {
        guard connection != nil else { return }
        Self.logger.info("MQTT disconnected: \(reason, privacy: .public)")
        closeConnection()
        let willRetry = retry && isRunning
        emit(.disconnected(reason: reason, willRetry: willRetry))
        guard willRetry else { return }
        // attempt is 0 right after a successful session, 1 after the first failed try, …
        let index = min(max(attempt, 1), Self.backoffSeconds.count) - 1
        let base = Self.backoffSeconds[index]
        let delay = base * Double.random(in: 0.8...1.2)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, isRunning, connection == nil else { return }
            connect()
        }
    }

    private func closeConnection() {
        isSessionOpen = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    // MARK: - Sending

    private func sendQoS1(_ message: MQTTMessage) -> UInt16 {
        let id = makePacketID()
        let now = Date()
        inflight[id] = Inflight(message: message, sentAt: now, firstSentAt: now, attempts: 1)
        send(.publish(message, packetID: id, dup: false))
        return id
    }

    private func send(_ packet: MQTTPacket) {
        guard let connection else { return }
        do {
            let data = try MQTTEncoder.encode(packet)
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.dropConnection(reason: Self.describe(error), retry: true)
                }
            })
        } catch {
            Self.logger.error("Could not encode MQTT packet: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func makePacketID() -> UInt16 {
        nextPacketID = nextPacketID == UInt16.max ? 1 : nextPacketID + 1
        return nextPacketID
    }

    // MARK: - Timer: keep-alive, CONNACK timeout, QoS 1 retries

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        let now = Date()
        guard connection != nil else { return }

        if !isSessionOpen {
            if now.timeIntervalSince(connectStarted) > Self.connackTimeout {
                dropConnection(reason: "The broker did not answer in time", retry: true)
            }
            return
        }

        let keepAlive = Double(configuration.options.keepAlive)
        if now.timeIntervalSince(lastReceived) > keepAlive * 1.5 {
            dropConnection(reason: "The broker stopped responding", retry: true)
            return
        }
        if now.timeIntervalSince(lastPing) >= keepAlive / 2 {
            lastPing = now
            send(.pingreq)
        }

        for (id, entry) in inflight where isExpired(entry.firstSentAt, now: now) || now.timeIntervalSince(entry.sentAt) >= retryInterval {
            if entry.attempts >= Self.maxAttempts || isExpired(entry.firstSentAt, now: now) {
                inflight[id] = nil
                emit(.publishFailed(packetID: id))
            } else {
                inflight[id]?.attempts += 1
                inflight[id]?.sentAt = now
                send(.publish(entry.message, packetID: id, dup: true))
            }
        }
    }

    private func isExpired(_ since: Date, now: Date) -> Bool {
        guard let ttl = configuration.messageTimeToLive else { return false }
        return now.timeIntervalSince(since) > ttl
    }

    // MARK: - TLS

    private func makeTLSOptions() -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_tls_server_name(options, configuration.tlsServerName)

        if let pinnedCA = configuration.pinnedCA {
            let serverName = configuration.tlsServerName
            sec_protocol_options_set_verify_block(options, { _, trustRef, complete in
                let trust = sec_trust_copy_ref(trustRef).takeRetainedValue()
                complete(MQTTClient.evaluate(trust, anchoredTo: pinnedCA, serverName: serverName))
            }, queue)
        }
        return tls
    }

    /// Accepts the broker only if its certificate chains to our own CA and is issued for
    /// `serverName`. Any other certificate, even one a public CA signed, is rejected.
    static func evaluate(_ trust: SecTrust, anchoredTo ca: SecCertificate, serverName: String) -> Bool {
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, serverName as CFString))
        SecTrustSetAnchorCertificates(trust, [ca] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        var error: CFError?
        let trusted = SecTrustEvaluateWithError(trust, &error)
        if !trusted {
            logger.error("Broker certificate rejected: \(error.map { CFErrorCopyDescription($0) as String } ?? "unknown", privacy: .public)")
        }
        return trusted
    }

    // MARK: - Helpers

    private func emit(_ event: MQTTClientEvent) {
        continuation?.yield(event)
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code) where code == .ECONNREFUSED:
            return "Connection refused: is the broker running?"
        case .tls(let status):
            return "Secure connection failed (TLS error \(status)): check the broker certificate"
        case .dns:
            return "Broker address not found"
        default:
            return error.localizedDescription
        }
    }
}
