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
    public static func compose(
        style: PolishStyle,
        source: String,
        targetLocaleOverride: String? = nil
    ) -> ComposedPolishPrompt {
        let trimmedDirective = style.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let styleLabel = style.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? style.id
            : style.name.trimmingCharacters(in: .whitespacesAndNewlines)

        let systemPrompt = """
        \(FastLoopPrompts.coreGuardrails)

        Active style directive (\(styleLabel)):
        \(trimmedDirective)
        """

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

    private static func normalizedLocale(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
