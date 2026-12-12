import Foundation

public struct VoiceConsolidatedTraitGroup: Sendable, Equatable {
    public var primaryTraitID: String
    public var redundantTraitIDs: [String]
    public var category: VoiceTraitCategory
    public var canonicalTopic: String
    public var title: String
    public var guidance: String
    public var combinedEvidenceCount: Int

    public init(
        primaryTraitID: String,
        redundantTraitIDs: [String],
        category: VoiceTraitCategory,
        canonicalTopic: String,
        title: String,
        guidance: String,
        combinedEvidenceCount: Int
    ) {
        self.primaryTraitID = primaryTraitID
        self.redundantTraitIDs = redundantTraitIDs
        self.category = category
        self.canonicalTopic = canonicalTopic
        self.title = title
        self.guidance = guidance
        self.combinedEvidenceCount = combinedEvidenceCount
    }
}

public struct VoiceSingleTraitCalibrationResult: Sendable, Equatable {
    public var category: VoiceTraitCategory
    public var canonicalTopic: String
    public var title: String
    public var guidance: String
    public var evidenceCount: Int
    public var duplicateOfTraitID: String?
    public var isGrammaticalErrorRisk: Bool

    public init(
        category: VoiceTraitCategory,
        canonicalTopic: String,
        title: String,
        guidance: String,
        evidenceCount: Int,
        duplicateOfTraitID: String?,
        isGrammaticalErrorRisk: Bool
    ) {
        self.category = category
        self.canonicalTopic = canonicalTopic
        self.title = title
        self.guidance = guidance
        self.evidenceCount = evidenceCount
        self.duplicateOfTraitID = duplicateOfTraitID
        self.isGrammaticalErrorRisk = isGrammaticalErrorRisk
    }
}

public enum VoiceConsolidationSchema {
    public static let version = "1"
    public static let batchName = "refine_voice_trait_consolidation"
    public static let singleName = "refine_voice_trait_calibration"

    public static func batchSchemaObject() -> [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["schema_version", "consolidated_groups"],
        "properties": [
            "schema_version": ["type": "string", "enum": ["1"]],
            "consolidated_groups": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": [
                        "primary_trait_id",
                        "redundant_trait_ids",
                        "category",
                        "canonical_topic",
                        "title",
                        "guidance",
                        "combined_evidence_count",
                    ],
                    "properties": [
                        "primary_trait_id": ["type": "string"],
                        "redundant_trait_ids": ["type": "array", "items": ["type": "string"]],
                        "category": [
                            "type": "string",
                            "enum": VoiceTraitCategory.allCases.map(\.rawValue),
                        ],
                        "canonical_topic": ["type": "string"],
                        "title": ["type": "string"],
                        "guidance": ["type": "string"],
                        "combined_evidence_count": ["type": "integer"],
                    ],
                ],
            ],
        ],
    ] }

    public static func singleSchemaObject() -> [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": [
            "schema_version",
            "category",
            "canonical_topic",
            "title",
            "guidance",
            "evidence_count",
            "duplicate_of_trait_id",
            "is_grammatical_error_risk",
        ],
        "properties": [
            "schema_version": ["type": "string", "enum": ["1"]],
            "category": [
                "type": "string",
                "enum": VoiceTraitCategory.allCases.map(\.rawValue),
            ],
            "canonical_topic": ["type": "string"],
            "title": ["type": "string"],
            "guidance": ["type": "string"],
            "evidence_count": ["type": "integer"],
            "duplicate_of_trait_id": ["type": "string"],
            "is_grammatical_error_risk": ["type": "boolean"],
        ],
    ] }

    public static let batchSystem = """
    Deduplicate semantically equivalent positive writing style traits.
    Return only JSON matching the schema. Use an empty consolidated_groups array if no traits should be merged.
    CRITICAL RULES:
    - Never merge a muted trait with an active trait. Never re-introduce grammatical errors or {{PII_...}} placeholders.
    - Only reference trait IDs from the provided input list without duplicates.
    """

    public static let singleSystem = """
    Calibrate a single positive writing style trait against accepted polished messages and check if it duplicates another existing trait.
    Return only JSON matching the schema.
    CRITICAL RULES:
    - Never introduce grammatical errors or {{PII_...}} placeholders; set is_grammatical_error_risk=true if risky.
    - Set duplicate_of_trait_id to an existing non-muted trait id if semantically equivalent; otherwise "".
    """

    public static func batchUserMessage(traits: [UserVoiceTrait]) -> String {
        var lines = ["Existing voice traits:"]
        for trait in traits {
            lines.append("- id=\(trait.id) | category=\(trait.category.rawValue) | state=\(trait.state.rawValue) | origin=\(trait.sourceOrigin.rawValue) | evidence=\(trait.evidenceCount) | title=\(trait.title) | guidance=\(trait.guidance)")
        }
        return lines.joined(separator: "\n")
    }

    public static func singleUserMessage(
        target: UserVoiceTrait,
        otherTraits: [UserVoiceTrait],
        samples: [AdoptedPolishSample]
    ) -> String {
        var lines = [
            "Target trait to calibrate:",
            "- id=\(target.id) | category=\(target.category.rawValue) | title=\(target.title) | guidance=\(target.guidance) | evidence=\(target.evidenceCount)",
            "",
        ]
        if !otherTraits.isEmpty {
            lines.append("Other existing traits (for duplicate check):")
            for t in otherTraits.prefix(15) {
                lines.append("- id=\(t.id) | category=\(t.category.rawValue) | state=\(t.state.rawValue) | title=\(t.title) | guidance=\(t.guidance)")
            }
            lines.append("")
        }
        if !samples.isEmpty {
            lines.append("Recent accepted polished messages:")
            for sample in samples.prefix(15) {
                lines.append("- \(sample.polishedText)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum VoiceConsolidationValidator {
    private static let booleanType = type(of: NSNumber(value: true))

    public static func validateBatch(
        jsonData: Data,
        existingTraitsByID: [String: UserVoiceTrait]
    ) throws -> [VoiceConsolidatedTraitGroup] {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw VoiceProfileValidationError.invalidJSON
        }
        guard (root["schema_version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == VoiceConsolidationSchema.version else {
            throw VoiceProfileValidationError.schemaVersion
        }
        guard let rawGroups = root["consolidated_groups"] as? [Any] else {
            throw VoiceProfileValidationError.invalidJSON
        }

        var usedIDs = Set<String>()
        var result: [VoiceConsolidatedTraitGroup] = []

        for item in rawGroups {
            guard let obj = item as? [String: Any],
                  let primaryID = (obj["primary_trait_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let primaryTrait = existingTraitsByID[primaryID],
                  primaryTrait.state != .muted,
                  usedIDs.insert(primaryID).inserted,
                  let rawCat = (obj["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let category = VoiceTraitCategory(rawValue: rawCat),
                  let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let guidance = (obj["guidance"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !guidance.isEmpty,
                  let rawRedundant = obj["redundant_trait_ids"] as? [String]
            else { continue }

            let candidate = SynthesizedVoiceTraitCandidate(
                category: category,
                title: String(title.prefix(80)),
                guidance: String(guidance.prefix(240)),
                evidenceCount: max(1, (obj["combined_evidence_count"] as? NSNumber)?.intValue ?? primaryTrait.evidenceCount),
                confidence: primaryTrait.confidence ?? 0.85,
                isGrammaticalErrorRisk: false
            )
            guard AntiFossilizationGuard.allows(candidate) else { continue }

            var redundantIDs: [String] = []
            for rawID in rawRedundant {
                let rid = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let rt = existingTraitsByID[rid],
                      rt.state != .muted,
                      usedIDs.insert(rid).inserted
                else { continue }
                redundantIDs.append(rid)
            }
            guard !redundantIDs.isEmpty else { continue }

            let topic = (obj["canonical_topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            result.append(VoiceConsolidatedTraitGroup(
                primaryTraitID: primaryID,
                redundantTraitIDs: redundantIDs,
                category: category,
                canonicalTopic: topic.isEmpty ? VoiceTraitKeyNormalizer.normalize(category: category, title: title, guidance: guidance) : topic,
                title: primaryTrait.sourceOrigin == .userEdited ? primaryTrait.title : String(title.prefix(80)),
                guidance: primaryTrait.sourceOrigin == .userEdited ? primaryTrait.guidance : String(guidance.prefix(240)),
                combinedEvidenceCount: candidate.evidenceCount
            ))
        }
        return result
    }

    public static func validateSingle(
        jsonData: Data,
        otherTraitsByID: [String: UserVoiceTrait]
    ) throws -> VoiceSingleTraitCalibrationResult {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw VoiceProfileValidationError.invalidJSON
        }
        guard (root["schema_version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == VoiceConsolidationSchema.version else {
            throw VoiceProfileValidationError.schemaVersion
        }
        guard let rawCat = (root["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let category = VoiceTraitCategory(rawValue: rawCat),
              let title = (root["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty,
              let guidance = (root["guidance"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !guidance.isEmpty,
              let isRisk = (root["is_grammatical_error_risk"] as? NSNumber).flatMap({ type(of: $0) == booleanType ? $0.boolValue : nil })
        else {
            throw VoiceProfileValidationError.invalidJSON
        }

        let evidence = max(1, (root["evidence_count"] as? NSNumber)?.intValue ?? 1)
        let candidate = SynthesizedVoiceTraitCandidate(
            category: category,
            title: String(title.prefix(80)),
            guidance: String(guidance.prefix(240)),
            evidenceCount: evidence,
            confidence: 0.85,
            isGrammaticalErrorRisk: isRisk
        )
        guard AntiFossilizationGuard.allows(candidate) else {
            throw VoiceProfileValidationError.emptyAfterFilter
        }

        let rawDup = (root["duplicate_of_trait_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let validDup = rawDup.flatMap { id -> String? in
            guard let target = otherTraitsByID[id], target.state != .muted else { return nil }
            return id
        }
        let topic = (root["canonical_topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VoiceSingleTraitCalibrationResult(
            category: category,
            canonicalTopic: topic.isEmpty ? VoiceTraitKeyNormalizer.normalize(category: category, title: title, guidance: guidance) : topic,
            title: String(title.prefix(80)),
            guidance: String(guidance.prefix(240)),
            evidenceCount: evidence,
            duplicateOfTraitID: validDup,
            isGrammaticalErrorRisk: isRisk
        )
    }
}
