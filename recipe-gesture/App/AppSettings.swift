import Foundation
import Observation

/// User-facing toggles, persisted in `UserDefaults`.
@Observable
final class AppSettings {
    private enum Key {
        static let showHandJoints = "settings.showHandJoints"
        static let evaluationMode = "settings.evaluationMode"
        static let showCameraPreview = "settings.showCameraPreview"
        static let flashLightOnTimer = "settings.flashLightOnTimer"
        static let kitchenSuggestions = "settings.kitchenSuggestions"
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

    /// Blink the kitchen light when a recipe timer finishes.
    var flashLightOnTimer: Bool {
        didSet { defaults.set(flashLightOnTimer, forKey: Key.flashLightOnTimer) }
    }

    /// Context-aware suggestions in cooking mode (dark room → light, oven step → oven).
    var kitchenSuggestions: Bool {
        didSet { defaults.set(kitchenSuggestions, forKey: Key.kitchenSuggestions) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showHandJoints = defaults.bool(forKey: Key.showHandJoints)
        showCameraPreview = defaults.object(forKey: Key.showCameraPreview) as? Bool ?? true
        evaluationMode = defaults.bool(forKey: Key.evaluationMode)
        flashLightOnTimer = defaults.object(forKey: Key.flashLightOnTimer) as? Bool ?? true
        kitchenSuggestions = defaults.object(forKey: Key.kitchenSuggestions) as? Bool ?? true
    }
}
