import XCTest
@testable import recipe_gesture

final class EvaluationMetricsTests: XCTestCase {
    private let metrics = EvaluationMetrics()

    private func gesture(_ type: GestureType, at time: TimeInterval) -> GestureRecord {
        GestureRecord(time: time, type: type, confidence: 0.9, frameTimestamp: time)
    }

    func testCorrectMissedMisclassifiedAndFalsePositive() {
        let truth = [
            GroundTruthRecord(time: 10, type: .swipeLeft),   // recognised 0.4 s earlier → correct
            GroundTruthRecord(time: 20, type: .openPalm),    // nothing nearby → missed
            GroundTruthRecord(time: 30, type: .fist),        // recognised as palm → misclassified
        ]
        let recognized = [
            gesture(.swipeLeft, at: 9.6),
            gesture(.openPalm, at: 29.5),
            gesture(.swipeRight, at: 40),                    // no tap nearby → false positive
        ]

        let result = metrics.evaluate(groundTruth: truth, recognized: recognized)

        XCTAssertEqual(result.summary.correct, 1)
        XCTAssertEqual(result.summary.missed, 1)
        XCTAssertEqual(result.summary.misclassified, 1)
        XCTAssertEqual(result.summary.falsePositives, 1)
        XCTAssertEqual(result.summary.accuracy ?? -1, 1.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(result.summary.precision ?? -1, 1.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(result.groundTruthOutcomes, [.correct, .missed, .misclassified])
        XCTAssertEqual(result.gestureOutcomes, [.correct, .misclassified, .falsePositive])
    }

    func testSameTypeIsPreferredOverCloserWrongType() {
        let truth = [GroundTruthRecord(time: 10, type: .fist)]
        let recognized = [gesture(.fist, at: 8), gesture(.openPalm, at: 9.9)]

        let result = metrics.evaluate(groundTruth: truth, recognized: recognized)

        XCTAssertEqual(result.gestureOutcomes, [.correct, .falsePositive])
    }

    func testRecognitionOutsideWindowDoesNotMatch() {
        let truth = [GroundTruthRecord(time: 10, type: .fist)]
        let recognized = [gesture(.fist, at: 6.9), gesture(.fist, at: 11.1)]

        let result = metrics.evaluate(groundTruth: truth, recognized: recognized)

        XCTAssertEqual(result.summary.missed, 1)
        XCTAssertEqual(result.summary.falsePositives, 2)
    }

    func testEachRecognitionMatchesAtMostOneTap() {
        let truth = [GroundTruthRecord(time: 10, type: .swipeLeft), GroundTruthRecord(time: 10.5, type: .swipeLeft)]
        let recognized = [gesture(.swipeLeft, at: 9.5)]

        let result = metrics.evaluate(groundTruth: truth, recognized: recognized)

        XCTAssertEqual(result.summary.correct, 1)
        XCTAssertEqual(result.summary.missed, 1)
    }

    func testPerGestureTallies() {
        let truth = [GroundTruthRecord(time: 10, type: .openPalm), GroundTruthRecord(time: 20, type: .openPalm)]
        let recognized = [gesture(.openPalm, at: 9.5)]

        let tally = metrics.evaluate(groundTruth: truth, recognized: recognized).summary.perGesture[.openPalm]

        XCTAssertEqual(tally, GestureTally(performed: 2, correct: 1, recognized: 1))
    }

    func testEmptySessionHasNoRatios() {
        let summary = metrics.evaluate(groundTruth: [], recognized: []).summary
        XCTAssertNil(summary.accuracy)
        XCTAssertNil(summary.precision)
    }

    func testLatencyStats() {
        let stats = LatencyStats(latencies: (1...20).map(Double.init))
        XCTAssertEqual(stats.mean, 10.5, accuracy: 1e-9)
        XCTAssertEqual(stats.median, 10)
        XCTAssertEqual(stats.p95, 19)
        XCTAssertEqual(stats.max, 20)
        XCTAssertEqual(LatencyStats(latencies: []).count, 0)
    }
}

@MainActor
final class EvaluationLoggerTests: XCTestCase {
    private var now: TimeInterval = 100

    private func makeLogger() -> EvaluationLogger {
        EvaluationLogger(
            clock: { [unowned self] in self.now },
            wallClock: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
    }

    private func frame(latency: Double, hand: Bool) -> HandTrackingEvent {
        .frame(FrameSample(
            hand: hand ? SyntheticHand.frame(at: now) : nil,
            timestamp: now,
            latencyMs: latency,
            droppedFrames: 2
        ))
    }

    func testRecordsFramesGesturesAndGroundTruth() {
        let logger = makeLogger()
        XCTAssertTrue(logger.isEmpty)

        logger.record(.frameRateChanged(15))
        logger.record(frame(latency: 12.5, hand: true))
        now += 0.5
        logger.record(.gesture(RecognizedGesture(type: .swipeLeft, timestamp: 100.4, confidence: 0.8)))
        now += 0.5
        logger.recordGroundTruth(.swipeLeft)

        XCTAssertEqual(logger.frames, [FrameRecord(time: 100, frameTimestamp: 100, latencyMs: 12.5, handDetected: true, droppedFrames: 2, captureFrameRate: 15)])
        XCTAssertEqual(logger.gestures.map(\.type), [.swipeLeft])
        XCTAssertEqual(logger.groundTruth, [GroundTruthRecord(time: 101, type: .swipeLeft)])
        XCTAssertEqual(logger.sessionTime(101), 1)
        XCTAssertEqual(logger.evaluation.summary.correct, 1)
    }

    func testResetClearsSession() {
        let logger = makeLogger()
        logger.record(frame(latency: 10, hand: false))
        logger.recordGroundTruth(.fist)
        logger.reset()
        XCTAssertTrue(logger.isEmpty)
        XCTAssertNil(logger.sessionStartDate)
    }

    func testEventsCSV() {
        let logger = makeLogger()
        logger.record(frame(latency: 12.5, hand: true))
        now += 0.25
        logger.record(.gesture(RecognizedGesture(type: .openPalm, timestamp: 100.2, confidence: 0.75)))
        now += 0.25
        logger.recordGroundTruth(.openPalm)
        now += 0.25
        logger.recordGroundTruth(.fist)

        let lines = CSVExporter.eventsCSV(for: logger).split(separator: "\n").map(String.init)

        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(lines[0], CSVExporter.eventsHeader)
        XCTAssertTrue(lines[1].hasPrefix("frame,0.000,"), lines[1])
        XCTAssertTrue(lines[1].hasSuffix(",100.000,,,12.500,1,2,30,"), lines[1])
        XCTAssertTrue(lines[2].hasPrefix("gesture,0.250,"), lines[2])
        XCTAssertTrue(lines[2].hasSuffix(",openPalm,0.750,,,,,correct"), lines[2])
        XCTAssertTrue(lines[3].hasSuffix(",openPalm,,,,,,correct"), lines[3])
        XCTAssertTrue(lines[4].hasPrefix("ground_truth,0.750,"), lines[4])
        XCTAssertTrue(lines[4].hasSuffix(",fist,,,,,,missed"), lines[4])
        for line in lines {
            XCTAssertEqual(line.filter { $0 == "," }.count, 10, "Every row must have 11 columns: \(line)")
        }
    }

    func testSummaryCSVContainsKeyMetrics() {
        let logger = makeLogger()
        logger.record(frame(latency: 10, hand: true))
        now += 1
        logger.record(frame(latency: 20, hand: false))
        logger.recordGroundTruth(.fist)

        let csv = CSVExporter.summaryCSV(for: logger)

        XCTAssertTrue(csv.hasPrefix("metric,value\n"))
        XCTAssertTrue(csv.contains("frames_processed,2\n"))
        XCTAssertTrue(csv.contains("latency_mean_ms,15.000\n"))
        XCTAssertTrue(csv.contains("missed,1\n"))
        XCTAssertTrue(csv.contains("accuracy,0.000\n"))
        XCTAssertTrue(csv.contains("fist_performed,1\n"))
    }

    func testWriteFilesCreatesBothCSVs() throws {
        let logger = makeLogger()
        logger.recordGroundTruth(.fist)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let urls = try CSVExporter.writeFiles(for: logger, to: directory)

        XCTAssertEqual(urls.count, 3)
        XCTAssertTrue(urls[2].lastPathComponent.hasSuffix("-commands.csv"))
        XCTAssertTrue(urls[0].lastPathComponent.hasSuffix("-events.csv"))
        XCTAssertTrue(urls[1].lastPathComponent.hasSuffix("-summary.csv"))
        XCTAssertTrue(try String(contentsOf: urls[0], encoding: .utf8).contains("ground_truth"))
    }

    func testCSVEscaping() {
        XCTAssertEqual(CSVExporter.escape("plain"), "plain")
        XCTAssertEqual(CSVExporter.escape("a,b"), "\"a,b\"")
        XCTAssertEqual(CSVExporter.escape("say \"hi\""), "\"say \"\"hi\"\"\"")
    }

    func testCommandCSVAndSummary() {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let commands = [
            SmartHomeService.CommandRecord(id: "a", deviceID: "light", deviceName: "Kitchen light", summary: "on", source: .gesture, sentAt: sent, brokerAckMs: 4, roundTripMs: 40, outcome: .confirmed),
            SmartHomeService.CommandRecord(id: "b", deviceID: "fan", deviceName: "Extractor fan", summary: "level 60", source: .touch, sentAt: sent, brokerAckMs: 6, roundTripMs: 60, outcome: .confirmed),
            SmartHomeService.CommandRecord(id: "c", deviceID: "oven", deviceName: "Oven", summary: "on", source: .gesture, sentAt: sent, brokerAckMs: nil, roundTripMs: nil, outcome: .timedOut),
            SmartHomeService.CommandRecord(id: "d", deviceID: "oven", deviceName: "Oven", summary: "off", source: .gesture, sentAt: sent, brokerAckMs: nil, roundTripMs: nil, outcome: .pending),
        ]

        let lines = CSVExporter.commandsCSV(commands).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, CSVExporter.commandsHeader)
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines[1].hasSuffix(",light,on,gesture,confirmed,4.000,40.000"), lines[1])
        XCTAssertTrue(lines[3].hasSuffix(",oven,on,gesture,timed_out,,"), lines[3])

        let summary = Dictionary(uniqueKeysWithValues: CSVExporter.commandSummaryRows(commands))
        XCTAssertEqual(summary["device_commands"], "3", "Pending commands are not counted yet")
        XCTAssertEqual(summary["device_commands_by_gesture"], "2")
        XCTAssertEqual(summary["device_commands_confirmed"], "2")
        XCTAssertEqual(summary["device_command_success_rate"], "0.667")
        XCTAssertEqual(summary["device_round_trip_mean_ms"], "50.000")
        XCTAssertEqual(summary["broker_ack_mean_ms"], "5.000")
    }
}
