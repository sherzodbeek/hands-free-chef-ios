import Foundation

// Topic layout (same idea as Home Assistant's MQTT discovery):
//
//   hfc/kitchen/<device>/config        retained, by the device: what it is (DeviceConfig JSON)
//   hfc/kitchen/<device>/state         retained, by the device: its current state (DeviceState JSON)
//   hfc/kitchen/<device>/availability  retained, "online" / "offline" (the device's MQTT Last Will)
//   hfc/kitchen/<device>/set           by the app, QoS 1: a command (DeviceCommand JSON)
//
// The app subscribes to config, state and availability with "+" wildcards, so a new
// device appears automatically. The broker's access list lets the app only *write* /set and
// only *read* the rest; devices are the opposite (see simulator/setup.sh).

nonisolated enum KitchenTopics {
    static let root = "hfc/kitchen"
    static let maxDevices = 20

    enum Channel: String {
        case config, state, availability, set
    }

    static let subscriptions: [MQTTSubscription] = [
        MQTTSubscription(topicFilter: "\(root)/+/config", qos: .atLeastOnce),
        MQTTSubscription(topicFilter: "\(root)/+/state", qos: .atLeastOnce),
        MQTTSubscription(topicFilter: "\(root)/+/availability", qos: .atLeastOnce),
    ]

    static func topic(_ deviceID: String, _ channel: Channel) -> String {
        "\(root)/\(deviceID)/\(channel.rawValue)"
    }

    /// Splits "hfc/kitchen/<id>/<channel>". Rejects anything else, including invalid ids.
    static func parse(_ topic: String) -> (deviceID: String, channel: Channel)? {
        let parts = topic.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "hfc", parts[1] == "kitchen",
              let channel = Channel(rawValue: String(parts[3])) else { return nil }
        let id = String(parts[2])
        guard isValidDeviceID(id) else { return nil }
        return (id, channel)
    }

    /// 1–32 characters: lowercase letters, digits and "-".
    static func isValidDeviceID(_ id: String) -> Bool {
        (1...32).contains(id.count) && id.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }
}

nonisolated enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case light, fan, plug, kettle, blinds

    var systemImage: String {
        switch self {
        case .light: return "lightbulb.fill"
        case .fan: return "fan.fill"
        case .plug: return "poweroutlet.type.b.fill"
        case .kettle: return "cup.and.saucer.fill"
        case .blinds: return "blinds.horizontal.closed"
        }
    }

    /// Button titles: blinds open and close, everything else switches on and off.
    var onLabel: String { self == .blinds ? "Open" : "On" }
    var offLabel: String { self == .blinds ? "Close" : "Off" }

    /// What "level" means for this kind, for labels.
    var levelName: String {
        switch self {
        case .light: return "Brightness"
        case .fan: return "Speed"
        case .blinds: return "Open"
        case .plug, .kettle: return "Level"
        }
    }
}

/// Published by a device on …/config (retained).
nonisolated struct DeviceConfig: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: DeviceKind
    /// Supports a 0–100 level (brightness, speed, blinds position).
    let level: Bool
    /// Switching it ON needs a second confirming gesture (e.g. the oven).
    let confirm: Bool
    /// Order on screen.
    let order: Int?
}

/// Published by a device on …/state (retained).
nonisolated struct DeviceState: Codable, Equatable, Sendable {
    var on: Bool
    var level: Int?
    /// The request ID of the command that caused this state, echoed for round-trip timing.
    var rid: String?
}

/// Published by the app on …/set (QoS 1, not retained).
nonisolated struct DeviceCommand: Codable, Equatable, Sendable {
    var on: Bool?
    var level: Int?
    /// A short attention signal; "flash" makes a light blink a few times and return to its state.
    var alert: String?
    var rid: String

    static func power(_ on: Bool, rid: String) -> DeviceCommand {
        DeviceCommand(on: on, level: nil, alert: nil, rid: rid)
    }

    static func level(_ level: Int, rid: String) -> DeviceCommand {
        DeviceCommand(on: level > 0, level: min(100, max(0, level)), alert: nil, rid: rid)
    }

    static func flash(rid: String) -> DeviceCommand {
        DeviceCommand(on: nil, level: nil, alert: "flash", rid: rid)
    }
}

/// What the app knows about one device.
nonisolated struct SmartDevice: Identifiable, Equatable, Sendable {
    var config: DeviceConfig
    var state: DeviceState?
    var online: Bool
    /// Gesture → confirmed state time of the last command, in ms.
    var lastRoundTripMs: Double?
    /// A command sent but not yet confirmed by the device.
    var pendingRequestID: String?

    var id: String { config.id }
    var isOn: Bool { state?.on ?? false }

    var statusText: String {
        guard online else { return "Offline" }
        guard let state else { return "Waiting…" }
        if config.level, let level = state.level, state.on {
            return config.kind == .blinds ? "\(level)% open" : "On · \(level)%"
        }
        if config.kind == .blinds { return state.on ? "Open" : "Closed" }
        return state.on ? "On" : "Off"
    }
}
