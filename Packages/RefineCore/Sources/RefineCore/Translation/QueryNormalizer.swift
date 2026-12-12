import Foundation

public enum QueryNormalizer {
    public static let blindSpotMaxCharacterLength = 60
    public static let blindSpotThreshold = 2

    private static let outerTrimSet: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        set.formUnion(.punctuationCharacters)
        set.formUnion(.symbols)
        return set
    }()

    public static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: outerTrimSet)
        guard !trimmed.isEmpty else { return "" }
        let collapsed = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.lowercased()
    }

    public static func isEligibleForBlindSpot(text: String, inputKind: TranslationInputKind) -> Bool {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return false }
        return inputKind == .wordOrPhrase || normalized.count <= blindSpotMaxCharacterLength
    }
}
