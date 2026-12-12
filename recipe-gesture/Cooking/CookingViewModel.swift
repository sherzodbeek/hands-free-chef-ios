import Foundation
import Observation

/// Something the cook asked for, by touch or by gesture.
enum CookingAction: Equatable {
    case nextStep
    case previousStep
    case startTimer
    case pauseTimer
}

/// Brief confirmation shown at the top of cooking mode.
struct CookingBanner: Equatable, Identifiable {
    let id = UUID()
    let text: String
    let systemImage: String
    /// `false` when the action could not be performed (e.g. "Already at the last step").
    let isPositive: Bool
}

@Observable
final class CookingViewModel {
    enum Direction { case forward, backward }

    let recipe: Recipe
    private(set) var currentIndex = 0
    private(set) var lastDirection: Direction = .forward
    private(set) var timers: [Int: StepTimer] = [:]
    private(set) var now: Date
    private(set) var banner: CookingBanner?
    /// Incremented on every recognised gesture; drives the haptic.
    private(set) var gestureFeedbackCount = 0
    /// Incremented whenever any step timer finishes; drives haptic + sound.
    private(set) var timerFinishedCount = 0

    /// Camera, hand and fps/latency state (updated per frame; only small views read it).
    let tracking = HandTrackingMonitor()

    /// A context-aware smart-kitchen suggestion waiting for ✋ (yes) or ✊ (no).
    private(set) var suggestion: KitchenContextRules.Suggestion?
    /// True while the phone is moving: gestures are ignored.
    var gesturesPaused = false

    /// Smart-kitchen integration; nil (or disconnected) means no suggestions and no light flash.
    @ObservationIgnored var kitchen: SmartHomeService?
    @ObservationIgnored var suggestionsEnabled = true
    @ObservationIgnored var flashLightOnTimer = true
    @ObservationIgnored private var rules = KitchenContextRules()
    @ObservationIgnored private let clock: () -> Date

    var cameraStatus: CameraStatus { tracking.cameraStatus }
    var latestHand: HandFrame? { tracking.latestHand }
    var processedFrameRate: Double { tracking.processedFrameRate }
    var averageLatencyMs: Double { tracking.averageLatencyMs }
    var captureFrameRate: Int32 { tracking.captureFrameRate }
    var lastGesture: RecognizedGesture? { tracking.lastGesture }

    init(recipe: Recipe, clock: @escaping () -> Date = Date.init) {
        precondition(!recipe.steps.isEmpty, "Recipe '\(recipe.id)' has no steps")
        self.recipe = recipe
        self.clock = clock
        self.now = clock()
        for (index, step) in recipe.steps.enumerated() {
            if let seconds = step.timerSeconds {
                timers[index] = StepTimer(duration: TimeInterval(seconds))
            }
        }
    }

    // MARK: - Derived state

    var stepCount: Int { recipe.steps.count }
    var currentStep: RecipeStep { recipe.steps[currentIndex] }
    var stepCounterText: String { "\(currentIndex + 1) / \(stepCount)" }
    var canGoNext: Bool { currentIndex < stepCount - 1 }
    var canGoPrevious: Bool { currentIndex > 0 }
    var isLastStep: Bool { currentIndex == stepCount - 1 }
    var currentTimer: StepTimer? { timers[currentIndex] }

    func remaining(for timer: StepTimer) -> TimeInterval { timer.remaining(at: now) }

    /// Timers on other steps that are running, paused or just finished, so the cook
    /// can keep an eye on the pasta while reading the next step.
    var backgroundTimers: [(stepIndex: Int, timer: StepTimer)] {
        timers
            .filter { $0.key != currentIndex && $0.value.state != .idle }
            .sorted { $0.key < $1.key }
            .map { (stepIndex: $0.key, timer: $0.value) }
    }

    // MARK: - Actions

    /// Performs an action. Gestures also show a banner and fire a haptic; touch does not,
    /// because the tap itself is the confirmation.
    func perform(_ action: CookingAction, viaGesture: Bool) {
        now = clock()
        let result = apply(action)
        if viaGesture {
            gestureFeedbackCount += 1
            banner = result
        }
    }

    /// Touch-only convenience for the single timer button.
    func toggleTimer() {
        guard let timer = currentTimer else { return }
        perform(timer.isRunning ? .pauseTimer : .startTimer, viaGesture: false)
    }

    func resetCurrentTimer() {
        timers[currentIndex]?.reset()
    }

    func dismissBanner(id: CookingBanner.ID) {
        if banner?.id == id { banner = nil }
    }

    /// Advances the clock and finishes any timer whose time is up.
    func tick() {
        now = clock()
        var finishedSteps: [Int] = []
        for index in timers.keys.sorted() {
            if timers[index]?.updateFinished(at: now) == true {
                finishedSteps.append(index)
            }
        }
        updateSuggestion()
        guard let firstFinished = finishedSteps.first else { return }
        timerFinishedCount += 1
        let text = firstFinished == currentIndex ? "Timer done!" : "Step \(firstFinished + 1) timer done!"
        banner = CookingBanner(text: text, systemImage: "bell.fill", isPositive: true)
        if flashLightOnTimer, let kitchen, kitchen.isConnected, let light = kitchenLight {
            kitchen.flash(deviceID: light.id)
        }
    }

    // MARK: - Smart-kitchen suggestions

    private var kitchenLight: SmartDevice? {
        kitchen?.devices.first { $0.config.kind == .light && $0.online }
    }

    private var oven: SmartDevice? {
        kitchen?.devices.first { $0.online && $0.config.name.localizedCaseInsensitiveContains("oven") }
    }

    private func updateSuggestion() {
        guard suggestionsEnabled, let kitchen, kitchen.isConnected else {
            suggestion = nil
            return
        }
        let input = KitchenContextRules.Input(
            time: now.timeIntervalSinceReferenceDate,
            sceneBrightness: tracking.sceneBrightness,
            stepIndex: currentIndex,
            stepText: currentStep.text,
            lightIsOn: kitchenLight.map { $0.isOn || $0.pendingRequestID != nil },
            ovenIsOn: oven.map { $0.isOn || $0.pendingRequestID != nil }
        )
        let next = rules.suggestion(for: input)
        if next != suggestion { suggestion = next }
    }

    /// ✋ or the Yes button: switch the suggested device on.
    func acceptSuggestion(viaGesture: Bool) {
        guard let suggestion, let kitchen else { return }
        rules.dismiss(suggestion, at: clock().timeIntervalSinceReferenceDate)
        self.suggestion = nil
        let device: SmartDevice?
        switch suggestion {
        case .turnOnLight: device = kitchenLight
        case .turnOnOven: device = oven
        }
        guard let device else { return }
        let sent = kitchen.setPower(true, deviceID: device.id, source: viaGesture ? .gesture : .touch)
        if viaGesture {
            gestureFeedbackCount += 1
            if sent {
                banner = CookingBanner(text: "\(device.config.name) on", systemImage: suggestion.systemImage, isPositive: true)
            } else {
                let notice = kitchen.notice
                banner = CookingBanner(text: notice?.text ?? "Command not sent", systemImage: "exclamationmark.triangle.fill", isPositive: false)
                if let notice { kitchen.clearNotice(id: notice.id) } // shown once, as the banner
            }
        }
    }

    /// ✊ or the Not now button.
    func dismissSuggestion(viaGesture: Bool) {
        guard let suggestion else { return }
        rules.dismiss(suggestion, at: clock().timeIntervalSinceReferenceDate)
        self.suggestion = nil
        if viaGesture {
            gestureFeedbackCount += 1
            banner = CookingBanner(text: "OK, not now", systemImage: "hand.raised.slash", isPositive: false)
        }
    }

    // MARK: - Hand tracking

    func setCameraStatus(_ status: CameraStatus) {
        tracking.setCameraStatus(status)
    }

    func handle(_ event: HandTrackingEvent) {
        tracking.handle(event)
        guard case .gesture(let gesture) = event, !gesturesPaused else { return }
        // While a suggestion is showing, ✋ means yes and ✊ means no (instead of the timer).
        if suggestion != nil, gesture.type == .openPalm {
            acceptSuggestion(viaGesture: true)
        } else if suggestion != nil, gesture.type == .fist {
            dismissSuggestion(viaGesture: true)
        } else {
            perform(Self.action(for: gesture.type), viaGesture: true)
        }
    }

    static func action(for gesture: GestureType) -> CookingAction {
        switch gesture {
        case .swipeLeft: return .nextStep
        case .swipeRight: return .previousStep
        case .openPalm: return .startTimer
        case .fist: return .pauseTimer
        }
    }

    private func apply(_ action: CookingAction) -> CookingBanner {
        switch action {
        case .nextStep:
            guard canGoNext else {
                return CookingBanner(text: "That's the last step", systemImage: "flag.checkered", isPositive: false)
            }
            lastDirection = .forward
            currentIndex += 1
            return CookingBanner(text: "Next step →", systemImage: "arrow.right.circle.fill", isPositive: true)

        case .previousStep:
            guard canGoPrevious else {
                return CookingBanner(text: "Already at the first step", systemImage: "arrow.uturn.left", isPositive: false)
            }
            lastDirection = .backward
            currentIndex -= 1
            return CookingBanner(text: "← Previous step", systemImage: "arrow.left.circle.fill", isPositive: true)

        case .startTimer:
            guard var timer = timers[currentIndex] else {
                return CookingBanner(text: "No timer on this step", systemImage: "timer", isPositive: false)
            }
            if timer.isRunning {
                return CookingBanner(text: "Timer already running", systemImage: "timer", isPositive: false)
            }
            let wasPaused: Bool
            if case .paused = timer.state { wasPaused = true } else { wasPaused = false }
            timer.start(at: now)
            timers[currentIndex] = timer
            return CookingBanner(text: wasPaused ? "Timer resumed" : "Timer started", systemImage: "play.circle.fill", isPositive: true)

        case .pauseTimer:
            guard var timer = timers[currentIndex] else {
                return CookingBanner(text: "No timer on this step", systemImage: "timer", isPositive: false)
            }
            guard timer.pause(at: now) else {
                return CookingBanner(text: "Timer isn't running", systemImage: "pause.circle", isPositive: false)
            }
            timers[currentIndex] = timer
            return CookingBanner(text: "Timer paused", systemImage: "pause.circle.fill", isPositive: true)
        }
    }
}
