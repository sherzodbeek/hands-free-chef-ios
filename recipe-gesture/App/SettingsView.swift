import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(EvaluationLogger.self) private var evaluationLogger
    @Environment(SmartHomeService.self) private var smartHome
    @State private var isConfirmingReset = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    Toggle("Camera preview", isOn: $settings.showCameraPreview)
                    Toggle("Draw hand joints", isOn: $settings.showHandJoints)
                } header: {
                    Text("Cooking mode")
                } footer: {
                    Text("Joint drawing is a debug aid that shows what the gesture recogniser sees.")
                }

                Section {
                    NavigationLink {
                        BrokerSettingsView()
                    } label: {
                        LabeledContent("Kitchen hub", value: hubSummary)
                    }
                    Toggle("Flash the light when a timer ends", isOn: $settings.flashLightOnTimer)
                    Toggle("Suggest kitchen devices while cooking", isOn: $settings.kitchenSuggestions)
                } header: {
                    Text("Smart Kitchen")
                } footer: {
                    Text("Suggestions: turn the light on when the camera sees a dark room, and the oven on when a step mentions it. ✋ accepts, ✊ dismisses.")
                }

                Section {
                    Toggle("Evaluation mode", isOn: $settings.evaluationMode)
                } header: {
                    Text("Research")
                } footer: {
                    Text("Logs Vision latency and every recognised gesture, adds ground-truth buttons to cooking mode and lets you export the session as CSV.")
                }

                if settings.evaluationMode || !evaluationLogger.isEmpty {
                    evaluationSection
                }

                Section("About") {
                    LabeledContent("Version", value: Self.versionString)
                    Text("All camera processing happens on this iPhone. Nothing is recorded or sent anywhere.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var evaluationSection: some View {
        let summary = evaluationLogger.evaluation.summary
        let latency = evaluationLogger.latencyStats
        return Section {
            LabeledContent("Frames logged", value: "\(latency.count)")
            LabeledContent("Latency mean / p95", value: String(format: "%.1f / %.1f ms", latency.mean, latency.p95))
            LabeledContent("Ground truth / recognised", value: "\(summary.groundTruthCount) / \(summary.recognizedCount)")
            LabeledContent("Correct", value: "\(summary.correct)")
            LabeledContent("Misclassified", value: "\(summary.misclassified)")
            LabeledContent("Missed", value: "\(summary.missed)")
            LabeledContent("False positives", value: "\(summary.falsePositives)")
            LabeledContent("Accuracy", value: summary.accuracy.map { String(format: "%.1f %%", $0 * 100) } ?? "—")

            EvaluationExportButton(logger: evaluationLogger) {
                Label("Export session CSV", systemImage: "square.and.arrow.up")
            }
            Button("Reset session", role: .destructive) {
                isConfirmingReset = true
            }
            .disabled(evaluationLogger.isEmpty && smartHome.commands.isEmpty)
            .confirmationDialog("Delete all logged frames, gestures and ground truth?", isPresented: $isConfirmingReset, titleVisibility: .visible) {
                Button("Reset session", role: .destructive) {
                    evaluationLogger.reset()
                    smartHome.clearCommandHistory()
                }
            }
        } header: {
            Text("Evaluation session")
        } footer: {
            Text("A recognised gesture counts for a ground-truth tap if it happened up to 3 s before or 1 s after the tap.")
        }
    }

    private var hubSummary: String {
        switch smartHome.status {
        case .notConfigured: return "Not set up"
        case .disconnected: return "Disconnected"
        case .searching: return "Searching…"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .offline: return "Offline"
        case .failed: return "Error"
        }
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
