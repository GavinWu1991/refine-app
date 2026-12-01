import Foundation
import RefineCore

/// Persists `RedactionPreferences` (non-secret toggles & modes only) under a single `UserDefaults` key.
@MainActor
@Observable
final class PrivacyPreferenceStore {
    static let storageKey = "com.refine.mac.redactionPreferences"

    private let defaults: UserDefaults
    private(set) var preferences: RedactionPreferences

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferences = Self.load(from: defaults)
    }

    func update(_ mutate: (inout RedactionPreferences) -> Void) {
        var next = preferences
        mutate(&next)
        guard next != preferences else { return }
        preferences = next
        save(next)
    }

    private func save(_ value: RedactionPreferences) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func load(from defaults: UserDefaults) -> RedactionPreferences {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(RedactionPreferences.self, from: data)
        else {
            return .default
        }
        return decoded
    }
}
