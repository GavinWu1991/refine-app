import Foundation

/// Pure policy for temporary Do Not Disturb pausing of the menu bar review-due badge.
public enum ReviewBadgePausePolicy {
    public static func pausedUntilDate(
        from preferences: CandidatePreferences,
        now: Date = Date()
    ) -> Date? {
        guard let raw = preferences.reviewBadgePausedUntilISO?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let date = parseISO8601(raw),
              date > now
        else {
            return nil
        }
        return date
    }

    public static func isPaused(
        preferences: CandidatePreferences,
        now: Date = Date()
    ) -> Bool {
        pausedUntilDate(from: preferences, now: now) != nil
    }

    public static func pauseOneHour(
        preferences: CandidatePreferences,
        now: Date = Date()
    ) -> CandidatePreferences {
        var copy = preferences
        copy.reviewBadgePausedUntilISO = formatISO8601(now.addingTimeInterval(3600))
        return copy
    }

    public static func pauseUntilTomorrow(
        preferences: CandidatePreferences,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> CandidatePreferences {
        let startOfToday = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(86400)
        var copy = preferences
        copy.reviewBadgePausedUntilISO = formatISO8601(tomorrow)
        return copy
    }

    public static func resumed(preferences: CandidatePreferences) -> CandidatePreferences {
        guard preferences.reviewBadgePausedUntilISO != nil else { return preferences }
        var copy = preferences
        copy.reviewBadgePausedUntilISO = nil
        return copy
    }

    public static func clearIfExpired(
        preferences: CandidatePreferences,
        now: Date = Date()
    ) -> CandidatePreferences {
        guard preferences.reviewBadgePausedUntilISO != nil,
              pausedUntilDate(from: preferences, now: now) == nil
        else {
            return preferences
        }
        var copy = preferences
        copy.reviewBadgePausedUntilISO = nil
        return copy
    }

    private static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}
