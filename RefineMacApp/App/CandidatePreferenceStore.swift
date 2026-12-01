import Foundation
import RefineCore

/// Persists `CandidatePreferences` under a single `UserDefaults` key.
/// Corrupt or missing data falls back silently to `CandidatePreferences.default`.
@MainActor
@Observable
final class CandidatePreferenceStore {
    static let storageKey = "com.refine.mac.candidatePreferences"

    private let defaults: UserDefaults
    private(set) var preferences: CandidatePreferences

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferences = Self.load(from: defaults)
    }

    func update(_ mutate: (inout CandidatePreferences) -> Void) {
        var next = preferences
        mutate(&next)
        guard next != preferences else { return }
        preferences = next
        save(next)
    }

    func remember(_ tone: TonePreset, in bundleID: String?) {
        let updated = preferences.remembering(tone, in: bundleID)
        guard updated != preferences else { return }
        preferences = updated
        save(updated)
    }

    func remember(styleID: String, in bundleID: String?) {
        let updated = preferences.rememberingStyle(styleID, in: bundleID)
        guard updated != preferences else { return }
        preferences = updated
        save(updated)
    }

    private func save(_ value: CandidatePreferences) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func load(from defaults: UserDefaults) -> CandidatePreferences {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(CandidatePreferences.self, from: data)
        else {
            return .default
        }
        return decoded
    }
}
