import Foundation

public enum ReviewLoadForecaster {
    public static func forecastNext7Days(
        cards: [ReviewCard],
        from date: Date,
        vacationUntil: Date? = nil,
        calendar: Calendar = .current
    ) -> [DailyReviewForecast] {
        let activeCards = cards.filter { $0.deletedAt == nil && $0.promptPayload.isPaused != true }
        let startOfToday = calendar.startOfDay(for: date)
        let vacationEndDay = vacationUntil.map { calendar.startOfDay(for: $0) }

        var countsByDayOffset: [Int: Int] = [:]
        for card in activeCards {
            guard let dueDate = Timestamp.date(from: card.dueAt) else { continue }
            let dueDay = calendar.startOfDay(for: dueDate)
            let rawOffset = calendar.dateComponents([.day], from: startOfToday, to: dueDay).day ?? 0
            let clampedOffset = max(0, rawOffset)
            if clampedOffset < 7 {
                countsByDayOffset[clampedOffset, default: 0] += 1
            }
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        var result: [DailyReviewForecast] = []
        var carriedVacationCount = 0
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            let dayString = formatter.string(from: day)
            let rawDue = countsByDayOffset[offset, default: 0]
            if let vacationEndDay, day <= vacationEndDay {
                carriedVacationCount += rawDue
                result.append(DailyReviewForecast(dayString: dayString, dueCount: 0, isDeferredByVacation: true))
            } else {
                let effective = rawDue + carriedVacationCount
                carriedVacationCount = 0
                result.append(DailyReviewForecast(dayString: dayString, dueCount: effective, isDeferredByVacation: false))
            }
        }
        return result
    }

    public static func effectiveDailyCap(
        baseCap: Int,
        halvedOnDay: String?,
        now: Date,
        calendar: Calendar = .current
    ) -> Int {
        let clamped = CandidatePreferences.clampedReviewDailyCap(baseCap)
        guard let halvedOnDay, halvedOnDay == dayKey(for: now, calendar: calendar) else {
            return clamped
        }
        return max(1, clamped / 2)
    }

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
