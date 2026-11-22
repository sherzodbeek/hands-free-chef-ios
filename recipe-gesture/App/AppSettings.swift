import Foundation
import Observation

/// User-facing toggles, persisted in `UserDefaults`.
@Observable
final class AppSettings {
    private enum Key {
        static let showHandJoints = "settings.showHandJoints"
        static let evaluationMode = "settings.evaluationMode"
        static let showCameraPreview = "settings.showCameraPreview"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Draws detected hand joints over the camera preview (debug aid).
    var showHandJoints: Bool {
        didSet { defaults.set(showHandJoints, forKey: Key.showHandJoints) }
    }

    /// Shows the small camera preview in the corner of cooking mode.
    var showCameraPreview: Bool {
        didSet { defaults.set(showCameraPreview, forKey: Key.showCameraPreview) }
    }

    /// Hidden research mode: latency/gesture logging, ground-truth buttons, CSV export.
    var evaluationMode: Bool {
        didSet { defaults.set(evaluationMode, forKey: Key.evaluationMode) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showHandJoints = defaults.bool(forKey: Key.showHandJoints)
        showCameraPreview = defaults.object(forKey: Key.showCameraPreview) as? Bool ?? true
        evaluationMode = defaults.bool(forKey: Key.evaluationMode)
    }
}
