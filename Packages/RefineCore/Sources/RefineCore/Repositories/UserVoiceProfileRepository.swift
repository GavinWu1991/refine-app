import Foundation

public struct VoiceTraitMergeReference: Sendable, Equatable {
    public var redundantID: String
    public var mergedIntoID: String

    public init(redundantID: String, mergedIntoID: String) {
        self.redundantID = redundantID
        self.mergedIntoID = mergedIntoID
    }
}

public protocol UserVoiceProfileRepository: Sendable {
    func loadSnapshot(now: String) async throws -> VoiceProfileSnapshot
    func setEnabled(_ isEnabled: Bool, at timestamp: String) async throws -> VoiceProfileSnapshot
    func saveSynthesisResult(
        profile: UserVoiceProfile,
        traits: [UserVoiceTrait],
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot
    func updateTraitState(
        traitID: String,
        state: VoiceTraitState,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot
    func softDeleteTrait(
        traitID: String,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot
    func resetProfile(at timestamp: String) async throws -> VoiceProfileSnapshot
    func adoptedSynthesisSamples(limit: Int) async throws -> VoiceSynthesisSampleBundle
    func applyTraitConsolidation(
        primaryTraitsToUpdate: [UserVoiceTrait],
        redundantMerges: [VoiceTraitMergeReference],
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot
    func updateSingleTrait(
        _ trait: UserVoiceTrait,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot
    func mergeTraits(
        sourceTraitID: String,
        into targetTraitID: String,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot
}

public extension UserVoiceProfileRepository {
    func applyTraitConsolidation(
        primaryTraitsToUpdate: [UserVoiceTrait],
        redundantMerges: [VoiceTraitMergeReference],
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        try await loadSnapshot(now: timestamp)
    }

    func updateSingleTrait(
        _ trait: UserVoiceTrait,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        try await loadSnapshot(now: timestamp)
    }

    func mergeTraits(
        sourceTraitID: String,
        into targetTraitID: String,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        try await loadSnapshot(now: timestamp)
    }
}
