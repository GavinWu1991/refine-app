import Foundation

public enum LeechDetector {
    public static let lapseThreshold = 4
    public static let consecutiveAgainThreshold = 2

    public static func evaluate(card: ReviewCard, recentLogs: [ReviewLog]) -> LeechStatus {
        guard card.deletedAt == nil, card.promptPayload.isPaused != true else {
            return LeechStatus(
                isLeech: false,
                cumulativeLapses: card.lapses,
                consecutiveAgainCount: 0
            )
        }

        let sortedLogs = recentLogs
            .filter { $0.cardID == card.id && $0.deletedAt == nil }
            .sorted { $0.reviewedAt > $1.reviewedAt }

        var consecutiveAgain = 0
        for log in sortedLogs {
            if log.rating == .again {
                consecutiveAgain += 1
            } else {
                break
            }
        }

        let isLeech = card.lapses >= lapseThreshold || consecutiveAgain >= consecutiveAgainThreshold
        return LeechStatus(
            isLeech: isLeech,
            cumulativeLapses: card.lapses,
            consecutiveAgainCount: consecutiveAgain
        )
    }
}
