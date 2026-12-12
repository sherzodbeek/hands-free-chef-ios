import Foundation

// MQTT 3.1.1 (OASIS standard) packet model, encoder and decoder.
//
// Only what a client needs: CONNECT, CONNACK, PUBLISH, PUBACK, SUBSCRIBE, SUBACK,
// PINGREQ, PINGRESP and DISCONNECT. Pure value code with no networking, so every byte
// layout is unit-tested in MQTTPacketTests.
//
// Every packet starts with a fixed header:
//   byte 1:   packet type (high 4 bits) + flags (low 4 bits)
//   byte 2…5: "remaining length", the number of bytes that follow, as a variable-length
//             integer: 7 bits per byte, the high bit set when another byte follows.

nonisolated enum MQTTQoS: UInt8, Sendable {
    /// Fire and forget: the message may be lost.
    case atMostOnce = 0
    /// Delivered at least once: resent until the receiver acknowledges it with PUBACK.
    case atLeastOnce = 1
}

nonisolated struct MQTTMessage: Equatable, Sendable {
    var topic: String
    var payload: Data
    var qos: MQTTQoS = .atMostOnce
    /// The broker keeps the last retained message per topic and sends it to new subscribers.
    var retain = false
}

nonisolated struct MQTTSubscription: Equatable, Sendable {
    /// May contain the wildcards `+` (one level) and `#` (all remaining levels).
    var topicFilter: String
    var qos: MQTTQoS
}

nonisolated struct MQTTConnectOptions: Equatable, Sendable {
    var clientID: String
    var username: String?
    var password: String?
    /// Seconds; the client must send something at least this often.
    var keepAlive: UInt16 = 30
    var cleanSession = true
    /// "Last will": published by the broker if this client disconnects without saying goodbye.
    var will: MQTTMessage?
}

nonisolated enum MQTTPacket: Equatable, Sendable {
    case connect(MQTTConnectOptions)
    case connack(sessionPresent: Bool, returnCode: UInt8)
    case publish(MQTTMessage, packetID: UInt16?, dup: Bool)
    case puback(packetID: UInt16)
    case subscribe(packetID: UInt16, subscriptions: [MQTTSubscription])
    case suback(packetID: UInt16, returnCodes: [UInt8])
    case pingreq
    case pingresp
    case disconnect
}

nonisolated enum MQTTCodecError: LocalizedError, Equatable {
    case malformedRemainingLength
    case packetTooLarge(Int)
    case truncated(String)
    case unsupportedPacketType(UInt8)
    case invalidString
    case missingPacketID

    var errorDescription: String? {
        switch self {
        case .malformedRemainingLength: return "MQTT packet has a malformed length field."
        case .packetTooLarge(let size): return "MQTT packet of \(size) bytes exceeds the limit."
        case .truncated(let what): return "MQTT packet ended early while reading \(what)."
        case .unsupportedPacketType(let type): return "Unsupported MQTT packet type \(type)."
        case .invalidString: return "MQTT packet contains a string that is not valid UTF-8."
        case .missingPacketID: return "A QoS 1 publish needs a packet identifier."
        }
    }
}

/// CONNACK return codes, MQTT 3.1.1 section 3.2.2.3.
nonisolated enum MQTTConnectReturnCode {
    static func describe(_ code: UInt8) -> String {
        switch code {
        case 0: return "Connection accepted"
        case 1: return "The broker does not support MQTT 3.1.1"
        case 2: return "The broker rejected the client ID"
        case 3: return "The MQTT service is unavailable"
        case 4: return "Wrong username or password"
        case 5: return "Not authorised"
        default: return "Unknown CONNACK code \(code)"
        }
    }

    /// Retrying cannot fix these: the settings must change first.
    static func isPermanent(_ code: UInt8) -> Bool {
        code == 1 || code == 2 || code == 4 || code == 5
    }
}

// MARK: - Encoding

nonisolated enum MQTTEncoder {
    static func encode(_ packet: MQTTPacket) throws -> Data {
        var body = Data()
        let header: UInt8
        switch packet {
        case .connect(let options):
            header = 0x10
            appendString("MQTT", to: &body)
            body.append(4) // protocol level 4 = MQTT 3.1.1
            var flags: UInt8 = 0
            if options.cleanSession { flags |= 0x02 }
            if let will = options.will {
                flags |= 0x04 | (will.qos.rawValue << 3)
                if will.retain { flags |= 0x20 }
            }
            if options.password != nil { flags |= 0x40 }
            if options.username != nil { flags |= 0x80 }
            body.append(flags)
            appendUInt16(options.keepAlive, to: &body)
            appendString(options.clientID, to: &body)
            if let will = options.will {
                appendString(will.topic, to: &body)
                appendBinary(will.payload, to: &body)
            }
            if let username = options.username { appendString(username, to: &body) }
            if let password = options.password { appendBinary(Data(password.utf8), to: &body) }

        case .connack(let sessionPresent, let returnCode):
            header = 0x20
            body.append(sessionPresent ? 1 : 0)
            body.append(returnCode)

        case .publish(let message, let packetID, let dup):
            var flags: UInt8 = message.qos.rawValue << 1
            if dup { flags |= 0x08 }
            if message.retain { flags |= 0x01 }
            header = 0x30 | flags
            appendString(message.topic, to: &body)
            if message.qos != .atMostOnce {
                guard let packetID else { throw MQTTCodecError.missingPacketID }
                appendUInt16(packetID, to: &body)
            }
            body.append(message.payload)

        case .puback(let packetID):
            header = 0x40
            appendUInt16(packetID, to: &body)

        case .subscribe(let packetID, let subscriptions):
            header = 0x82 // the spec requires flags 0b0010
            appendUInt16(packetID, to: &body)
            for subscription in subscriptions {
                appendString(subscription.topicFilter, to: &body)
                body.append(subscription.qos.rawValue)
            }

        case .suback(let packetID, let returnCodes):
            header = 0x90
            appendUInt16(packetID, to: &body)
            body.append(contentsOf: returnCodes)

        case .pingreq:
            header = 0xC0
        case .pingresp:
            header = 0xD0
        case .disconnect:
            header = 0xE0
        }

        var packet = Data([header])
        packet.append(try encodeRemainingLength(body.count))
        packet.append(body)
        return packet
    }

    /// Variable-length integer: 7 bits per byte, least significant group first.
    static func encodeRemainingLength(_ length: Int) throws -> Data {
        guard length >= 0, length <= MQTTLimits.maxRemainingLength else {
            throw MQTTCodecError.packetTooLarge(length)
        }
        var value = length
        var bytes = Data()
        repeat {
            var byte = UInt8(value % 128)
            value /= 128
            if value > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value > 0
        return bytes
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value >> 8))
        data.append(UInt8(value & 0xFF))
    }

    private static func appendString(_ string: String, to data: inout Data) {
        appendBinary(Data(string.utf8), to: &data)
    }

    private static func appendBinary(_ bytes: Data, to data: inout Data) {
        appendUInt16(UInt16(clamping: bytes.count), to: &data)
        data.append(bytes)
    }
}

nonisolated enum MQTTLimits {
    /// Largest value four length bytes can hold (spec maximum).
    static let maxRemainingLength = 268_435_455
    /// What this app accepts from the broker; device messages are tiny JSON documents.
    static let maxIncomingPacketSize = 64 * 1024
}

// MARK: - Decoding

/// Splits a TCP byte stream into MQTT packets. TCP delivers arbitrary chunks, so a packet
/// may arrive in pieces or several packets in one chunk; the parser buffers until a whole
/// packet is available.
nonisolated struct MQTTFrameParser {
    private var buffer = Data()
    let maxPacketSize: Int

    init(maxPacketSize: Int = MQTTLimits.maxIncomingPacketSize) {
        self.maxPacketSize = maxPacketSize
    }

    /// Adds received bytes and returns every complete packet, in order.
    mutating func append(_ data: Data) throws -> [MQTTPacket] {
        buffer.append(data)
        var packets: [MQTTPacket] = []
        while let (header, length, headerSize) = try peekFixedHeader() {
            let total = headerSize + length
            guard total <= maxPacketSize else { throw MQTTCodecError.packetTooLarge(total) }
            guard buffer.count >= total else { break }
            let start = buffer.startIndex
            let body = buffer.subdata(in: (start + headerSize)..<(start + total))
            buffer.removeSubrange(start..<(start + total))
            packets.append(try MQTTDecoder.decode(header: header, body: body))
        }
        return packets
    }

    /// Returns the header byte, remaining length and fixed-header size, or nil if more bytes are needed.
    private func peekFixedHeader() throws -> (UInt8, Int, Int)? {
        guard let header = buffer.first else { return nil }
        var multiplier = 1
        var length = 0
        var index = buffer.startIndex + 1
        for _ in 0..<4 {
            guard index < buffer.endIndex else { return nil }
            let byte = buffer[index]
            length += Int(byte & 0x7F) * multiplier
            index += 1
            if byte & 0x80 == 0 {
                return (header, length, index - buffer.startIndex)
            }
            multiplier *= 128
        }
        throw MQTTCodecError.malformedRemainingLength
    }
}

nonisolated enum MQTTDecoder {
    static func decode(header: UInt8, body: Data) throws -> MQTTPacket {
        var reader = ByteReader(body)
        let type = header >> 4
        let flags = header & 0x0F
        switch type {
        case 1:
            _ = try reader.string("protocol name")
            _ = try reader.byte("protocol level")
            let connectFlags = try reader.byte("connect flags")
            let keepAlive = try reader.uint16("keep alive")
            let clientID = try reader.string("client ID")
            var will: MQTTMessage?
            if connectFlags & 0x04 != 0 {
                let topic = try reader.string("will topic")
                let payload = try reader.binary("will message")
                will = MQTTMessage(
                    topic: topic, payload: payload,
                    qos: MQTTQoS(rawValue: (connectFlags >> 3) & 0x03) ?? .atMostOnce,
                    retain: connectFlags & 0x20 != 0
                )
            }
            let username = connectFlags & 0x80 != 0 ? try reader.string("username") : nil
            let password = connectFlags & 0x40 != 0 ? String(decoding: try reader.binary("password"), as: UTF8.self) : nil
            return .connect(MQTTConnectOptions(
                clientID: clientID, username: username, password: password,
                keepAlive: keepAlive, cleanSession: connectFlags & 0x02 != 0, will: will
            ))
        case 2:
            let ackFlags = try reader.byte("CONNACK flags")
            let code = try reader.byte("CONNACK return code")
            return .connack(sessionPresent: ackFlags & 0x01 != 0, returnCode: code)
        case 3:
            let qos = MQTTQoS(rawValue: (flags >> 1) & 0x03) ?? .atMostOnce
            let topic = try reader.string("topic")
            let packetID: UInt16? = qos == .atMostOnce ? nil : try reader.uint16("packet ID")
            let message = MQTTMessage(topic: topic, payload: reader.remaining(), qos: qos, retain: flags & 0x01 != 0)
            return .publish(message, packetID: packetID, dup: flags & 0x08 != 0)
        case 4:
            return .puback(packetID: try reader.uint16("packet ID"))
        case 8:
            let packetID = try reader.uint16("packet ID")
            var subscriptions: [MQTTSubscription] = []
            while !reader.isAtEnd {
                let filter = try reader.string("topic filter")
                let qos = MQTTQoS(rawValue: try reader.byte("QoS") & 0x03) ?? .atMostOnce
                subscriptions.append(MQTTSubscription(topicFilter: filter, qos: qos))
            }
            return .subscribe(packetID: packetID, subscriptions: subscriptions)
        case 9:
            let packetID = try reader.uint16("packet ID")
            return .suback(packetID: packetID, returnCodes: Array(reader.remaining()))
        case 12:
            return .pingreq
        case 13:
            return .pingresp
        case 14:
            return .disconnect
        default:
            throw MQTTCodecError.unsupportedPacketType(type)
        }
    }
}

private nonisolated struct ByteReader {
    private let data: Data
    private var offset: Int

    init(_ data: Data) {
        self.data = data
        self.offset = data.startIndex
    }

    var isAtEnd: Bool { offset >= data.endIndex }

    mutating func byte(_ what: String) throws -> UInt8 {
        guard offset < data.endIndex else { throw MQTTCodecError.truncated(what) }
        defer { offset += 1 }
        return data[offset]
    }

    mutating func uint16(_ what: String) throws -> UInt16 {
        let high = try byte(what)
        let low = try byte(what)
        return UInt16(high) << 8 | UInt16(low)
    }

    mutating func binary(_ what: String) throws -> Data {
        let length = Int(try uint16(what))
        guard offset + length <= data.endIndex else { throw MQTTCodecError.truncated(what) }
        defer { offset += length }
        return data.subdata(in: offset..<(offset + length))
    }

    mutating func string(_ what: String) throws -> String {
        guard let string = String(data: try binary(what), encoding: .utf8) else {
            throw MQTTCodecError.invalidString
        }
        return string
    }

    mutating func remaining() -> Data {
        defer { offset = data.endIndex }
        return data.subdata(in: offset..<data.endIndex)
    }
}
