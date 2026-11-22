import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(EvaluationLogger.self) private var evaluationLogger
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
            .disabled(evaluationLogger.isEmpty)
            .confirmationDialog("Delete all logged frames, gestures and ground truth?", isPresented: $isConfirmingReset, titleVisibility: .visible) {
                Button("Reset session", role: .destructive) { evaluationLogger.reset() }
            }
        } header: {
            Text("Evaluation session")
        } footer: {
            Text("A recognised gesture counts for a ground-truth tap if it happened up to 3 s before or 1 s after the tap.")
        }
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
