import Foundation

public enum TranslationPrompts {
    public struct Composed: Sendable, Equatable {
        public var systemPrompt: String
        public var userMessage: String

        public init(systemPrompt: String, userMessage: String) {
            self.systemPrompt = systemPrompt
            self.userMessage = userMessage
        }
    }

    public static func compose(
        text: String,
        kind: TranslationInputKind,
        direction: TranslationDirection,
        sourceAppName: String? = nil
    ) -> Composed {
        let contextHint: String
        if let app = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            contextHint = "The user is currently reading in \(app). Prioritize workplace/technical domain meaning fitting that context when ambiguous."
        } else {
            contextHint = "Prioritize natural workplace and technical communication meaning when ambiguous."
        }

        let taskInstructions: String
        switch (kind, direction) {
        case (.wordOrPhrase, .toChinese):
            taskInstructions = """
            Explain this English/foreign word or short phrase in Simplified Chinese.
            In [SECTION:MEANING], give:
            - Part of speech (e.g., v. / n. / adj. / phr.) and optional IPA pronunciation if helpful.
            - Concise, accurate Simplified Chinese meaning (context-aware first, then common senses).
            In [SECTION:ITEMS], list 1 to 2 high-frequency idiomatic collocations using this exact line format:
            - <English collocation> :: <Concise Simplified Chinese meaning> :: <Short natural example sentence>
            """
        case (.sentenceOrParagraph, .toChinese):
            taskInstructions = """
            Translate this English/foreign sentence or paragraph into natural, fluent Simplified Chinese (avoid stiff word-for-word machine translation).
            In [SECTION:MEANING], output ONLY the natural Simplified Chinese translation.
            In [SECTION:ITEMS], extract 1 to 2 notable idiomatic expressions or sentence patterns from the source text using this exact line format:
            - <Source expression> :: <Concise Simplified Chinese usage note> :: <Optional short example>
            """
        case (.wordOrPhrase, .toEnglish):
            taskInstructions = """
            Translate this Chinese word or short phrase into natural, idiomatic English.
            In [SECTION:MEANING], give the best idiomatic English expression(s), part of speech, and brief register note.
            In [SECTION:ITEMS], list 1 to 2 natural English collocations using this exact line format:
            - <English collocation> :: <Concise Chinese explanation> :: <Short natural example sentence>
            """
        case (.sentenceOrParagraph, .toEnglish):
            taskInstructions = """
            Translate this Chinese sentence or paragraph into natural, idiomatic English.
            In [SECTION:MEANING], output ONLY the natural English translation.
            In [SECTION:ITEMS], highlight 1 to 2 idiomatic English phrases used in your translation using this exact line format:
            - <English phrase> :: <Concise Chinese usage note> :: <Optional short example>
            """
        }

        let systemPrompt = """
        You are Refine's instant reading translation assistant.
        \(contextHint)
        \(taskInstructions)
        Preserve any redaction placeholders like {{PII_EMAIL_1}} verbatim if present.
        Follow this exact lightweight section format with no markdown fences:
        [SECTION:MEANING]
        <main meaning or translation>

        [SECTION:ITEMS]
        - <expression> :: <explanation> :: <optional example>
        """

        return Composed(systemPrompt: systemPrompt, userMessage: text)
    }
}
