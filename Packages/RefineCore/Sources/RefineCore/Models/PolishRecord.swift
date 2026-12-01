import Foundation

public enum AdoptionState {
    public static let pending = "pending"
    public static let adopted = "adopted"
    public static let discarded = "discarded"
    public static let cancelled = "cancelled"
}

public enum ExtractionState {
    public static let notStarted = "not_started"
    public static let running = "running"
    public static let succeeded = "succeeded"
    public static let failed = "failed"
}

public enum DeletionCause {
    public static let user = "user"
    public static let replaced = "replaced"
}

public struct PolishRecord: Sendable, Equatable, Identifiable {
    public var id: String
    public var sourceText: String
    public var polishedText: String?
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var tone: String?
    public var styleID: String?
    public var styleNameSnapshot: String?
    public var targetLocale: String?
    public var provider: String?
    public var model: String?
    public var promptVersion: String?
    public var adoptionState: String
    public var adoptedAt: String?
    public var extractionState: String
    public var extractionError: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var deletionCause: String?

    public init(
        id: String,
        sourceText: String,
        polishedText: String?,
        sourceAppBundleID: String?,
        sourceAppName: String?,
        tone: String?,
        styleID: String? = nil,
        styleNameSnapshot: String? = nil,
        targetLocale: String?,
        provider: String?,
        model: String?,
        promptVersion: String?,
        adoptionState: String,
        adoptedAt: String?,
        extractionState: String,
        extractionError: String? = nil,
        createdAt: String,
        updatedAt: String,
        deletedAt: String?,
        deletionCause: String? = nil
    ) {
        self.id = id
        self.sourceText = sourceText
        self.polishedText = polishedText
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.tone = tone
        self.styleID = styleID
        self.styleNameSnapshot = styleNameSnapshot
        self.targetLocale = targetLocale
        self.provider = provider
        self.model = model
        self.promptVersion = promptVersion
        self.adoptionState = adoptionState
        self.adoptedAt = adoptedAt
        self.extractionState = extractionState
        self.extractionError = extractionError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.deletionCause = deletionCause
    }

    public static func pendingDraft(
        sourceText: String,
        polishedText: String?,
        tone: TonePreset,
        targetLocale: String?,
        provider: ProviderPresetID,
        model: String,
        sourceAppBundleID: String?,
        sourceAppName: String?,
        now: String = Timestamp.string()
    ) -> PolishRecord {
        pendingDraft(
            sourceText: sourceText,
            polishedText: polishedText,
            style: PolishStyle.builtIn(for: tone),
            targetLocale: targetLocale,
            provider: provider,
            model: model,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            now: now
        )
    }

    public static func pendingDraft(
        sourceText: String,
        polishedText: String?,
        style: PolishStyle,
        targetLocale: String?,
        provider: ProviderPresetID,
        model: String,
        sourceAppBundleID: String?,
        sourceAppName: String?,
        now: String = Timestamp.string()
    ) -> PolishRecord {
        PolishRecord(
            id: UUID().uuidString.lowercased(),
            sourceText: sourceText,
            polishedText: polishedText,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            tone: PolishStyleID.builtinTone(for: style.id)?.rawValue,
            styleID: style.id,
            styleNameSnapshot: style.name,
            targetLocale: targetLocale ?? style.targetLocale,
            provider: provider.rawValue,
            model: model,
            promptVersion: FastLoopPrompts.version,
            adoptionState: AdoptionState.pending,
            adoptedAt: nil,
            extractionState: ExtractionState.notStarted,
            createdAt: now,
            updatedAt: now,
            deletedAt: nil
        )
    }
}
