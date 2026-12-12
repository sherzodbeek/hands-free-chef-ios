import SwiftUI

/// Where the kitchen hub (MQTT broker) is and how to log in.
struct BrokerSettingsView: View {
    @Environment(BrokerSettings.self) private var broker
    @Environment(SmartHomeService.self) private var smartHome
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var savedPassword = false
    /// Connection settings when the screen opened, to reconnect on leaving if they changed.
    @State private var settingsOnAppear: [String] = []
    @FocusState private var focusedField: Field?

    private enum Field { case host, port, username, password }

    var body: some View {
        @Bindable var broker = broker
        Form {
            Section {
                KitchenStatusRow(status: smartHome.status)
                Button("Connect now") { connect() }
                    .disabled(!broker.isConfigured)
            }

            Section {
                Toggle("Find the hub automatically", isOn: $broker.autoDiscover)
                if !broker.autoDiscover {
                    TextField("Mac’s address, e.g. 192.168.1.20", text: $broker.host)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .host)
                    TextField("Port", value: $broker.port, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .port)
                }
                Toggle("Encrypted connection (TLS)", isOn: $broker.useTLS)
                    .onChange(of: broker.useTLS) { _, useTLS in
                        broker.port = useTLS ? BrokerSettings.defaultTLSPort : BrokerSettings.defaultPlainPort
                    }
            } header: {
                Text("Hub")
            } footer: {
                Text(tlsFooter)
            }

            Section {
                TextField("Username", text: $broker.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .username)
                    .onChange(of: broker.username) { broker.refreshPasswordState() }
                SecureField(broker.hasPassword ? "Saved in Keychain (type to replace)" : "Password", text: $password)
                    .textContentType(.password)
                    .focused($focusedField, equals: .password)
                    .onSubmit(savePassword)
                Button("Save password and connect", action: savePassword)
                    .disabled(password.isEmpty)
            } header: {
                Text("Account")
            } footer: {
                Text("Run ./simulator/setup.sh on your Mac: it prints the username and password. The password is stored in the iPhone’s Keychain, never in plain text.")
            }
        }
        .navigationTitle("Kitchen Hub")
        .onAppear { settingsOnAppear = connectionSnapshot }
        .onDisappear {
            // Changing the address, port, TLS or username takes effect without an extra tap.
            if connectionSnapshot != settingsOnAppear, broker.isConfigured { connect() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: savedPassword)
        .alert("Couldn’t save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var tlsFooter: String {
        guard broker.useTLS else {
            return "Without TLS, commands and the password travel unencrypted. Use only for testing."
        }
        if BrokerSettings.loadPinnedCA() != nil {
            return "Certificate pinning is on: the app trusts only the hub whose certificate was created by simulator/setup.sh."
        }
        return "No pinned certificate in this build, so the system’s trusted authorities are used. Run simulator/setup.sh and rebuild to pin the simulator’s certificate."
    }

    private var connectionSnapshot: [String] {
        [String(broker.autoDiscover), broker.host, String(broker.port), String(broker.useTLS), broker.username]
    }

    private func savePassword() {
        guard !password.isEmpty else { return }
        do {
            try broker.setPassword(password)
            password = ""
            savedPassword.toggle()
            focusedField = nil
            connect()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connect() {
        smartHome.connect(settings: broker)
    }
}

/// One-line connection status with an icon, used in settings and on the kitchen screen.
struct KitchenStatusRow: View {
    let status: SmartHomeService.ConnectionStatus

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
    }

    private var title: String {
        switch status {
        case .notConfigured: return "Not set up"
        case .disconnected: return "Disconnected"
        case .searching: return "Looking for the hub on this Wi-Fi…"
        case .connecting(let attempt): return attempt > 1 ? "Reconnecting (try \(attempt))…" : "Connecting…"
        case .connected(let secure): return secure ? "Connected · encrypted" : "Connected · not encrypted"
        case .offline: return "Offline, retrying"
        case .failed: return "Can’t connect"
        }
    }

    private var detail: String? {
        switch status {
        case .offline(let reason), .failed(let reason): return reason
        case .searching: return "Start ./simulator/run.sh on your Mac, on the same Wi-Fi."
        case .notConfigured: return "Add the hub password in Settings → Smart Kitchen."
        default: return nil
        }
    }

    private var icon: String {
        switch status {
        case .connected(let secure): return secure ? "lock.fill" : "lock.open.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .notConfigured: return "gearshape"
        case .disconnected: return "pause.circle"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    private var color: Color {
        switch status {
        case .connected(let secure): return secure ? .green : .orange
        case .failed: return .red
        case .offline: return .orange
        default: return .secondary
        }
    }
}
