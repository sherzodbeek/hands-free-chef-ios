import SwiftUI
import UIKit

/// Writes the session CSVs and opens the share sheet. Shows an alert if writing fails.
struct EvaluationExportButton<Label: View>: View {
    let logger: EvaluationLogger
    @Environment(SmartHomeService.self) private var smartHome
    @ViewBuilder let label: () -> Label

    @State private var exportedFiles: ExportedFiles?
    @State private var errorMessage: String?

    var body: some View {
        Button(action: export, label: label)
            .disabled(logger.isEmpty && smartHome.commands.isEmpty)
            .sheet(item: $exportedFiles) { files in
                ShareSheet(items: files.urls)
                    .presentationDetents([.medium, .large])
            }
            .alert("Export failed", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func export() {
        do {
            exportedFiles = ExportedFiles(urls: try CSVExporter.writeFiles(for: logger, commands: smartHome.commands))
        } catch {
            errorMessage = "The evaluation CSV could not be written: \(error.localizedDescription)"
        }
    }

    private struct ExportedFiles: Identifiable {
        let id = UUID()
        let urls: [URL]
    }
}

/// `UIActivityViewController` wrapper (AirDrop, Files, Mail, …).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
