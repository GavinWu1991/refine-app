import Foundation

public enum DailyHabitTracker {
    public static func snapshot(
        logs: [ReviewLog],
        cards: [ReviewCard],
        floorTarget: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> DailyHabitSnapshot {
        let clampedFloor = CandidatePreferences.clampedDailyHabitFloorCards(floorTarget)
        let todayKey = ReviewLoadForecaster.dayKey(for: now, calendar: calendar)
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) ?? now
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now

        var todayCount = 0
        var activeDaySet = Set<String>()

        for log in logs where log.deletedAt == nil {
            guard let date = Timestamp.date(from: log.reviewedAt) else { continue }
            let key = ReviewLoadForecaster.dayKey(for: date, calendar: calendar)
            if key == todayKey {
                todayCount += 1
            }
            if date >= thirtyDaysAgo {
                activeDaySet.insert(key)
            }
        }

        let weeklyMasteredCount = cards.filter { card in
            guard card.deletedAt == nil, card.stability >= 30.0 else { return false }
            guard let updated = Timestamp.date(from: card.updatedAt) else { return false }
            return updated >= sevenDaysAgo
        }.count

        return DailyHabitSnapshot(
            dateKey: todayKey,
            completedUnits: todayCount,
            floorTarget: clampedFloor,
            isFloorMet: todayCount >= clampedFloor,
            activeDaysLast30: activeDaySet.sorted(),
            weeklyMasteredCount: weeklyMasteredCount
        )
    }
}
