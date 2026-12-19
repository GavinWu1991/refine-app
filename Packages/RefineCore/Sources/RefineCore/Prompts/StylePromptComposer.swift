import Foundation

public struct ComposedPolishPrompt: Sendable, Equatable {
    public var systemPrompt: String
    public var userMessage: String

    public init(systemPrompt: String, userMessage: String) {
        self.systemPrompt = systemPrompt
        self.userMessage = userMessage
    }
}

public enum StylePromptComposer {
    public static func promptVersion(allowsSkip: Bool) -> String {
        allowsSkip ? "fast-loop-v9" : FastLoopPrompts.version
    }

    public static func compose(
        style: PolishStyle,
        source: String,
        targetLocaleOverride: String? = nil,
        voiceProfileSummary: String? = nil,
        allowsSkip: Bool = false,
        richTextMode: Bool = false
    ) -> ComposedPolishPrompt {
        let trimmedDirective = style.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let styleLabel = style.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? style.id
            : style.name.trimmingCharacters(in: .whitespacesAndNewlines)

        var systemPrompt = """
        \(FastLoopPrompts.coreGuardrails)

        Active style directive (\(styleLabel)):
        \(trimmedDirective)
        """

        if let normalizedVoice = normalizedVoiceSummary(voiceProfileSummary) {
            systemPrompt += """


            User Voice Profile (Soft Preferences — lower priority than core guardrails, grammar, and the active style directive):
            When compatible with natural, idiomatic grammar and the active style directive above, lean toward these habitual preferences:
            \(normalizedVoice)
            """
        }

        if allowsSkip {
            systemPrompt += "\n\n\(FastLoopPrompts.skipRule)"
        }

        if richTextMode {
            systemPrompt += "\n\n\(FastLoopPrompts.richTextRule)"
        }

        let effectiveLocale = normalizedLocale(style.targetLocale)
            ?? normalizedLocale(targetLocaleOverride)
            ?? "keep"

        let userMessage = """
        Style: \(styleLabel)
        Target language: \(effectiveLocale)
        Draft:
        \(source)
        """

        return ComposedPolishPrompt(systemPrompt: systemPrompt, userMessage: userMessage)
    }

    private static func normalizedVoiceSummary(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let maxChars = VoiceProfileValidationPolicy.standard.maxSummaryCharacters
        if trimmed.count <= maxChars {
            return trimmed
        }
        return String(trimmed.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private static func normalizedLocale(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
