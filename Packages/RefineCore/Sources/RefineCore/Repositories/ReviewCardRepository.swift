import Foundation

public protocol ReviewCardRepository: Sendable {
    func enqueue(
        sourceKind: ReviewSourceKind,
        sourceID: String,
        cardType: ReviewCardType,
        payload: ReviewPromptPayload,
        at timestamp: String
    ) async throws -> ReviewEnqueueResult

    func removeFromPlan(cardID: String, at timestamp: String) async throws -> Bool
    func card(id: String) async throws -> ReviewCard?
    func activeCard(sourceKind: ReviewSourceKind, sourceID: String) async throws -> ReviewCard?
    func dueCards(now: String, limit: Int) async throws -> [ReviewCard]
    func dueCount(now: String) async throws -> Int
    func logs(cardID: String) async throws -> [ReviewLog]
    func commitReview(_ result: ReviewScheduleResult) async throws
    func allActiveCards() async throws -> [ReviewCard]
    func recentLogs(since timestamp: String) async throws -> [ReviewLog]
    func updatePayload(cardID: String, payload: ReviewPromptPayload, at timestamp: String) async throws
}

public enum ReviewCardRepositoryError: Error, Sendable, Equatable {
    case sourceUnavailable
    case invalidPayload
    case cardNotFound
}
