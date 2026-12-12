import Foundation

/// Context-aware suggestions while cooking. Pure rules over sensor readings and device state,
/// so they are unit-tested without a camera or broker.
///
/// - **Dark kitchen:** the camera's scene-brightness estimate (APEX Bv, from the exposure
///   metadata) stays below `darkBrightness` for `darkDuration` seconds, the kitchen light is
///   online and off → suggest turning it on. Dismissing snoozes this for `snooze` seconds.
/// - **Oven step:** the current step mentions the oven ("oven", "preheat", "bake"), the oven is
///   online and off → suggest switching it on. Dismissing silences it for that step.
nonisolated struct KitchenContextRules {
    enum Suggestion: Equatable, Sendable {
        case turnOnLight
        case turnOnOven(stepIndex: Int)

        var text: String {
            switch self {
            case .turnOnLight: return "It’s dark in here. Turn the kitchen light on?"
            case .turnOnOven: return "This step needs the oven. Switch it on?"
            }
        }

        var systemImage: String {
            switch self {
            case .turnOnLight: return "lightbulb.fill"
            case .turnOnOven: return "oven.fill"
            }
        }
    }

    struct Input: Sendable {
        var time: TimeInterval
        /// Smoothed camera scene brightness; nil when unknown (no camera).
        var sceneBrightness: Double?
        var stepIndex: Int
        var stepText: String
        /// nil when there is no such device or it is offline.
        var lightIsOn: Bool?
        var ovenIsOn: Bool?
    }

    /// APEX brightness below which the room counts as dark (a dim room is around 0–1).
    var darkBrightness: Double = 0
    var darkDuration: TimeInterval = 3
    var snooze: TimeInterval = 300
    static let ovenKeywords = ["oven", "preheat", "bake"]

    private var darkSince: TimeInterval?
    private var lightSnoozedUntil: TimeInterval = -.infinity
    private var dismissedOvenSteps: Set<Int> = []

    mutating func suggestion(for input: Input) -> Suggestion? {
        if let ovenIsOn = input.ovenIsOn, !ovenIsOn,
           !dismissedOvenSteps.contains(input.stepIndex),
           Self.mentionsOven(input.stepText) {
            return .turnOnOven(stepIndex: input.stepIndex)
        }

        if let brightness = input.sceneBrightness, brightness < darkBrightness {
            darkSince = darkSince ?? input.time
        } else {
            darkSince = nil
        }
        if let lightIsOn = input.lightIsOn, !lightIsOn,
           let darkSince, input.time - darkSince >= darkDuration,
           input.time >= lightSnoozedUntil {
            return .turnOnLight
        }
        return nil
    }

    mutating func dismiss(_ suggestion: Suggestion, at time: TimeInterval) {
        switch suggestion {
        case .turnOnLight:
            lightSnoozedUntil = time + snooze
        case .turnOnOven(let stepIndex):
            dismissedOvenSteps.insert(stepIndex)
        }
    }

    static func mentionsOven(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return ovenKeywords.contains { lowered.contains($0) }
    }
}
