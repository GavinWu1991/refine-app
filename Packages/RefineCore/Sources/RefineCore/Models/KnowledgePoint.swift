import Foundation

public struct KnowledgePoint: Sendable, Equatable, Identifiable {
    public var id: String
    public var polishRecordID: String?
    public var kind: String
    public var title: String
    public var titleZh: String?
    public var sourceSpan: String?
    public var preferredText: String
    public var preferredZh: String?
    public var rationale: String?
    public var rationaleZh: String?
    public var confidence: Double?
    public var schemaVersion: String
    public var extractorProvider: String?
    public var extractorModel: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var deletionCause: String?
    public var conceptID: String?
    public var canonicalKey: String?
    public var assignmentSource: String?

    public var hasBilingualDetails: Bool {
        let fields = [titleZh, preferredZh, rationaleZh]
        return fields.contains { value in
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return !trimmed.isEmpty
        }
    }

    public init(
        id: String,
        polishRecordID: String?,
        kind: String,
        title: String,
        titleZh: String? = nil,
        sourceSpan: String?,
        preferredText: String,
        preferredZh: String? = nil,
        rationale: String?,
        rationaleZh: String? = nil,
        confidence: Double?,
        schemaVersion: String,
        extractorProvider: String?,
        extractorModel: String?,
        createdAt: String,
        updatedAt: String,
        deletedAt: String?,
        deletionCause: String? = nil,
        conceptID: String? = nil,
        canonicalKey: String? = nil,
        assignmentSource: String? = nil
    ) {
        self.id = id
        self.polishRecordID = polishRecordID
        self.kind = kind
        self.title = title
        self.titleZh = titleZh
        self.sourceSpan = sourceSpan
        self.preferredText = preferredText
        self.preferredZh = preferredZh
        self.rationale = rationale
        self.rationaleZh = rationaleZh
        self.confidence = confidence
        self.schemaVersion = schemaVersion
        self.extractorProvider = extractorProvider
        self.extractorModel = extractorModel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.deletionCause = deletionCause
        self.conceptID = conceptID
        self.canonicalKey = canonicalKey
        self.assignmentSource = assignmentSource
    }
}
