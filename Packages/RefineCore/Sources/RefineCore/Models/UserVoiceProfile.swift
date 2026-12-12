import Foundation

public enum VoiceTraitCategory: String, Codable, Sendable, Equatable, CaseIterable {
    case registerStance = "register_stance"
    case structureRhythm = "structure_rhythm"
    case domainGlossary = "domain_glossary"
    case stylisticPreference = "stylistic_preference"

    public var displayName: String {
        switch self {
        case .registerStance: "沟通分寸"
        case .structureRhythm: "结构节奏"
        case .domainGlossary: "高频领域词与缩写"
        case .stylisticPreference: "地道表达偏好"
        }
    }

    public var subtitle: String {
        switch self {
        case .registerStance: "说话分寸、礼貌克制与语气边界"
        case .structureRhythm: "信息组织顺序、段落拆分与句式节奏"
        case .domainGlossary: "团队常用缩写、技术名词与保留写法"
        case .stylisticPreference: "语态倾向、拼写习惯与常用问候收尾"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .registerStance: 0
        case .structureRhythm: 1
        case .domainGlossary: 2
        case .stylisticPreference: 3
        }
    }
}

public enum VoiceTraitSourceOrigin: String, Codable, Sendable, Equatable {
    case synthesized
    case userEdited = "user_edited"
}

public enum VoiceTraitState: String, Codable, Sendable, Equatable {
    case active
    case pinned
    case muted
}

public struct UserVoiceProfile: Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = "1"

    public var id: String
    public var summaryText: String
    public var isEnabled: Bool
    public var lastSynthesizedRecordCount: Int
    public var lastSynthesizedAt: String?
    public var synthesizerProvider: String?
    public var synthesizerModel: String?
    public var schemaVersion: String
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String,
        summaryText: String,
        isEnabled: Bool,
        lastSynthesizedRecordCount: Int,
        lastSynthesizedAt: String?,
        synthesizerProvider: String?,
        synthesizerModel: String?,
        schemaVersion: String = Self.currentSchemaVersion,
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.summaryText = summaryText
        self.isEnabled = isEnabled
        self.lastSynthesizedRecordCount = lastSynthesizedRecordCount
        self.lastSynthesizedAt = lastSynthesizedAt
        self.synthesizerProvider = synthesizerProvider
        self.synthesizerModel = synthesizerModel
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public static func makeDefault(
        isEnabled: Bool = true,
        baselineRecordCount: Int = 0,
        lastSynthesizedAt: String? = nil,
        now: String = Timestamp.string()
    ) -> UserVoiceProfile {
        UserVoiceProfile(
            id: UUID().uuidString.lowercased(),
            summaryText: "",
            isEnabled: isEnabled,
            lastSynthesizedRecordCount: max(0, baselineRecordCount),
            lastSynthesizedAt: lastSynthesizedAt,
            synthesizerProvider: nil,
            synthesizerModel: nil,
            schemaVersion: currentSchemaVersion,
            createdAt: now,
            updatedAt: now,
            deletedAt: nil
        )
    }

    public var effectiveSummaryForFastLoop: String? {
        guard isEnabled else { return nil }
        let trimmed = summaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct UserVoiceTrait: Sendable, Equatable, Identifiable {
    public var id: String
    public var profileID: String
    public var category: VoiceTraitCategory
    public var traitKey: String
    public var title: String
    public var guidance: String
    public var evidenceCount: Int
    public var confidence: Double?
    public var sourceOrigin: VoiceTraitSourceOrigin
    public var state: VoiceTraitState
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var canonicalTopic: String?
    public var mergedIntoTraitID: String?
    public var consolidationSource: String?

    public var isInjectable: Bool {
        deletedAt == nil && (state == .active || state == .pinned)
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        profileID: String,
        category: VoiceTraitCategory,
        traitKey: String,
        title: String,
        guidance: String,
        evidenceCount: Int,
        confidence: Double?,
        sourceOrigin: VoiceTraitSourceOrigin = .synthesized,
        state: VoiceTraitState = .active,
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil,
        canonicalTopic: String? = nil,
        mergedIntoTraitID: String? = nil,
        consolidationSource: String? = nil
    ) {
        self.id = id
        self.profileID = profileID
        self.category = category
        self.traitKey = traitKey
        self.title = title
        self.guidance = guidance
        self.evidenceCount = evidenceCount
        self.confidence = confidence
        self.sourceOrigin = sourceOrigin
        self.state = state
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.canonicalTopic = canonicalTopic
        self.mergedIntoTraitID = mergedIntoTraitID
        self.consolidationSource = consolidationSource
    }
}

public struct VoiceProfileSnapshot: Sendable, Equatable {
    public var profile: UserVoiceProfile
    public var traits: [UserVoiceTrait]
    public var suppressedTraitKeys: Set<String>
    public var totalAdoptedCount: Int

    public init(
        profile: UserVoiceProfile,
        traits: [UserVoiceTrait],
        suppressedTraitKeys: Set<String> = [],
        totalAdoptedCount: Int = 0
    ) {
        self.profile = profile
        self.traits = traits
        self.suppressedTraitKeys = suppressedTraitKeys
        self.totalAdoptedCount = max(0, totalAdoptedCount)
    }

    public var activeTraits: [UserVoiceTrait] {
        traits.filter(\.isInjectable)
    }

    public var mutedTraits: [UserVoiceTrait] {
        traits.filter { $0.deletedAt == nil && $0.state == .muted }
    }

    public var newAdoptedSinceLastSynthesis: Int {
        max(0, totalAdoptedCount - profile.lastSynthesizedRecordCount)
    }

    public var effectiveSummaryForFastLoop: String? {
        profile.effectiveSummaryForFastLoop
    }

    public func traits(in category: VoiceTraitCategory) -> [UserVoiceTrait] {
        traits
            .filter { $0.deletedAt == nil && $0.category == category }
            .sorted { lhs, rhs in
                if lhs.state == .muted, rhs.state != .muted { return false }
                if lhs.state != .muted, rhs.state == .muted { return true }
                if lhs.state == .pinned, rhs.state != .pinned { return true }
                if lhs.state != .pinned, rhs.state == .pinned { return false }
                if lhs.evidenceCount != rhs.evidenceCount { return lhs.evidenceCount > rhs.evidenceCount }
                return lhs.traitKey < rhs.traitKey
            }
    }
}

public struct VoiceProfileTriggerPolicy: Sendable, Equatable {
    public static let defaultPolicy = VoiceProfileTriggerPolicy()

    public var requiredNewAdoptedRecords: Int
    public var cooldownInterval: TimeInterval
    public var maxSampleRecords: Int
    public var minManualSampleRecords: Int

    public init(
        requiredNewAdoptedRecords: Int = 15,
        cooldownInterval: TimeInterval = 24 * 60 * 60,
        maxSampleRecords: Int = 40,
        minManualSampleRecords: Int = 3
    ) {
        self.requiredNewAdoptedRecords = max(1, requiredNewAdoptedRecords)
        self.cooldownInterval = max(0, cooldownInterval)
        self.maxSampleRecords = max(1, maxSampleRecords)
        self.minManualSampleRecords = max(1, minManualSampleRecords)
    }

    public func shouldAutoTrigger(snapshot: VoiceProfileSnapshot, now: Date = Date()) -> Bool {
        guard snapshot.profile.isEnabled else { return false }
        guard snapshot.newAdoptedSinceLastSynthesis >= requiredNewAdoptedRecords else { return false }
        guard let lastTimestamp = snapshot.profile.lastSynthesizedAt else { return true }
        guard let lastDate = Timestamp.date(from: lastTimestamp) else { return true }
        return now.timeIntervalSince(lastDate) >= cooldownInterval
    }
}

public struct VoiceProfileValidationPolicy: Sendable, Equatable {
    public static let standard = VoiceProfileValidationPolicy(
        minEvidenceCount: 3,
        minConfidence: 0.65,
        maxActiveTraits: 12,
        maxSummaryCharacters: 800,
        isLocalLightweight: false
    )

    public static let localLightweight = VoiceProfileValidationPolicy(
        minEvidenceCount: 4,
        minConfidence: 0.78,
        maxActiveTraits: 12,
        maxSummaryCharacters: 800,
        isLocalLightweight: true
    )

    public var minEvidenceCount: Int
    public var minConfidence: Double
    public var maxActiveTraits: Int
    public var maxSummaryCharacters: Int
    public var isLocalLightweight: Bool

    public init(
        minEvidenceCount: Int,
        minConfidence: Double,
        maxActiveTraits: Int = 12,
        maxSummaryCharacters: Int = 800,
        isLocalLightweight: Bool
    ) {
        self.minEvidenceCount = max(1, minEvidenceCount)
        self.minConfidence = min(1.0, max(0.0, minConfidence))
        self.maxActiveTraits = max(1, maxActiveTraits)
        self.maxSummaryCharacters = max(100, maxSummaryCharacters)
        self.isLocalLightweight = isLocalLightweight
    }

    public static func forProviderCategory(_ category: ProviderCategory) -> VoiceProfileValidationPolicy {
        category == .local ? .localLightweight : .standard
    }
}

/// Strictly excludes `source_text` so raw user grammar errors never enter synthesis.
public struct AdoptedPolishSample: Sendable, Equatable {
    public var recordID: String
    public var polishedText: String
    public var adoptedAt: String?

    public init(recordID: String, polishedText: String, adoptedAt: String?) {
        self.recordID = recordID
        self.polishedText = polishedText
        self.adoptedAt = adoptedAt
    }
}

/// Positive knowledge points (`term`, `tone`, `glossary`) used as corroborating signals.
public struct VoicePositiveKnowledgeSample: Sendable, Equatable {
    public var kind: String
    public var title: String
    public var preferredText: String
    public var rationale: String?
    public var confidence: Double?

    public init(
        kind: String,
        title: String,
        preferredText: String,
        rationale: String?,
        confidence: Double?
    ) {
        self.kind = kind
        self.title = title
        self.preferredText = preferredText
        self.rationale = rationale
        self.confidence = confidence
    }
}

public struct VoiceSynthesisSampleBundle: Sendable, Equatable {
    public var samples: [AdoptedPolishSample]
    public var positiveKnowledge: [VoicePositiveKnowledgeSample]
    public var totalAdoptedCount: Int

    public init(
        samples: [AdoptedPolishSample],
        positiveKnowledge: [VoicePositiveKnowledgeSample],
        totalAdoptedCount: Int
    ) {
        self.samples = samples
        self.positiveKnowledge = positiveKnowledge
        self.totalAdoptedCount = max(0, totalAdoptedCount)
    }
}

public struct SynthesizedVoiceTraitCandidate: Sendable, Equatable {
    public var category: VoiceTraitCategory
    public var title: String
    public var guidance: String
    public var evidenceCount: Int
    public var confidence: Double
    public var isGrammaticalErrorRisk: Bool
    public var matchedTraitID: String?
    public var canonicalTopic: String?

    public init(
        category: VoiceTraitCategory,
        title: String,
        guidance: String,
        evidenceCount: Int,
        confidence: Double,
        isGrammaticalErrorRisk: Bool,
        matchedTraitID: String? = nil,
        canonicalTopic: String? = nil
    ) {
        self.category = category
        self.title = title
        self.guidance = guidance
        self.evidenceCount = evidenceCount
        self.confidence = confidence
        self.isGrammaticalErrorRisk = isGrammaticalErrorRisk
        self.matchedTraitID = matchedTraitID
        self.canonicalTopic = canonicalTopic
    }
}

public struct VoiceProfileSynthesisOutput: Sendable, Equatable {
    public var schemaVersion: String
    public var traits: [SynthesizedVoiceTraitCandidate]
    public var compactPromptSummary: String

    public init(
        schemaVersion: String,
        traits: [SynthesizedVoiceTraitCandidate],
        compactPromptSummary: String
    ) {
        self.schemaVersion = schemaVersion
        self.traits = traits
        self.compactPromptSummary = compactPromptSummary
    }
}
