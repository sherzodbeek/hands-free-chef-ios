import Foundation

/// Turns an evaluation session into two CSV files:
/// - `…-events.csv`: one row per frame, recognised gesture and ground-truth tap, in time order.
/// - `…-summary.csv`: `metric,value` rows (latency, fps, accuracy, false positives, misses, per gesture).
struct CSVExporter {
    static let eventsHeader = "record,session_time_s,wall_time,frame_pts_s,gesture,confidence,latency_ms,hand_detected,dropped_frames,capture_fps,outcome"

    private static let wallTimeFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let fileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    // MARK: - Events

    static func eventsCSV(for logger: EvaluationLogger) -> String {
        let evaluation = logger.evaluation
        var rows: [(time: TimeInterval, order: Int, fields: [String])] = []

        for frame in logger.frames {
            rows.append((frame.time, 0, [
                "frame", seconds(logger.sessionTime(frame.time)), wallTime(logger, frame.time), seconds(frame.frameTimestamp),
                "", "", decimal(frame.latencyMs), frame.handDetected ? "1" : "0",
                String(frame.droppedFrames), String(frame.captureFrameRate), "",
            ]))
        }
        for (index, gesture) in logger.gestures.enumerated() {
            rows.append((gesture.time, 1, [
                "gesture", seconds(logger.sessionTime(gesture.time)), wallTime(logger, gesture.time), seconds(gesture.frameTimestamp),
                gesture.type.rawValue, decimal(gesture.confidence), "", "", "", "",
                evaluation.gestureOutcomes[index].rawValue,
            ]))
        }
        for (index, truth) in logger.groundTruth.enumerated() {
            rows.append((truth.time, 2, [
                "ground_truth", seconds(logger.sessionTime(truth.time)), wallTime(logger, truth.time), "",
                truth.type.rawValue, "", "", "", "", "",
                evaluation.groundTruthOutcomes[index].rawValue,
            ]))
        }

        rows.sort { ($0.time, $0.order) < ($1.time, $1.order) }
        let lines = [eventsHeader] + rows.map { $0.fields.map(escape).joined(separator: ",") }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Summary

    static func summaryCSV(for logger: EvaluationLogger) -> String {
        let summary = logger.evaluation.summary
        let latency = logger.latencyStats
        let duration = sessionDuration(logger)

        var rows: [(String, String)] = [
            ("session_start", logger.sessionStartDate.map { wallTimeFormatter.string(from: $0) } ?? ""),
            ("session_duration_s", seconds(duration)),
            ("frames_processed", String(logger.frames.count)),
            ("frames_dropped_vision_busy", String(logger.frames.last?.droppedFrames ?? 0)),
            ("mean_processed_fps", duration > 0 ? decimal(Double(logger.frames.count) / duration) : ""),
            ("frames_with_hand", String(logger.frames.filter(\.handDetected).count)),
            ("latency_mean_ms", decimal(latency.mean)),
            ("latency_median_ms", decimal(latency.median)),
            ("latency_p95_ms", decimal(latency.p95)),
            ("latency_max_ms", decimal(latency.max)),
            ("ground_truth_gestures", String(summary.groundTruthCount)),
            ("recognized_gestures", String(summary.recognizedCount)),
            ("correct", String(summary.correct)),
            ("misclassified", String(summary.misclassified)),
            ("missed", String(summary.missed)),
            ("false_positives", String(summary.falsePositives)),
            ("accuracy", summary.accuracy.map(decimal) ?? ""),
            ("precision", summary.precision.map(decimal) ?? ""),
            ("match_window_before_tap_s", decimal(logger.metrics.maxLeadTime)),
            ("match_window_after_tap_s", decimal(logger.metrics.maxLagTime)),
        ]
        for type in GestureType.allCases {
            let tally = summary.perGesture[type] ?? GestureTally()
            rows.append(("\(type.rawValue)_performed", String(tally.performed)))
            rows.append(("\(type.rawValue)_correct", String(tally.correct)))
            rows.append(("\(type.rawValue)_recognized", String(tally.recognized)))
            rows.append(("\(type.rawValue)_recall", tally.performed > 0 ? decimal(Double(tally.correct) / Double(tally.performed)) : ""))
        }

        let lines = ["metric,value"] + rows.map { "\(escape($0.0)),\(escape($0.1))" }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Files

    /// Writes both CSVs into `directory` and returns their URLs (events first).
    static func writeFiles(for logger: EvaluationLogger, to directory: URL = FileManager.default.temporaryDirectory) throws -> [URL] {
        let stamp = fileDateFormatter.string(from: logger.sessionStartDate ?? Date())
        let eventsURL = directory.appendingPathComponent("HandsFreeChef-eval-\(stamp)-events.csv")
        let summaryURL = directory.appendingPathComponent("HandsFreeChef-eval-\(stamp)-summary.csv")
        try eventsCSV(for: logger).write(to: eventsURL, atomically: true, encoding: .utf8)
        try summaryCSV(for: logger).write(to: summaryURL, atomically: true, encoding: .utf8)
        return [eventsURL, summaryURL]
    }

    // MARK: - Formatting

    nonisolated static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func sessionDuration(_ logger: EvaluationLogger) -> TimeInterval {
        let times = logger.frames.map(\.time) + logger.gestures.map(\.time) + logger.groundTruth.map(\.time)
        guard let last = times.max() else { return 0 }
        return logger.sessionTime(last)
    }

    private nonisolated static func seconds(_ value: TimeInterval) -> String { String(format: "%.3f", value) }
    private nonisolated static func decimal(_ value: Double) -> String { String(format: "%.3f", value) }

    private static func wallTime(_ logger: EvaluationLogger, _ time: TimeInterval) -> String {
        logger.wallDate(time).map { wallTimeFormatter.string(from: $0) } ?? ""
    }
}
