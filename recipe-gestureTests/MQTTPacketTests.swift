import XCTest
@testable import recipe_gesture

/// Byte layouts checked against the MQTT 3.1.1 specification.
final class MQTTPacketTests: XCTestCase {
    private func bytes(_ packet: MQTTPacket) throws -> [UInt8] {
        Array(try MQTTEncoder.encode(packet))
    }

    // MARK: - Remaining length (variable-length integer)

    func testRemainingLengthEncoding() throws {
        XCTAssertEqual(Array(try MQTTEncoder.encodeRemainingLength(0)), [0x00])
        XCTAssertEqual(Array(try MQTTEncoder.encodeRemainingLength(127)), [0x7F])
        XCTAssertEqual(Array(try MQTTEncoder.encodeRemainingLength(128)), [0x80, 0x01])
        XCTAssertEqual(Array(try MQTTEncoder.encodeRemainingLength(16_383)), [0xFF, 0x7F])
        XCTAssertEqual(Array(try MQTTEncoder.encodeRemainingLength(16_384)), [0x80, 0x80, 0x01])
        XCTAssertEqual(Array(try MQTTEncoder.encodeRemainingLength(268_435_455)), [0xFF, 0xFF, 0xFF, 0x7F])
        XCTAssertThrowsError(try MQTTEncoder.encodeRemainingLength(268_435_456))
    }

    // MARK: - Exact encodings

    func testControlPackets() throws {
        XCTAssertEqual(try bytes(.pingreq), [0xC0, 0x00])
        XCTAssertEqual(try bytes(.disconnect), [0xE0, 0x00])
        XCTAssertEqual(try bytes(.puback(packetID: 0x1234)), [0x40, 0x02, 0x12, 0x34])
    }

    func testConnectEncoding() throws {
        let packet = MQTTPacket.connect(MQTTConnectOptions(
            clientID: "a", username: "u", password: "p", keepAlive: 60, cleanSession: true
        ))
        XCTAssertEqual(try bytes(packet), [
            0x10, 0x13,                               // CONNECT, 19 bytes follow
            0x00, 0x04, 0x4D, 0x51, 0x54, 0x54,       // "MQTT"
            0x04,                                     // protocol level 4 (3.1.1)
            0xC2,                                     // username + password + clean session
            0x00, 0x3C,                               // keep-alive 60 s
            0x00, 0x01, 0x61,                         // client ID "a"
            0x00, 0x01, 0x75,                         // username "u"
            0x00, 0x01, 0x70,                         // password "p"
        ])
    }

    func testPublishQoS1RetainEncoding() throws {
        let message = MQTTMessage(topic: "a/b", payload: Data("hi".utf8), qos: .atLeastOnce, retain: true)
        XCTAssertEqual(try bytes(.publish(message, packetID: 10, dup: false)), [
            0x33, 0x09,                   // PUBLISH, QoS 1, retain; 9 bytes follow
            0x00, 0x03, 0x61, 0x2F, 0x62, // topic "a/b"
            0x00, 0x0A,                   // packet ID 10
            0x68, 0x69,                   // payload "hi"
        ])
    }

    func testPublishDupFlag() throws {
        let message = MQTTMessage(topic: "t", payload: Data(), qos: .atLeastOnce)
        XCTAssertEqual(try bytes(.publish(message, packetID: 1, dup: true)).first, 0x3A)
    }

    func testSubscribeEncoding() throws {
        let packet = MQTTPacket.subscribe(packetID: 1, subscriptions: [MQTTSubscription(topicFilter: "a/+", qos: .atLeastOnce)])
        XCTAssertEqual(try bytes(packet), [0x82, 0x08, 0x00, 0x01, 0x00, 0x03, 0x61, 0x2F, 0x2B, 0x01])
    }

    func testQoS1PublishWithoutPacketIDIsRejected() {
        let message = MQTTMessage(topic: "t", payload: Data(), qos: .atLeastOnce)
        XCTAssertThrowsError(try MQTTEncoder.encode(.publish(message, packetID: nil, dup: false))) { error in
            XCTAssertEqual(error as? MQTTCodecError, .missingPacketID)
        }
    }

    // MARK: - Round trips

    func testEveryPacketSurvivesEncodeThenDecode() throws {
        let will = MQTTMessage(topic: "hfc/kitchen/x/availability", payload: Data("offline".utf8), qos: .atLeastOnce, retain: true)
        let packets: [MQTTPacket] = [
            .connect(MQTTConnectOptions(clientID: "client", username: "user", password: "pässwörd", keepAlive: 30, cleanSession: true, will: will)),
            .connect(MQTTConnectOptions(clientID: "anonymous", keepAlive: 10, cleanSession: false)),
            .connack(sessionPresent: false, returnCode: 0),
            .connack(sessionPresent: true, returnCode: 5),
            .publish(MQTTMessage(topic: "hfc/kitchen/light/state", payload: Data(#"{"on":true}"#.utf8)), packetID: nil, dup: false),
            .publish(MQTTMessage(topic: "x", payload: Data([0, 1, 2]), qos: .atLeastOnce, retain: true), packetID: 65_535, dup: true),
            .puback(packetID: 7),
            .subscribe(packetID: 9, subscriptions: KitchenTopics.subscriptions),
            .suback(packetID: 9, returnCodes: [1, 1, 0x80]),
            .pingreq, .pingresp, .disconnect,
        ]
        var parser = MQTTFrameParser()
        for packet in packets {
            XCTAssertEqual(try parser.append(try MQTTEncoder.encode(packet)), [packet])
        }
    }

    // MARK: - Stream framing

    func testParserReassemblesPacketsSplitAcrossReads() throws {
        let packet = MQTTPacket.publish(
            MQTTMessage(topic: "hfc/kitchen/fan/state", payload: Data(String(repeating: "x", count: 300).utf8)),
            packetID: nil, dup: false
        )
        let data = try MQTTEncoder.encode(packet)
        var parser = MQTTFrameParser()
        var received: [MQTTPacket] = []
        for byte in data {
            received += try parser.append(Data([byte]))
        }
        XCTAssertEqual(received, [packet])
    }

    func testParserSplitsSeveralPacketsInOneRead() throws {
        var data = try MQTTEncoder.encode(.connack(sessionPresent: false, returnCode: 0))
        data.append(try MQTTEncoder.encode(.suback(packetID: 1, returnCodes: [1])))
        data.append(try MQTTEncoder.encode(.pingresp))
        var parser = MQTTFrameParser()
        XCTAssertEqual(try parser.append(data), [.connack(sessionPresent: false, returnCode: 0), .suback(packetID: 1, returnCodes: [1]), .pingresp])
    }

    func testParserRejectsMalformedLength() {
        var parser = MQTTFrameParser()
        XCTAssertThrowsError(try parser.append(Data([0x30, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]))) { error in
            XCTAssertEqual(error as? MQTTCodecError, .malformedRemainingLength)
        }
    }

    func testParserRejectsOversizedPacket() throws {
        var parser = MQTTFrameParser(maxPacketSize: 100)
        let big = MQTTPacket.publish(MQTTMessage(topic: "t", payload: Data(count: 200)), packetID: nil, dup: false)
        XCTAssertThrowsError(try parser.append(try MQTTEncoder.encode(big)))
    }

    func testDecoderRejectsTruncatedPacket() {
        var parser = MQTTFrameParser()
        // PUBACK must carry 2 bytes, here only 1.
        XCTAssertThrowsError(try parser.append(Data([0x40, 0x01, 0x00])))
    }

    // MARK: - Return codes

    func testPermanentConnackCodes() {
        XCTAssertTrue(MQTTConnectReturnCode.isPermanent(4))
        XCTAssertTrue(MQTTConnectReturnCode.isPermanent(5))
        XCTAssertFalse(MQTTConnectReturnCode.isPermanent(3))
        XCTAssertEqual(MQTTConnectReturnCode.describe(4), "Wrong username or password")
    }

    // MARK: - Topics

    func testKitchenTopicParsing() {
        XCTAssertEqual(KitchenTopics.topic("light", .set), "hfc/kitchen/light/set")
        XCTAssertTrue(KitchenTopics.parse("hfc/kitchen/oven-plug/state").map { $0 == ("oven-plug", .state) } ?? false)
        XCTAssertNil(KitchenTopics.parse("hfc/kitchen/Light/state"), "Upper case is not a valid device ID")
        XCTAssertNil(KitchenTopics.parse("hfc/kitchen/light/extra/state"))
        XCTAssertNil(KitchenTopics.parse("hfc/garage/light/state"))
        XCTAssertNil(KitchenTopics.parse("hfc/kitchen/light/unknown"))
        XCTAssertNil(KitchenTopics.parse("hfc/kitchen//state"))
    }
}
