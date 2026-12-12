import Foundation

public enum TranslationInputKind: String, Sendable, Equatable, Codable {
    case wordOrPhrase = "word_or_phrase"
    case sentenceOrParagraph = "sentence_or_paragraph"
}

public enum TranslationDirection: String, Sendable, Equatable, Codable {
    case toChinese = "to_chinese"
    case toEnglish = "to_english"
}

public struct TranslationExpressionItem: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var expression: String
    public var explanation: String
    public var example: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        expression: String,
        explanation: String,
        example: String? = nil
    ) {
        self.id = id
        self.expression = expression
        self.explanation = explanation
        self.example = example
    }
}

public struct TranslationResult: Sendable, Equatable {
    public var sourceText: String
    public var inputKind: TranslationInputKind
    public var direction: TranslationDirection
    public var meaningText: String
    public var items: [TranslationExpressionItem]
    public var usedUnstructuredFallback: Bool
    public var isComplete: Bool

    public init(
        sourceText: String,
        inputKind: TranslationInputKind,
        direction: TranslationDirection,
        meaningText: String = "",
        items: [TranslationExpressionItem] = [],
        usedUnstructuredFallback: Bool = false,
        isComplete: Bool = false
    ) {
        self.sourceText = sourceText
        self.inputKind = inputKind
        self.direction = direction
        self.meaningText = meaningText
        self.items = items
        self.usedUnstructuredFallback = usedUnstructuredFallback
        self.isComplete = isComplete
    }
}
