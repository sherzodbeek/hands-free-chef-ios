import Foundation

/// The four gestures HandsFree Chef understands. Directions are as the user sees them
/// in the (mirrored) preview.
nonisolated enum GestureType: String, CaseIterable, Sendable {
    /// Hand moves right → left: next step.
    case swipeLeft
    /// Hand moves left → right: previous step.
    case swipeRight
    /// Open palm held: start / resume timer.
    case openPalm
    /// Fist held: pause timer.
    case fist

    var displayName: String {
        switch self {
        case .swipeLeft: return "Swipe ←"
        case .swipeRight: return "Swipe →"
        case .openPalm: return "Open palm"
        case .fist: return "Fist"
        }
    }

    /// SF Symbols has no fist glyph, so gestures are labelled with emoji everywhere.
    var emoji: String {
        switch self {
        case .swipeLeft: return "👈"
        case .swipeRight: return "👉"
        case .openPalm: return "✋"
        case .fist: return "✊"
        }
    }
}

/// A gesture the classifier is confident about.
nonisolated struct RecognizedGesture: Equatable, Sendable {
    let type: GestureType
    /// Timestamp of the frame that completed the gesture (seconds, same clock as `HandFrame`).
    let timestamp: TimeInterval
    /// Mean Vision confidence of the joints that produced the gesture (0…1).
    let confidence: Double
}
