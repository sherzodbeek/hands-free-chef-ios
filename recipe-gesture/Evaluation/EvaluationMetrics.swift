import Foundation

/// A gesture the tester says they performed, stamped when they tapped the button.
nonisolated struct GroundTruthRecord: Equatable, Sendable {
    let time: TimeInterval
    let type: GestureType
}

/// A gesture the app recognised, stamped when the UI received it.
nonisolated struct GestureRecord: Equatable, Sendable {
    let time: TimeInterval
    let type: GestureType
    let confidence: Double
    /// Presentation time of the frame that completed the gesture.
    let frameTimestamp: TimeInterval
}

/// How each logged gesture was judged.
nonisolated enum MatchOutcome: String, Sendable {
    /// Ground truth and recognition agree.
    case correct
    /// A recognition close to the ground truth, but of the wrong type.
    case misclassified
    /// Ground truth with no recognition near it.
    case missed
    /// Recognition with no ground truth near it.
    case falsePositive = "false_positive"
}

nonisolated struct GestureTally: Equatable, Sendable {
    var performed = 0
    var correct = 0
    var recognized = 0
}

nonisolated struct EvaluationSummary: Equatable, Sendable {
    var groundTruthCount = 0
    var recognizedCount = 0
    var correct = 0
    var misclassified = 0
    var missed = 0
    var falsePositives = 0
    var perGesture: [GestureType: GestureTally] = [:]

    /// correct / performed. `nil` until there is ground truth.
    var accuracy: Double? {
        groundTruthCount == 0 ? nil : Double(correct) / Double(groundTruthCount)
    }

    /// correct / recognised. `nil` until something was recognised.
    var precision: Double? {
        recognizedCount == 0 ? nil : Double(correct) / Double(recognizedCount)
    }
}

/// Matches tester ground truth against recognised gestures.
///
/// The tester taps the ground-truth button right *after* performing a gesture, so a
/// recognition counts for a ground-truth tap if it happened up to `maxLeadTime` before the
/// tap or up to `maxLagTime` after it. Matching is greedy in ground-truth order, preferring
/// a recognition of the same type, then the closest in time.
nonisolated struct EvaluationMetrics {
    var maxLeadTime: TimeInterval = 3.0
    var maxLagTime: TimeInterval = 1.0

    struct Result: Equatable {
        var summary: EvaluationSummary
        /// Outcome per ground-truth record, same order as the input.
        var groundTruthOutcomes: [MatchOutcome]
        /// Outcome per recognised gesture, same order as the input.
        var gestureOutcomes: [MatchOutcome]
    }

    func evaluate(groundTruth: [GroundTruthRecord], recognized: [GestureRecord]) -> Result {
        var summary = EvaluationSummary(groundTruthCount: groundTruth.count, recognizedCount: recognized.count)
        var gestureOutcomes = Array(repeating: MatchOutcome.falsePositive, count: recognized.count)
        var groundTruthOutcomes = Array(repeating: MatchOutcome.missed, count: groundTruth.count)
        var used = Set<Int>()

        for record in recognized {
            summary.perGesture[record.type, default: GestureTally()].recognized += 1
        }

        let order = groundTruth.indices.sorted { groundTruth[$0].time < groundTruth[$1].time }
        for truthIndex in order {
            let truth = groundTruth[truthIndex]
            summary.perGesture[truth.type, default: GestureTally()].performed += 1

            let candidates = recognized.indices.filter { index in
                !used.contains(index)
                    && recognized[index].time >= truth.time - maxLeadTime
                    && recognized[index].time <= truth.time + maxLagTime
            }
            let best = candidates.min { a, b in
                let aSame = recognized[a].type == truth.type
                let bSame = recognized[b].type == truth.type
                if aSame != bSame { return aSame }
                return abs(recognized[a].time - truth.time) < abs(recognized[b].time - truth.time)
            }
            guard let best else {
                summary.missed += 1
                continue
            }
            used.insert(best)
            if recognized[best].type == truth.type {
                summary.correct += 1
                summary.perGesture[truth.type, default: GestureTally()].correct += 1
                groundTruthOutcomes[truthIndex] = .correct
                gestureOutcomes[best] = .correct
            } else {
                summary.misclassified += 1
                groundTruthOutcomes[truthIndex] = .misclassified
                gestureOutcomes[best] = .misclassified
            }
        }
        summary.falsePositives = recognized.count - used.count
        return Result(summary: summary, groundTruthOutcomes: groundTruthOutcomes, gestureOutcomes: gestureOutcomes)
    }
}
