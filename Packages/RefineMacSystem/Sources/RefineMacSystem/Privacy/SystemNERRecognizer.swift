import Foundation
import NaturalLanguage
import RefineCore

/// Mechanism 2: 100% offline system named-entity recognition via macOS `NaturalLanguage.NLTagger`.
/// Zero bundle size overhead, zero resident model memory, fresh tagger instance per call.
public struct SystemNERRecognizer: Sendable {
    public init() {}

    public func detect(in text: String) -> [ExternalRedactionSpan] {
        guard !text.isEmpty else { return [] }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        let options: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .joinNames]
        var spans: [ExternalRedactionSpan] = []

        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: options
        ) { tag, tokenRange in
            guard let tag else { return true }
            let category: RedactionCategory?
            switch tag {
            case .personalName:
                category = .personName
            case .organizationName:
                category = .organizationName
            case .placeName:
                category = .placeName
            default:
                category = nil
            }
            if let category {
                spans.append(ExternalRedactionSpan(
                    range: tokenRange,
                    category: category,
                    source: .systemNER
                ))
            }
            return true
        }
        return spans
    }
}
