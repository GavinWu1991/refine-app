import Foundation

/// Controls the progressive 5-invocation keyboard shortcut hint strip in the compact candidate panel.
public enum OnboardingKeycapHintPolicy {
    public static let maxShownCount = 5

    public static func shouldShow(preferences: CandidatePreferences) -> Bool {
        !preferences.compactKeycapHintDismissed && preferences.compactKeycapHintShownCount < maxShownCount
    }

    public static func recordingShown(preferences: CandidatePreferences) -> CandidatePreferences {
        guard shouldShow(preferences: preferences) else { return preferences }
        var copy = preferences
        copy.compactKeycapHintShownCount = CandidatePreferences.clampedKeycapHintShownCount(
            preferences.compactKeycapHintShownCount + 1
        )
        return copy
    }

    public static func dismissing(preferences: CandidatePreferences) -> CandidatePreferences {
        guard !preferences.compactKeycapHintDismissed else { return preferences }
        var copy = preferences
        copy.compactKeycapHintDismissed = true
        return copy
    }
}
