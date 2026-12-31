import Foundation

public enum FSRSCalibrator {
    public static let minimumSampleCount = 50

    public enum Result: Sendable, Equatable {
        case calibrated(weights: [Double], sampleCount: Int)
        case insufficientSamples(current: Int, required: Int)
    }

    /// Pure local bounded coordinate-descent calibration over `ReviewLog` history.
    public static func calibrate(logs: [ReviewLog], cards: [ReviewCard]) -> Result {
        let activeLogs = logs.filter { $0.deletedAt == nil }
        guard activeLogs.count >= minimumSampleCount else {
            return .insufficientSamples(current: activeLogs.count, required: minimumSampleCount)
        }

        var logsByCard: [String: [ReviewLog]] = [:]
        for log in activeLogs {
            logsByCard[log.cardID, default: []].append(log)
        }
        for cardID in logsByCard.keys {
            logsByCard[cardID]?.sort { $0.reviewedAt < $1.reviewedAt }
        }

        let cardIDs = Set(cards.filter { $0.deletedAt == nil }.map(\.id))
        let sequences: [[(elapsedDays: Double, recall: Double, grade: Int)]] = logsByCard.compactMap { cardID, items in
            guard cardIDs.isEmpty || cardIDs.contains(cardID), items.count >= 2 else { return nil }
            var steps: [(Double, Double, Int)] = []
            var prevDate: Date?
            for item in items {
                guard let currentDate = Timestamp.date(from: item.reviewedAt) else { continue }
                let elapsed = prevDate.map { max(0.01, currentDate.timeIntervalSince($0) / 86_400) } ?? 0
                let recall = item.rating == .again ? 0.0 : 1.0
                steps.append((elapsed, recall, item.rating.fsrsGrade))
                prevDate = currentDate
            }
            return steps.count >= 2 ? steps : nil
        }

        guard !sequences.isEmpty else {
            return .calibrated(weights: ReviewScheduler.fsrs56DefaultWeights, sampleCount: activeLogs.count)
        }

        // Bounded coordinate tuning over key recall growth (w[8]) and forget decay (w[11]) parameters
        // to minimize binary cross-entropy loss locally without external libraries.
        var bestWeights = ReviewScheduler.fsrs56DefaultWeights
        var bestLoss = logLoss(weights: bestWeights, sequences: sequences)

        let candidateIndices = [0, 1, 2, 3, 8, 11]
        let stepSizes = [0.25, 0.1]
        for step in stepSizes {
            for idx in candidateIndices {
                for sign in [-1.0, 1.0] {
                    var trial = bestWeights
                    trial[idx] = max(0.05, trial[idx] * (1.0 + sign * step))
                    let trialLoss = logLoss(weights: trial, sequences: sequences)
                    if trialLoss < bestLoss {
                        bestLoss = trialLoss
                        bestWeights = trial
                    }
                }
            }
        }

        return .calibrated(weights: bestWeights, sampleCount: activeLogs.count)
    }

    private static func logLoss(
        weights: [Double],
        sequences: [[(elapsedDays: Double, recall: Double, grade: Int)]]
    ) -> Double {
        var total = 0.0
        var count = 0
        for seq in sequences {
            var stability = max(0.1, weights[max(0, min(3, seq[0].grade - 1))])
            for step in seq.dropFirst() {
                let p = min(0.999, max(0.001, ReviewScheduler.retrievability(elapsedDays: step.elapsedDays, stability: stability)))
                let y = step.recall
                total += -(y * log(p) + (1 - y) * log(1 - p))
                count += 1
                if y == 0 {
                    stability = max(0.1, stability * min(0.9, weights[11] * 0.25))
                } else {
                    stability = max(0.1, stability * (1 + exp(weights[8]) * 0.15))
                }
            }
        }
        return count > 0 ? total / Double(count) : 0
    }
}
