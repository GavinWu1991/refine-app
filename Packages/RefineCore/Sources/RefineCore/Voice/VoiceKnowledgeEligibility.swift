import Foundation

public enum VoiceKnowledgeEligibility {
    public static func isEligiblePositiveSample(_ point: KnowledgePoint) -> Bool {
        let kind = point.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["term", "tone", "glossary"].contains(kind) else { return false }
        let category = point.errorCategory?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return category.isEmpty
    }
}
