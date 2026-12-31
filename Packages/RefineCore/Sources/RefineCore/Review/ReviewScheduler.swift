import Foundation

public enum ReviewScheduler {
    /// FSRS-5/6 19-parameter default weights (includes same-day stability w[17], w[18]).
    public static let fsrs56DefaultWeights: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046,
        1.54575, 0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315,
        2.9898, 0.51655, 0.6621,
    ]

    public static let defaultWeights: [Double] = fsrs56DefaultWeights
    public static let requestRetention = 0.9
    private static let decay = -0.5
    private static let factor = 19.0 / 81.0

    public static func apply(
        card: ReviewCard,
        rating: ReviewRating,
        reviewedAt: Date,
        durationMs: Int?,
        ratingMode: ReviewRatingMode,
        requestRetention: Double = ReviewScheduler.requestRetention,
        weights: [Double]? = nil
    ) throws -> ReviewScheduleResult {
        guard ratingMode.allowedRatings.contains(rating) else {
            throw ReviewSchedulerError.ratingNotAllowed
        }

        let w = (weights?.count == 19) ? weights! : fsrs56DefaultWeights
        let safeRetention = min(0.97, max(0.75, requestRetention))

        var next = card
        next.reps += 1
        if rating == .again {
            next.lapses += 1
        }

        let reviewedStamp = Timestamp.string(for: reviewedAt)
        next.lastReviewedAt = reviewedStamp
        next.updatedAt = reviewedStamp

        let elapsedDays = elapsedDays(since: card.lastReviewedAt, reviewedAt: reviewedAt)
        let previousState = card.fsrsState

        if previousState == .new || card.stability <= 0 {
            next.stability = initialStability(for: rating, weights: w)
            next.difficulty = initialDifficulty(for: rating, weights: w)
        } else if elapsedDays < 1.0 {
            // FSRS-5/6 same-day short-term stability update using w[17], w[18].
            next.difficulty = nextDifficulty(card.difficulty, rating: rating, weights: w)
            next.stability = sameDayStability(stability: card.stability, rating: rating, weights: w)
        } else {
            let retrievability = retrievability(elapsedDays: elapsedDays, stability: card.stability)
            next.difficulty = nextDifficulty(card.difficulty, rating: rating, weights: w)
            if rating == .again {
                next.stability = nextForgetStability(
                    difficulty: next.difficulty,
                    stability: card.stability,
                    retrievability: retrievability,
                    weights: w
                )
            } else {
                next.stability = nextRecallStability(
                    difficulty: next.difficulty,
                    stability: card.stability,
                    retrievability: retrievability,
                    rating: rating,
                    weights: w
                )
            }
        }

        switch previousState {
        case .new, .learning:
            applyLearningOrGraduation(&next, rating: rating, reviewedAt: reviewedAt, relearning: false, requestRetention: safeRetention)
        case .relearning:
            applyLearningOrGraduation(&next, rating: rating, reviewedAt: reviewedAt, relearning: true, requestRetention: safeRetention)
        case .review:
            if rating == .again {
                next.fsrsState = .relearning
                next.dueAt = Timestamp.string(for: reviewedAt.addingTimeInterval(10 * 60))
            } else {
                next.fsrsState = .review
                next.dueAt = Timestamp.string(
                    for: reviewedAt.addingTimeInterval(
                        reviewIntervalSeconds(stability: next.stability, requestRetention: safeRetention)
                    )
                )
            }
        }

        let log = ReviewLog(
            cardID: card.id,
            rating: rating,
            durationMs: durationMs,
            reviewedAt: reviewedStamp,
            createdAt: reviewedStamp,
            updatedAt: reviewedStamp
        )
        return ReviewScheduleResult(card: next, log: log)
    }

    public static func retrievability(elapsedDays: Double, stability: Double) -> Double {
        let safeStability = max(0.1, stability)
        return pow(1 + factor * max(0, elapsedDays) / safeStability, decay)
    }

    public static func reviewIntervalDays(stability: Double, requestRetention: Double) -> Double {
        let safeRetention = min(0.97, max(0.75, requestRetention))
        return max(1, stability / factor * (pow(safeRetention, 1 / decay) - 1))
    }

    private static func applyLearningOrGraduation(
        _ card: inout ReviewCard,
        rating: ReviewRating,
        reviewedAt: Date,
        relearning: Bool,
        requestRetention: Double
    ) {
        switch rating {
        case .again:
            card.fsrsState = relearning ? .relearning : .learning
            let minutes = relearning ? 10.0 : 1.0
            card.dueAt = Timestamp.string(for: reviewedAt.addingTimeInterval(minutes * 60))
        case .hard:
            card.fsrsState = relearning ? .relearning : .learning
            let minutes = relearning ? 15.0 : 6.0
            card.dueAt = Timestamp.string(for: reviewedAt.addingTimeInterval(minutes * 60))
        case .good, .easy:
            card.fsrsState = .review
            card.dueAt = Timestamp.string(
                for: reviewedAt.addingTimeInterval(
                    reviewIntervalSeconds(stability: card.stability, requestRetention: requestRetention)
                )
            )
        }
    }

    private static func initialStability(for rating: ReviewRating, weights: [Double]) -> Double {
        max(0.1, weights[rating.fsrsGrade - 1])
    }

    private static func initialDifficulty(for rating: ReviewRating, weights: [Double]) -> Double {
        clampDifficulty(weights[4] - exp(weights[5] * Double(rating.fsrsGrade - 1)) + 1)
    }

    private static func nextDifficulty(_ difficulty: Double, rating: ReviewRating, weights: [Double]) -> Double {
        let delta = -weights[6] * Double(rating.fsrsGrade - 3)
        let damped = difficulty + delta * (10 - difficulty) / 9.0
        let meanReverted = weights[7] * initialDifficulty(for: .easy, weights: weights) + (1 - weights[7]) * damped
        return clampDifficulty(meanReverted)
    }

    private static func sameDayStability(stability: Double, rating: ReviewRating, weights: [Double]) -> Double {
        let exponent = weights[17] * (Double(rating.fsrsGrade - 3) + weights[18])
        return max(0.1, stability * exp(exponent))
    }

    private static func nextRecallStability(
        difficulty: Double,
        stability: Double,
        retrievability: Double,
        rating: ReviewRating,
        weights: [Double]
    ) -> Double {
        let hardPenalty = rating == .hard ? weights[15] : 1
        let easyBonus = rating == .easy ? weights[16] : 1
        let growth = 1 + exp(weights[8])
            * (11 - difficulty)
            * pow(stability, -weights[9])
            * (exp(weights[10] * (1 - retrievability)) - 1)
            * hardPenalty
            * easyBonus
        return max(0.1, stability * growth)
    }

    private static func nextForgetStability(
        difficulty: Double,
        stability: Double,
        retrievability: Double,
        weights: [Double]
    ) -> Double {
        let value = weights[11]
            * pow(difficulty, -weights[12])
            * (pow(stability + 1, weights[13]) - 1)
            * exp(weights[14] * (1 - retrievability))
        return max(0.1, min(value, stability))
    }

    private static func reviewIntervalSeconds(stability: Double, requestRetention: Double) -> TimeInterval {
        reviewIntervalDays(stability: stability, requestRetention: requestRetention) * 86_400
    }

    private static func elapsedDays(since lastReviewedAt: String?, reviewedAt: Date) -> Double {
        guard let lastReviewedAt, let last = Timestamp.date(from: lastReviewedAt) else { return 0 }
        return max(0, reviewedAt.timeIntervalSince(last) / 86_400)
    }

    private static func clampDifficulty(_ value: Double) -> Double {
        min(10, max(1, value))
    }
}
