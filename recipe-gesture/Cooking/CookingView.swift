import SwiftUI

/// The main hands-free screen: one step at a time in text readable from about a metre away.
struct CookingView: View {
    @State private var model: CookingViewModel
    /// Created when tracking starts, not in the initialiser: SwiftUI re-creates this view value
    /// whenever its parent updates, and each would build a new capture session.
    @State private var pipeline: HandTrackingPipeline?
    @State private var alertPlayer = AlertPlayer()
    /// Bumped to restart hand tracking, e.g. after the user grants camera access in Settings.
    @State private var trackingAttempt = 0
    @State private var motion = MotionMonitor()
    @Environment(SmartHomeService.self) private var smartHome
    @Environment(AppSettings.self) private var settings
    @Environment(EvaluationLogger.self) private var evaluationLogger
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    init(recipe: Recipe) {
        _model = State(initialValue: CookingViewModel(recipe: recipe))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            ProgressView(value: Double(model.currentIndex + 1), total: Double(model.stepCount))
                .tint(.accentColor)
            if model.cameraStatus == .denied || model.cameraStatus == .restricted {
                CameraAccessCard(isRestricted: model.cameraStatus == .restricted)
            }
            stepText
            if let timer = model.currentTimer {
                TimerCard(
                    timer: timer,
                    remaining: model.remaining(for: timer),
                    onToggle: model.toggleTimer,
                    onReset: model.resetCurrentTimer
                )
            }
            backgroundTimers
            if let suggestion = model.suggestion {
                KitchenSuggestionCard(
                    suggestion: suggestion,
                    onAccept: { model.acceptSuggestion(viaGesture: false) },
                    onDismiss: { model.dismissSuggestion(viaGesture: false) }
                )
            }
            if motion.isMoving {
                Label("Phone is moving · gestures paused", systemImage: "iphone.radiowaves.left.and.right")
                    .font(.subheadline.bold())
                    .foregroundStyle(.orange)
            }
            if settings.evaluationMode {
                EvaluationOverlayView(model: model, logger: evaluationLogger)
            } else if model.cameraStatus == .running {
                GestureHintRow()
            }
            controls
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { bannerOverlay }
        .overlay(alignment: .bottom) { KitchenNoticeOverlay(home: smartHome).padding(.bottom, 88) }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.kitchen = smartHome
            model.suggestionsEnabled = settings.kitchenSuggestions
            model.flashLightOnTimer = settings.flashLightOnTimer
            motion.start()
        }
        .onAppear(perform: runDemoActionsFromLaunchEnvironment)
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            motion.stop()
        }
        .onChange(of: motion.isMoving) { _, moving in model.gesturesPaused = moving }
        .animation(.snappy, value: model.suggestion)
        .task { await runClock() }
        .task(id: trackingAttempt) { await runHandTracking() }
        .onChange(of: scenePhase) { _, phase in
            // Returning from Settings with access newly granted: start the camera.
            if phase == .active, model.cameraStatus == .denied, CameraPermission.current == .authorized {
                trackingAttempt += 1
            }
        }
        .onChange(of: model.timerFinishedCount) {
            alertPlayer.playTimerFinished()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.gestureFeedbackCount)
        .sensoryFeedback(.warning, trigger: model.timerFinishedCount)
        .task(id: model.banner?.id) { await autoDismissBanner() }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.title2.bold())
                    .frame(width: 52, height: 52)
                    .background(.thinMaterial, in: Circle())
            }
            .accessibilityLabel("Close cooking mode")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.recipe.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(model.stepCounterText)
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .accessibilityLabel("Step \(model.currentIndex + 1) of \(model.stepCount)")
            }
            .padding(.leading, 8)

            Spacer(minLength: 8)

            CameraCornerView(
                tracking: model.tracking,
                session: pipeline?.camera.session,
                showPreview: settings.showCameraPreview,
                showJoints: settings.showHandJoints
            )
        }
    }

    private var stepText: some View {
        Text(model.currentStep.text)
            .font(.system(size: 44, weight: .semibold, design: .rounded))
            .minimumScaleFactor(0.45)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(model.currentIndex)
            .transition(.push(from: model.lastDirection == .forward ? .trailing : .leading))
            .animation(.snappy, value: model.currentIndex)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var backgroundTimers: some View {
        let others = model.backgroundTimers
        if !others.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(others, id: \.stepIndex) { entry in
                        Label {
                            Text("Step \(entry.stepIndex + 1) · \(entry.timer.isFinished ? "Done" : TimerFormatter.string(from: model.remaining(for: entry.timer)))")
                                .monospacedDigit()
                        } icon: {
                            Image(systemName: entry.timer.isRunning ? "timer" : (entry.timer.isFinished ? "bell.fill" : "pause.fill"))
                        }
                        .font(.subheadline.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(entry.timer.isFinished ? AnyShapeStyle(Color.orange.opacity(0.3)) : AnyShapeStyle(.thinMaterial), in: Capsule())
                    }
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            ControlButton(title: "Back", systemImage: "chevron.left", isEnabled: model.canGoPrevious) {
                model.perform(.previousStep, viaGesture: false)
            }
            ControlButton(title: "Next", systemImage: "chevron.right", isEnabled: model.canGoNext, isProminent: true) {
                model.perform(.nextStep, viaGesture: false)
            }
        }
    }

    @ViewBuilder
    private var bannerOverlay: some View {
        if let banner = model.banner {
            GestureBannerView(banner: banner)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(banner.id)
        }
    }

    // MARK: - Tasks

    /// DEBUG only, for simulator screenshots: `HFC_DEMO_ACTIONS=next,start` performs these
    /// actions on launch exactly as if the gestures had been recognised (banner included).
    private func runDemoActionsFromLaunchEnvironment() {
        #if DEBUG
        guard let actions = ProcessInfo.processInfo.environment["HFC_DEMO_ACTIONS"] else { return }
        for name in actions.split(separator: ",") {
            switch name {
            case "next": model.perform(.nextStep, viaGesture: true)
            case "back": model.perform(.previousStep, viaGesture: true)
            case "start": model.perform(.startTimer, viaGesture: true)
            case "pause": model.perform(.pauseTimer, viaGesture: true)
            default: assertionFailure("Unknown HFC_DEMO_ACTIONS entry '\(name)'")
            }
        }
        #endif
    }

    private func runClock() async {
        while !Task.isCancelled {
            model.tick()
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return // cancelled: the view went away
            }
        }
    }

    /// Runs for as long as cooking mode is on screen; cancellation ends the stream and stops the camera.
    private func runHandTracking() async {
        model.setCameraStatus(.starting)
        guard await CameraPermission.requestIfNeeded() else {
            model.setCameraStatus(CameraPermission.current == .restricted ? .restricted : .denied)
            return
        }
        let pipeline = self.pipeline ?? HandTrackingPipeline()
        self.pipeline = pipeline
        for await event in pipeline.start() {
            model.handle(event)
            if settings.evaluationMode {
                evaluationLogger.record(event)
            }
        }
        pipeline.stop()
    }

    private func autoDismissBanner() async {
        guard let id = model.banner?.id else { return }
        do {
            try await Task.sleep(for: .seconds(1.4))
        } catch {
            return
        }
        withAnimation { model.dismissBanner(id: id) }
    }
}

// MARK: - Subviews

/// A context-aware smart-kitchen suggestion: ✋ or "Yes" switches the device on, ✊ or "Not now" dismisses.
struct KitchenSuggestionCard: View {
    let suggestion: KitchenContextRules.Suggestion
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(suggestion.text, systemImage: suggestion.systemImage)
                .font(.title3.bold())
            HStack(spacing: 12) {
                Text("✋ yes · ✊ no")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Not now", action: onDismiss)
                    .buttonStyle(.bordered)
                Button("Yes", action: onAccept)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.orange.opacity(0.5)))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Reminder of the four gestures, shown while the camera is watching.
private struct GestureHintRow: View {
    var body: some View {
        HStack(spacing: 0) {
            hint("👈", "Next")
            hint("👉", "Back")
            hint("✋", "Start")
            hint("✊", "Pause")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Gestures: swipe left for next, swipe right for back, hold open palm to start the timer, hold a fist to pause it")
    }

    private func hint(_ emoji: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(emoji)
            Text(text)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ControlButton: View {
    let title: String
    let systemImage: String
    var isEnabled = true
    var isProminent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.title2.bold())
                .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isProminent ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(isProminent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.thinMaterial))
        )
        .opacity(isEnabled ? 1 : 0.35)
        .disabled(!isEnabled)
    }
}

private struct TimerCard: View {
    let timer: StepTimer
    let remaining: TimeInterval
    let onToggle: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(statusText)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text(timer.isFinished ? "Done!" : TimerFormatter.string(from: remaining))
                    .font(.system(size: 56, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                    .foregroundStyle(timer.isFinished ? Color.orange : Color.primary)
            }
            Spacer()
            if timer.state != .idle {
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.title2.bold())
                        .frame(width: 56, height: 56)
                        .background(.thinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset timer")
            }
            Button(action: onToggle) {
                Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                    .font(.title.bold())
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(Color.accentColor, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(timer.isRunning ? "Pause timer" : "Start timer")
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private var statusText: String {
        switch timer.state {
        case .idle: return "Timer · \(TimerFormatter.string(from: timer.duration))"
        case .running: return "Running"
        case .paused: return "Paused"
        case .finished: return "Time's up"
        }
    }
}

#Preview {
    CookingView(recipe: Recipe(
        id: "preview",
        title: "Preview Pasta",
        summary: "",
        servings: 2,
        ingredients: ["Pasta"],
        steps: [
            RecipeStep(text: "Bring a large pot of well-salted water to a rolling boil."),
            RecipeStep(text: "Cook the pasta until al dente.", timerSeconds: 540),
            RecipeStep(text: "Drain and serve."),
            RecipeStep(text: "Eat."),
        ]
    ))
    .environment(AppSettings())
    .environment(EvaluationLogger())
    .environment(SmartHomeService())
}
