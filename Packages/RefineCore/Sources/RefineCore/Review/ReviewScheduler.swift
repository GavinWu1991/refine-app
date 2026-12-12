import Foundation

public enum ReviewScheduler {
    public static let defaultWeights: [Double] = [
        0.4872, 1.4003, 3.7145, 13.8206, 5.1618, 1.2298, 0.8975, 0.031,
        1.6474, 0.1367, 1.0461, 2.1072, 0.0793, 0.3246, 1.587, 0.2272, 2.8755,
    ]
    public static let requestRetention = 0.9
    private static let decay = -0.5
    private static let factor = 19.0 / 81.0

    public static func apply(
        card: ReviewCard,
        rating: ReviewRating,
        reviewedAt: Date,
        durationMs: Int?,
        ratingMode: ReviewRatingMode
    ) throws -> ReviewScheduleResult {
        guard ratingMode.allowedRatings.contains(rating) else {
            throw ReviewSchedulerError.ratingNotAllowed
        }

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
            next.stability = initialStability(for: rating)
            next.difficulty = initialDifficulty(for: rating)
        } else {
            let retrievability = retrievability(elapsedDays: elapsedDays, stability: card.stability)
            next.difficulty = nextDifficulty(card.difficulty, rating: rating)
            if rating == .again {
                next.stability = nextForgetStability(
                    difficulty: next.difficulty,
                    stability: card.stability,
                    retrievability: retrievability
                )
            } else {
                next.stability = nextRecallStability(
                    difficulty: next.difficulty,
                    stability: card.stability,
                    retrievability: retrievability,
                    rating: rating
                )
            }
        }

        switch previousState {
        case .new, .learning:
            applyLearningOrGraduation(&next, rating: rating, reviewedAt: reviewedAt, relearning: false)
        case .relearning:
            applyLearningOrGraduation(&next, rating: rating, reviewedAt: reviewedAt, relearning: true)
        case .review:
            if rating == .again {
                next.fsrsState = .relearning
                next.dueAt = Timestamp.string(for: reviewedAt.addingTimeInterval(10 * 60))
            } else {
                next.fsrsState = .review
                next.dueAt = Timestamp.string(for: reviewedAt.addingTimeInterval(reviewIntervalSeconds(stability: next.stability)))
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

    private static func applyLearningOrGraduation(
        _ card: inout ReviewCard,
        rating: ReviewRating,
        reviewedAt: Date,
        relearning: Bool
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
            card.dueAt = Timestamp.string(for: reviewedAt.addingTimeInterval(reviewIntervalSeconds(stability: card.stability)))
        }
    }

    private static func initialStability(for rating: ReviewRating) -> Double {
        max(0.1, defaultWeights[rating.fsrsGrade - 1])
    }

    private static func initialDifficulty(for rating: ReviewRating) -> Double {
        clampDifficulty(defaultWeights[4] - Double(rating.fsrsGrade - 3) * defaultWeights[5])
    }

    private static func nextDifficulty(_ difficulty: Double, rating: ReviewRating) -> Double {
        let delta = difficulty - defaultWeights[6] * Double(rating.fsrsGrade - 3)
        let meanReverted = defaultWeights[7] * initialDifficulty(for: .good) + (1 - defaultWeights[7]) * delta
        return clampDifficulty(meanReverted)
    }

    private static func nextRecallStability(
        difficulty: Double,
        stability: Double,
        retrievability: Double,
        rating: ReviewRating
    ) -> Double {
        let hardPenalty = rating == .hard ? defaultWeights[15] : 1
        let easyBonus = rating == .easy ? defaultWeights[16] : 1
        let growth = 1 + exp(defaultWeights[8])
            * (11 - difficulty)
            * pow(stability, -defaultWeights[9])
            * (exp(defaultWeights[10] * (1 - retrievability)) - 1)
            * hardPenalty
            * easyBonus
        return max(0.1, stability * growth)
    }

    private static func nextForgetStability(
        difficulty: Double,
        stability: Double,
        retrievability: Double
    ) -> Double {
        let value = defaultWeights[11]
            * pow(difficulty, -defaultWeights[12])
            * (pow(stability + 1, defaultWeights[13]) - 1)
            * exp(defaultWeights[14] * (1 - retrievability))
        return max(0.1, min(value, stability))
    }

    private static func retrievability(elapsedDays: Double, stability: Double) -> Double {
        let safeStability = max(0.1, stability)
        return pow(1 + factor * elapsedDays / safeStability, decay)
    }

    private static func reviewIntervalSeconds(stability: Double) -> TimeInterval {
        let intervalDays = max(1, stability / factor * (pow(requestRetention, 1 / decay) - 1))
        return intervalDays * 86_400
    }

    private static func elapsedDays(since lastReviewedAt: String?, reviewedAt: Date) -> Double {
        guard let lastReviewedAt, let last = Timestamp.date(from: lastReviewedAt) else { return 0 }
        return max(0, reviewedAt.timeIntervalSince(last) / 86_400)
    }

    private static func clampDifficulty(_ value: Double) -> Double {
        min(10, max(1, value))
    }
}
