import Foundation

public struct KnowledgePoint: Sendable, Equatable, Identifiable {
    public var id: String
    public var polishRecordID: String?
    public var kind: String
    public var title: String
    public var sourceSpan: String?
    public var preferredText: String
    public var rationale: String?
    public var confidence: Double?
    public var schemaVersion: String
    public var extractorProvider: String?
    public var extractorModel: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var deletionCause: String?

    public init(
        id: String,
        polishRecordID: String?,
        kind: String,
        title: String,
        sourceSpan: String?,
        preferredText: String,
        rationale: String?,
        confidence: Double?,
        schemaVersion: String,
        extractorProvider: String?,
        extractorModel: String?,
        createdAt: String,
        updatedAt: String,
        deletedAt: String?,
        deletionCause: String? = nil
    ) {
        self.id = id
        self.polishRecordID = polishRecordID
        self.kind = kind
        self.title = title
        self.sourceSpan = sourceSpan
        self.preferredText = preferredText
        self.rationale = rationale
        self.confidence = confidence
        self.schemaVersion = schemaVersion
        self.extractorProvider = extractorProvider
        self.extractorModel = extractorModel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.deletionCause = deletionCause
    }
}
