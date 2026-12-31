import Foundation

public enum FamiliarityMapper {
    public static func resolveLevel(card: ReviewCard?, override: FamiliarityLevel?) -> FamiliarityLevel {
        if let override {
            return override
        }
        guard let card, card.deletedAt == nil, card.fsrsState != .new else {
            return .new
        }
        if card.stability < 1.0 {
            return .new
        }
        if card.stability < 7.0 {
            return .fuzzy
        }
        if card.stability < 30.0 {
            return .familiar
        }
        return .mastered
    }
}
