import Foundation

public enum SpoilerProtectionScheduler {
    /// Staggers sibling cards sharing `sourceSentenceKey` or `wordFamilyKey` so they do not
    /// spoil each other in the same review session. Guarantees at least 1 card if input is non-empty.
    public static func staggerDueCards(_ cards: [ReviewCard]) -> (today: [ReviewCard], deferred: [ReviewCard]) {
        let unpaused = cards.filter { $0.deletedAt == nil && $0.promptPayload.isPaused != true }
        guard !unpaused.isEmpty else { return ([], []) }

        var seenSentenceKeys = Set<String>()
        var seenFamilyKeys = Set<String>()
        var today: [ReviewCard] = []
        var deferred: [ReviewCard] = []

        for card in unpaused {
            let sentenceKey = normalizedKey(card.promptPayload.sourceSentenceKey)
            let familyKey = normalizedKey(card.promptPayload.wordFamilyKey) ?? derivedFamilyKey(from: card)

            let sentenceCollision = sentenceKey.map { seenSentenceKeys.contains($0) } ?? false
            let familyCollision = familyKey.map { seenFamilyKeys.contains($0) } ?? false

            if (sentenceCollision || familyCollision) && !today.isEmpty {
                deferred.append(card)
            } else {
                today.append(card)
                if let sentenceKey { seenSentenceKeys.insert(sentenceKey) }
                if let familyKey { seenFamilyKeys.insert(familyKey) }
            }
        }
        return (today, deferred)
    }

    private static func normalizedKey(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    private static func derivedFamilyKey(from card: ReviewCard) -> String? {
        let answer = card.promptPayload.answerText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !answer.isEmpty else { return nil }
        let words = answer.split { !$0.isLetter }.map(String.init)
        guard let first = words.first, first.count >= 4 else { return nil }
        return String(first.prefix(5))
    }
}
