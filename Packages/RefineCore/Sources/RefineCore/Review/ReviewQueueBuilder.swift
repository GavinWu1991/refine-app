import Foundation

public enum ReviewQueueBuilder {
    public static func snapshot(
        dueCards: [ReviewCard],
        dueCount: Int,
        dailyCap: Int,
        halvedOnDay: String? = nil,
        now: Date = Date()
    ) -> ReviewQueueSnapshot {
        let cap = ReviewLoadForecaster.effectiveDailyCap(baseCap: dailyCap, halvedOnDay: halvedOnDay, now: now)
        let staggered = SpoilerProtectionScheduler.staggerDueCards(dueCards)
        let recommended = Array(staggered.today.prefix(cap))
        return ReviewQueueSnapshot(
            recommended: recommended,
            dueCount: max(0, dueCount),
            dailyCap: cap,
            overflowCount: max(0, dueCount - recommended.count)
        )
    }
}
