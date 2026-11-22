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

/// What the front camera is doing, for the corner preview and permission messaging.
enum CameraStatus: Equatable {
    case off
    case starting
    case running
    case denied
    case restricted
    case unavailable(String)
}

@Observable
final class CookingViewModel {
    enum Direction { case forward, backward }

    /// Rolling window used for the live fps / latency readout.
    private static let statsWindow: TimeInterval = 1.0
    private static let latencySampleCount = 30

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

    // Hand tracking (updated per frame; only the camera corner and evaluation overlay read these)
    private(set) var cameraStatus: CameraStatus = .off
    private(set) var latestHand: HandFrame?
    private(set) var processedFrameRate: Double = 0
    private(set) var averageLatencyMs: Double = 0
    private(set) var captureFrameRate: Int32 = CameraService.nominalFrameRate
    private(set) var lastGesture: RecognizedGesture?

    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var recentFrameTimestamps: [TimeInterval] = []
    @ObservationIgnored private var recentLatencies: [Double] = []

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
        guard let firstFinished = finishedSteps.first else { return }
        timerFinishedCount += 1
        let text = firstFinished == currentIndex ? "Timer done!" : "Step \(firstFinished + 1) timer done!"
        banner = CookingBanner(text: text, systemImage: "bell.fill", isPositive: true)
    }

    // MARK: - Hand tracking

    func setCameraStatus(_ status: CameraStatus) {
        cameraStatus = status
        if status != .running {
            latestHand = nil
        }
    }

    func handle(_ event: HandTrackingEvent) {
        switch event {
        case .started:
            cameraStatus = .running
        case .failed(let message):
            cameraStatus = .unavailable(message)
            latestHand = nil
        case .frameRateChanged(let fps):
            captureFrameRate = fps
        case .frame(let sample):
            latestHand = sample.hand
            updateStats(with: sample)
        case .gesture(let gesture):
            lastGesture = gesture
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

    private func updateStats(with sample: FrameSample) {
        recentFrameTimestamps.append(sample.timestamp)
        recentFrameTimestamps.removeAll { sample.timestamp - $0 > Self.statsWindow }
        processedFrameRate = Double(recentFrameTimestamps.count) / Self.statsWindow

        recentLatencies.append(sample.latencyMs)
        if recentLatencies.count > Self.latencySampleCount {
            recentLatencies.removeFirst(recentLatencies.count - Self.latencySampleCount)
        }
        averageLatencyMs = recentLatencies.reduce(0, +) / Double(recentLatencies.count)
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
