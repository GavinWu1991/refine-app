import SwiftUI
import RefineCore

struct HistoryTextLens {
    var mode: RedactionDisplayMode
    var preferences: RedactionPreferences
    var rules: CompiledCustomRules

    func show(_ stored: String) -> String {
        guard mode == .masked, !stored.isEmpty else { return stored }
        return RedactionEngine().readingMaskedText(stored, preferences: preferences, customRules: rules)
    }
}

private struct HistoryTextLensKey: EnvironmentKey {
    static let defaultValue = HistoryTextLens(
        mode: .masked,
        preferences: .default,
        rules: .empty
    )
}

extension EnvironmentValues {
    var historyTextLens: HistoryTextLens {
        get { self[HistoryTextLensKey.self] }
        set { self[HistoryTextLensKey.self] = newValue }
    }
}
