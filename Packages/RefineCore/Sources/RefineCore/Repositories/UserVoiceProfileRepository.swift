import Foundation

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
}
