import Foundation
import Observation

/// Hands-free control of the smart kitchen:
///
/// | Gesture | Action |
/// |---|---|
/// | 👈 swipe right → left | select the next device |
/// | 👉 swipe left → right | select the previous device |
/// | ✋ open palm held | switch the selected device on (risky devices ask for a second ✋) |
/// | ✊ fist held | switch it off |
/// | 🤏 pinch + raise / lower hand | set its level 0–100 % (light, fan, blinds) |
@Observable
final class KitchenControlViewModel {
    struct Confirmation: Equatable {
        let deviceID: String
        let expires: Date
    }

    /// How long a risky device waits for the confirming second palm.
    static let confirmationWindow: TimeInterval = 5
    /// Minimum time between level updates sent while pinching (at most 5 per second).
    static let levelSendInterval: TimeInterval = 0.2
    /// Gestures are ignored this long after a pinch ends, so releasing it can't fire one.
    static let gestureQuietAfterPinch: TimeInterval = 0.6

    let home: SmartHomeService
    let tracking = HandTrackingMonitor()

    private(set) var selectedID: String?
    private(set) var banner: CookingBanner?
    private(set) var pendingConfirmation: Confirmation?
    /// The level shown while pinch-adjusting, nil otherwise.
    private(set) var adjustingLevel: Int?
    /// Incremented for each acted-on gesture; drives the haptic.
    private(set) var gestureFeedbackCount = 0
    /// True while the phone is moving: gestures and pinch are ignored.
    var gesturesPaused = false {
        didSet { if gesturesPaused { levelTracker.reset(); adjustingLevel = nil } }
    }

    @ObservationIgnored private var levelTracker = LevelControlTracker()
    @ObservationIgnored private var quietUntilFrameTime: TimeInterval = -.infinity
    /// Last level sent per device (a level already sent to the light must still reach the fan).
    @ObservationIgnored private var lastLevelSent: [String: (level: Int, at: Date)] = [:]
    @ObservationIgnored private let clock: () -> Date

    init(home: SmartHomeService, clock: @escaping () -> Date = Date.init) {
        self.home = home
        self.clock = clock
    }

    var selectedDevice: SmartDevice? {
        if let selectedID, let device = home.device(id: selectedID) { return device }
        return home.devices.first
    }

    var selectedIndex: Int? {
        guard let device = selectedDevice else { return nil }
        return home.devices.firstIndex { $0.id == device.id }
    }

    func select(_ deviceID: String) {
        selectedID = deviceID
        pendingConfirmation = nil
    }

    // MARK: - Hand tracking

    func handle(_ event: HandTrackingEvent) {
        tracking.handle(event)
        switch event {
        case .frame(let sample):
            guard !gesturesPaused else { return }
            updateLevel(with: sample)
        case .gesture(let gesture):
            guard !gesturesPaused, !levelTracker.isAdjusting, gesture.timestamp >= quietUntilFrameTime else { return }
            perform(gesture.type)
        case .started, .failed, .frameRateChanged:
            break
        }
    }

    func perform(_ gesture: GestureType) {
        gestureFeedbackCount += 1
        let devices = home.devices
        guard !devices.isEmpty, let current = selectedDevice, let index = selectedIndex else {
            show("No kitchen devices yet", systemImage: "wifi.exclamationmark", positive: false)
            return
        }
        switch gesture {
        case .swipeLeft, .swipeRight:
            let step = gesture == .swipeLeft ? 1 : -1
            let next = devices[(index + step + devices.count) % devices.count]
            select(next.id)
            show(gesture == .swipeLeft ? "\(next.config.name) →" : "← \(next.config.name)", systemImage: next.config.kind.systemImage, positive: true)

        case .openPalm:
            if current.config.confirm, pendingConfirmation?.deviceID != current.id || isConfirmationExpired {
                pendingConfirmation = Confirmation(deviceID: current.id, expires: clock().addingTimeInterval(Self.confirmationWindow))
                show("\(current.config.name): hold ✋ again to switch on", systemImage: "exclamationmark.shield.fill", positive: false)
                return
            }
            pendingConfirmation = nil
            if home.setPower(true, deviceID: current.id, source: .gesture) {
                show("\(current.config.name) on", systemImage: "power.circle.fill", positive: true)
            } else {
                showServiceProblem()
            }

        case .fist:
            pendingConfirmation = nil
            if home.setPower(false, deviceID: current.id, source: .gesture) {
                show("\(current.config.name) off", systemImage: "power.circle", positive: true)
            } else {
                showServiceProblem()
            }
        }
    }

    private var isConfirmationExpired: Bool {
        guard let pendingConfirmation else { return true }
        return clock() > pendingConfirmation.expires
    }

    // MARK: - Pinch level control

    private func updateLevel(with sample: FrameSample) {
        guard let device = selectedDevice, device.config.level, device.online else {
            if levelTracker.isAdjusting { levelTracker.reset() }
            adjustingLevel = nil
            return
        }
        let update = levelTracker.process(sample.hand, currentLevel: device.state?.level ?? 0)
        switch update {
        case .none:
            break
        case .began(let level):
            adjustingLevel = level
            gestureFeedbackCount += 1
        case .changed(let level):
            adjustingLevel = level
            sendLevel(level, deviceID: device.id, force: false)
        case .ended(let level):
            adjustingLevel = nil
            quietUntilFrameTime = sample.timestamp + Self.gestureQuietAfterPinch
            sendLevel(level, deviceID: device.id, force: true)
            show("\(device.config.name) · \(level)%", systemImage: device.config.kind.systemImage, positive: true)
        }
    }

    private func sendLevel(_ level: Int, deviceID: String, force: Bool) {
        let now = clock()
        if let last = lastLevelSent[deviceID] {
            if last.level == level { return }
            if !force && now.timeIntervalSince(last.at) < Self.levelSendInterval { return }
        }
        if home.setLevel(level, deviceID: deviceID, source: .gesture) {
            lastLevelSent[deviceID] = (level, now)
        }
    }

    // MARK: - Banner

    func dismissBanner(id: CookingBanner.ID) {
        if banner?.id == id { banner = nil }
    }

    private func show(_ text: String, systemImage: String, positive: Bool) {
        banner = CookingBanner(text: text, systemImage: systemImage, isPositive: positive)
    }

    /// Shows why a command wasn't sent as the banner, and takes it out of the bottom notice so
    /// the same text doesn't appear twice.
    private func showServiceProblem() {
        let notice = home.notice
        show(notice?.text ?? "Command not sent", systemImage: "exclamationmark.triangle.fill", positive: false)
        if let notice { home.clearNotice(id: notice.id) }
    }
}
