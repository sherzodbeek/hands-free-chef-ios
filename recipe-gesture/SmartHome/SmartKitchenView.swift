import SwiftUI

/// The Kitchen tab: connection status, every device with touch controls, recent commands and
/// the entry to hands-free control.
struct SmartKitchenView: View {
    @Environment(SmartHomeService.self) private var home
    @Environment(BrokerSettings.self) private var broker
    @State private var isShowingSettings = false
    @State private var isHandsFree = false
    @State private var deviceAwaitingConfirmation: SmartDevice?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statusCard
                    if home.devices.isEmpty {
                        emptyState
                    } else {
                        handsFreeButton
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14)], spacing: 14) {
                            ForEach(home.devices) { device in
                                DeviceCardView(device: device, onPower: { power($0, device) }, onLevel: { level in
                                    home.setLevel(level, deviceID: device.id, source: .touch)
                                })
                            }
                        }
                        recentCommands
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Smart Kitchen")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .fullScreenCover(isPresented: $isHandsFree) {
                KitchenControlView(home: home)
            }
            .confirmationDialog(
                "Switch the \(deviceAwaitingConfirmation?.config.name.lowercased() ?? "device") on?",
                isPresented: Binding(get: { deviceAwaitingConfirmation != nil }, set: { if !$0 { deviceAwaitingConfirmation = nil } }),
                titleVisibility: .visible
            ) {
                Button("Switch on") {
                    if let device = deviceAwaitingConfirmation {
                        home.setPower(true, deviceID: device.id, source: .touch)
                    }
                }
            } message: {
                Text("This device can get hot. Make sure nothing is on or in it that shouldn’t be.")
            }
            .overlay(alignment: .bottom) { KitchenNoticeOverlay(home: home) }
            .onAppear {
                #if DEBUG
                // DEBUG only, for simulator screenshots: HFC_HANDS_FREE=1 opens hands-free control.
                if ProcessInfo.processInfo.environment["HFC_HANDS_FREE"] == "1" { isHandsFree = true }
                #endif
            }
        }
    }

    // MARK: - Sections

    private var statusCard: some View {
        HStack {
            KitchenStatusRow(status: home.status)
            Spacer()
            if case .notConfigured = home.status {
                Button("Set up") { isShowingSettings = true }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No devices yet", systemImage: "house")
        } description: {
            Text(home.isConnected
                 ? "Connected, but no device has announced itself. Is the simulator running?"
                 : "Start the kitchen simulator on your Mac with ./simulator/run.sh, then connect in Settings → Smart Kitchen.")
        }
    }

    private var handsFreeButton: some View {
        Button {
            isHandsFree = true
        } label: {
            Label("Hands-free control", systemImage: "hand.raised.fill")
                .font(.title3.bold())
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!home.isConnected)
    }

    @ViewBuilder
    private var recentCommands: some View {
        let recent = home.commands.suffix(5).reversed()
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent commands").font(.headline)
                ForEach(Array(recent)) { record in
                    HStack {
                        Text(record.source == .gesture ? "✋" : (record.source == .automation ? "⚙️" : "👆"))
                        Text("\(record.deviceName) \(record.summary)")
                        Spacer()
                        Text(Self.outcomeText(record))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle([.timedOut, .failed].contains(record.outcome) ? Color.red : Color.secondary)
                    }
                    .font(.subheadline)
                }
            }
            .padding()
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    // MARK: - Actions

    private func power(_ on: Bool, _ device: SmartDevice) {
        if on && device.config.confirm {
            deviceAwaitingConfirmation = device
        } else {
            home.setPower(on, deviceID: device.id, source: .touch)
        }
    }

    static func outcomeText(_ record: SmartHomeService.CommandRecord) -> String {
        switch record.outcome {
        case .pending: return "sending…"
        case .confirmed: return record.roundTripMs.map { String(format: "%.0f ms", $0) } ?? "done"
        case .timedOut: return "no reply"
        case .failed: return "failed"
        case .superseded: return "replaced"
        }
    }
}

/// A smart-kitchen message ("Kitchen light didn’t respond.") shown for a few seconds at the
/// bottom of whichever screen is open.
struct KitchenNoticeOverlay: View {
    let home: SmartHomeService

    var body: some View {
        Group {
            if let notice = home.notice {
                Label(notice.text, systemImage: notice.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .font(.subheadline.bold())
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.snappy, value: home.notice)
        .task(id: home.notice?.id) {
            guard let id = home.notice?.id else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            home.clearNotice(id: id)
        }
    }
}

/// One device: icon, name, state, on/off and (if supported) a level slider.
struct DeviceCardView: View {
    let device: SmartDevice
    let onPower: (Bool) -> Void
    let onLevel: (Int) -> Void

    @State private var sliderValue: Double = 0
    @State private var isDragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: device.config.kind.systemImage)
                    .font(.title2)
                    .foregroundStyle(device.isOn && device.online ? Color.white : Color.secondary)
                    .frame(width: 44, height: 44)
                    .background(device.isOn && device.online ? Color.accentColor : Color(.tertiarySystemFill), in: Circle())
                Spacer()
                if device.pendingRequestID != nil {
                    ProgressView()
                }
                Circle()
                    .fill(device.online ? Color.green : Color.red)
                    .frame(width: 10, height: 10)
                    .accessibilityLabel(device.online ? "Online" : "Offline")
            }
            Text(device.config.name).font(.headline).lineLimit(1)
            Text(device.statusText).font(.subheadline).foregroundStyle(.secondary)

            if device.config.level {
                Slider(value: $sliderValue, in: 0...100, step: 5) { editing in
                    isDragging = editing
                    if !editing { onLevel(Int(sliderValue)) }
                }
                // Grey while off: the slider then shows the remembered level, not a live one.
                .tint(device.isOn ? Color.accentColor : Color.secondary)
                .disabled(!device.online)
                .accessibilityLabel(device.config.kind.levelName)
                .accessibilityValue("\(Int(sliderValue)) percent\(device.isOn ? "" : ", off")")
            }

            Button(device.isOn ? (device.config.kind == .blinds ? "Close" : "Turn off") : (device.config.kind == .blinds ? "Open" : "Turn on")) {
                onPower(!device.isOn)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
            .disabled(!device.online)

            if let roundTrip = device.lastRoundTripMs {
                Text(String(format: "Confirmed in %.0f ms", roundTrip))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
        .opacity(device.online ? 1 : 0.6)
        .onAppear { sliderValue = Double(device.state?.level ?? 0) }
        .onChange(of: device.state?.level) { _, level in
            if !isDragging { sliderValue = Double(level ?? 0) }
        }
        .accessibilityElement(children: .contain)
    }
}
