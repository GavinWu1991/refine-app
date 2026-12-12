import Foundation

public enum ReviewQueueBuilder {
    public static func snapshot(
        dueCards: [ReviewCard],
        dueCount: Int,
        dailyCap: Int
    ) -> ReviewQueueSnapshot {
        let cap = CandidatePreferences.clampedReviewDailyCap(dailyCap)
        let recommended = Array(dueCards.prefix(cap))
        return ReviewQueueSnapshot(
            recommended: recommended,
            dueCount: max(0, dueCount),
            dailyCap: cap,
            overflowCount: max(0, dueCount - recommended.count)
        )
    }
}
