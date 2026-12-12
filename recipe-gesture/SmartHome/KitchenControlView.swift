import SwiftUI

/// Full-screen hands-free control of the kitchen devices, readable from about a metre away.
struct KitchenControlView: View {
    @State private var model: KitchenControlViewModel
    /// Created when tracking starts, not in the initialiser: SwiftUI re-creates this view value
    /// whenever its parent updates, and each would build a new capture session.
    @State private var pipeline: HandTrackingPipeline?
    @State private var trackingAttempt = 0
    @State private var motion = MotionMonitor()
    @Environment(AppSettings.self) private var settings
    @Environment(EvaluationLogger.self) private var evaluationLogger
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    init(home: SmartHomeService) {
        _model = State(initialValue: KitchenControlViewModel(home: home))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if model.tracking.cameraStatus == .denied || model.tracking.cameraStatus == .restricted {
                CameraAccessCard(isRestricted: model.tracking.cameraStatus == .restricted)
            }
            deviceStrip
            selectedDeviceCard
            if motion.isMoving {
                Label("Phone is moving · gestures paused", systemImage: "iphone.radiowaves.left.and.right")
                    .font(.subheadline.bold())
                    .foregroundStyle(.orange)
            } else if model.tracking.cameraStatus == .running {
                KitchenGestureHints()
            }
            controls
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { bannerOverlay }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            motion.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            motion.stop()
        }
        .onChange(of: motion.isMoving) { _, moving in model.gesturesPaused = moving }
        .task(id: trackingAttempt) { await runHandTracking() }
        .task { await runDemoActionsFromLaunchEnvironment() }
        .task(id: model.banner?.id) { await autoDismissBanner() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, model.tracking.cameraStatus == .denied, CameraPermission.current == .authorized {
                trackingAttempt += 1
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.gestureFeedbackCount)
        // One tick per 10 % while pinching, not one per frame.
        .sensoryFeedback(.selection, trigger: model.adjustingLevel.map { $0 / 10 })
        .overlay(alignment: .bottom) { KitchenNoticeOverlay(home: model.home).padding(.bottom, 96) }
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
            .accessibilityLabel("Close hands-free control")

            VStack(alignment: .leading, spacing: 2) {
                Text("Smart Kitchen").font(.headline)
                if let index = model.selectedIndex {
                    Text("\(index + 1) / \(model.home.devices.count)")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                }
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

    private var deviceStrip: some View {
        HStack(spacing: 10) {
            ForEach(model.home.devices) { device in
                Button {
                    model.select(device.id)
                } label: {
                    Image(systemName: device.config.kind.systemImage)
                        .font(.title3)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(device.id == model.selectedDevice?.id ? Color.white : (device.isOn ? Color.accentColor : Color.secondary))
                        .background(
                            device.id == model.selectedDevice?.id ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.thinMaterial),
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(device.config.name), \(device.statusText)")
            }
        }
    }

    @ViewBuilder
    private var selectedDeviceCard: some View {
        if let device = model.selectedDevice {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 18) {
                    Image(systemName: device.config.kind.systemImage)
                        .font(.system(size: 56))
                        .foregroundStyle(device.isOn && device.online ? Color.white : Color.secondary)
                        .frame(width: 104, height: 104)
                        .background(device.isOn && device.online ? Color.accentColor : Color(.tertiarySystemFill), in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.config.name)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .minimumScaleFactor(0.6)
                        Text(device.statusText)
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    if device.pendingRequestID != nil {
                        ProgressView()
                    }
                }

                if device.config.level {
                    LevelMeter(
                        level: model.adjustingLevel ?? device.state?.level ?? 0,
                        isAdjusting: model.adjustingLevel != nil,
                        name: device.config.kind.levelName
                    )
                }

                if model.pendingConfirmation?.deviceID == device.id {
                    Label("Hold ✋ again to switch on", systemImage: "exclamationmark.shield.fill")
                        .font(.title3.bold())
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(20)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .opacity(device.online ? 1 : 0.6)
        } else {
            ContentUnavailableView("No devices", systemImage: "house", description: Text("Start the kitchen simulator and connect in Settings."))
                .frame(maxHeight: .infinity)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            controlButton("Previous", systemImage: "chevron.left") { model.perform(.swipeRight) }
            controlButton(model.selectedDevice?.config.kind.offLabel ?? "Off", systemImage: "power") { model.perform(.fist) }
            controlButton(model.selectedDevice?.config.kind.onLabel ?? "On", systemImage: "power", prominent: true) { model.perform(.openPalm) }
            controlButton("Next", systemImage: "chevron.right") { model.perform(.swipeLeft) }
        }
    }

    private func controlButton(_ title: String, systemImage: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.title2.bold())
                Text(title).font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.thinMaterial))
        )
        .disabled(model.home.devices.isEmpty)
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

    private func runHandTracking() async {
        model.tracking.setCameraStatus(.starting)
        guard await CameraPermission.requestIfNeeded() else {
            model.tracking.setCameraStatus(CameraPermission.current == .restricted ? .restricted : .denied)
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

    /// DEBUG only, for simulator tests: `HFC_DEMO_ACTIONS=next,on,off,back` performs those
    /// gestures one second apart, after the devices have had time to appear.
    private func runDemoActionsFromLaunchEnvironment() async {
        #if DEBUG
        guard let actions = ProcessInfo.processInfo.environment["HFC_DEMO_ACTIONS"] else { return }
        for name in actions.split(separator: ",") {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            switch name {
            case "next": model.perform(.swipeLeft)
            case "back": model.perform(.swipeRight)
            case "on": model.perform(.openPalm)
            case "off": model.perform(.fist)
            default: assertionFailure("Unknown HFC_DEMO_ACTIONS entry '\(name)'")
            }
        }
        #endif
    }

    private func autoDismissBanner() async {
        guard let id = model.banner?.id else { return }
        do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
        withAnimation { model.dismissBanner(id: id) }
    }
}

/// Big horizontal meter for brightness / speed / blinds; highlighted while pinch-adjusting.
private struct LevelMeter: View {
    let level: Int
    let isAdjusting: Bool
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.headline).foregroundStyle(.secondary)
                Spacer()
                Text("\(level)%")
                    .font(.system(size: isAdjusting ? 56 : 34, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(isAdjusting ? Color.orange : Color.accentColor)
                        .frame(width: proxy.size.width * CGFloat(level) / 100)
                }
            }
            .frame(height: isAdjusting ? 28 : 16)
            if isAdjusting {
                Text("Raise or lower your hand · open your fingers to finish")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.snappy, value: level)
        .animation(.snappy, value: isAdjusting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(level) percent")
    }
}

/// Reminder of the kitchen gestures, shown while the camera is watching.
private struct KitchenGestureHints: View {
    var body: some View {
        HStack(spacing: 0) {
            hint("👈👉", "Device")
            hint("✋", "On")
            hint("✊", "Off")
            hint("🤏↕️", "Level")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Gestures: swipe to change device, open palm for on, fist for off, pinch and move your hand up or down to set the level")
    }

    private func hint(_ emoji: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(emoji)
            Text(text)
        }
        .frame(maxWidth: .infinity)
    }
}
