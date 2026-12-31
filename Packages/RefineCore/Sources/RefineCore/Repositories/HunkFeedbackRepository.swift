import Foundation

public protocol HunkFeedbackRepository: Sendable {
    func record(_ events: [HunkFeedbackEvent]) async throws
    func recentRejections(limit: Int) async throws -> [HunkFeedbackEvent]
}
