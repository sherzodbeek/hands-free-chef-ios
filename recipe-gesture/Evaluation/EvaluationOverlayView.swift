import SwiftUI

/// Evaluation-mode panel in cooking mode: live fps / latency / last gesture, plus
/// ground-truth buttons the tester taps right after performing a gesture.
struct EvaluationOverlayView: View {
    let model: CookingViewModel
    let logger: EvaluationLogger

    @State private var groundTruthTapCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                stat(String(format: "%.1f fps", model.processedFrameRate))
                stat(String(format: "%.1f ms", model.averageLatencyMs))
                if model.captureFrameRate < CameraService.nominalFrameRate {
                    stat("🔥 \(model.captureFrameRate) fps cap")
                }
                Spacer(minLength: 0)
                EvaluationExportButton(logger: logger) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.headline)
                }
                .accessibilityLabel("Export evaluation CSV")
            }

            HStack(spacing: 6) {
                Text("Last:")
                    .foregroundStyle(.secondary)
                if let gesture = model.lastGesture {
                    Text("\(gesture.type.emoji) \(gesture.type.displayName) · \(String(format: "%.2f", gesture.confidence))")
                } else {
                    Text("—")
                }
                Spacer(minLength: 0)
                Text(scoreText)
                    .foregroundStyle(.secondary)
            }
            .font(.footnote.monospacedDigit())

            HStack(spacing: 8) {
                Text("I did:")
                    .font(.footnote.bold())
                ForEach(GestureType.allCases, id: \.self) { type in
                    Button {
                        logger.recordGroundTruth(type)
                        groundTruthTapCount += 1
                    } label: {
                        Text(type.emoji)
                            .font(.title2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("I performed \(type.displayName)")
                }
            }
        }
        .padding(12)
        .background(Color.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.yellow.opacity(0.6)))
        .sensoryFeedback(.selection, trigger: groundTruthTapCount)
    }

    private var scoreText: String {
        let summary = logger.evaluation.summary
        return "✓ \(summary.correct)/\(summary.groundTruthCount) · FP \(summary.falsePositives)"
    }

    private func stat(_ text: String) -> some View {
        Text(text)
            .font(.footnote.bold().monospacedDigit())
    }
}
