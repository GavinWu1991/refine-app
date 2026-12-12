import Foundation

public enum VoiceTraitKeyNormalizer {
    private static let stopwordTokens: Set<String> = [
        "use", "prefer", "keep", "avoid", "maintain", "always", "never",
        "make", "ensure", "write", "be", "the", "a", "an", "and", "or",
        "to", "for", "of", "in", "with", "more", "less", "very",
        "使用", "保持", "尽量", "避免", "偏好",
    ]

    public static func normalize(category: VoiceTraitCategory, title: String, guidance: String) -> String {
        let tokens = coreTokens(title: title, guidance: "")
        let primarySlug = tokens.isEmpty ? slugify(title) : tokens.sorted().prefix(5).joined(separator: "-")
        let slug = primarySlug.isEmpty ? slugify(String(guidance.prefix(32))) : primarySlug
        let safeSlug = slug.isEmpty ? "trait" : slug
        return "\(category.rawValue):\(safeSlug)"
    }

    public static func coreTokens(title: String, guidance: String) -> Set<String> {
        let combined = "\(title) \(guidance)".lowercased()
        let raw = combined
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !stopwordTokens.contains($0) && $0.count >= 2 }
        return Set(raw)
    }

    public static func tokenOverlapScore(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let intersection = lhs.intersection(rhs).count
        if intersection == 0 { return 0 }
        return Double(intersection) / Double(lhs.union(rhs).count)
    }

    public static func categoriesCompatible(_ lhs: VoiceTraitCategory, _ rhs: VoiceTraitCategory) -> Bool {
        if lhs == rhs { return true }
        let pair: Set<VoiceTraitCategory> = [lhs, rhs]
        return pair == [.registerStance, .stylisticPreference]
    }

    public static func areNearDuplicates(
        categoryA: VoiceTraitCategory,
        titleA: String,
        guidanceA: String,
        categoryB: VoiceTraitCategory,
        titleB: String,
        guidanceB: String
    ) -> Bool {
        guard categoriesCompatible(categoryA, categoryB) else { return false }
        let titleTokensA = coreTokens(title: titleA, guidance: "")
        let titleTokensB = coreTokens(title: titleB, guidance: "")
        if tokenOverlapScore(titleTokensA, titleTokensB) >= 0.55 {
            return true
        }
        let allA = coreTokens(title: titleA, guidance: guidanceA)
        let allB = coreTokens(title: titleB, guidance: guidanceB)
        return tokenOverlapScore(allA, allB) >= 0.55
    }

    private static func slugify(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = ""
        var lastWasDash = false

        for scalar in lower.unicodeScalars {
            if isKeptScalar(scalar) {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
            if result.count >= 48 {
                break
            }
        }

        while result.hasSuffix("-") {
            result.removeLast()
        }
        return result
    }

    private static func isKeptScalar(_ scalar: Unicode.Scalar) -> Bool {
        if (0x30...0x39).contains(scalar.value) || (0x61...0x7A).contains(scalar.value) {
            return true
        }
        if (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) {
            return true
        }
        return false
    }
}

public enum AntiFossilizationGuard {
    private static let placeholderPattern = try! NSRegularExpression(pattern: #"\{\{[A-Z0-9_]+\}\}"#)

    private static let blockedSubstrings: [String] = [
        "there have",
        "there has",
        "article_determiner",
        "verb_tense",
        "collocation_idiom",
        "sentence_structure",
        "grammar error",
        "grammatical error",
        "missing article",
        "omit article",
        "omitted article",
        "wrong preposition",
        "preposition error",
        "subject-verb agreement",
        "tense error",
        "tense confusion",
        "spelling error",
        "typo",
        "chinglish",
        "negative transfer",
        "ungrammatical",
        "non-idiomatic",
        "语法错误",
        "错因",
        "母语负迁移",
        "负迁移",
        "中式直译",
        "中式英语",
        "冠词漏用",
        "漏用冠词",
        "冠词缺失",
        "时态错误",
        "时态混淆",
        "介词混淆",
        "介词误用",
        "主谓一致",
        "拼写错误",
    ]

    public static func allows(_ candidate: SynthesizedVoiceTraitCandidate) -> Bool {
        guard !candidate.isGrammaticalErrorRisk else { return false }
        let title = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let guidance = candidate.guidance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !guidance.isEmpty else { return false }

        if containsPlaceholder(title) || containsPlaceholder(guidance) {
            return false
        }

        let combined = "\(title) \(guidance)".lowercased()
        for blocked in blockedSubstrings {
            if combined.contains(blocked) {
                return false
            }
        }
        return true
    }

    private static func containsPlaceholder(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return placeholderPattern.firstMatch(in: text, range: range) != nil
    }
}

public enum VoiceProfileValidationError: Error, Sendable, Equatable {
    case invalidJSON
    case schemaVersion
    case emptyAfterFilter
}

public enum VoiceProfileValidator {
    private static let booleanType = type(of: NSNumber(value: true))

    public static func validate(
        jsonData: Data,
        policy: VoiceProfileValidationPolicy
    ) throws -> VoiceProfileSynthesisOutput {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw VoiceProfileValidationError.invalidJSON
        }
        let version = (root["schema_version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let version, VoiceProfileSchema.acceptedVersions.contains(version) else {
            throw VoiceProfileValidationError.schemaVersion
        }
        guard let rawTraits = root["traits"] as? [Any] else {
            throw VoiceProfileValidationError.invalidJSON
        }
        guard let rawSummary = root["compact_prompt_summary"] as? String else {
            throw VoiceProfileValidationError.invalidJSON
        }

        var accepted: [SynthesizedVoiceTraitCandidate] = []
        var seenKeys = Set<String>()

        for item in rawTraits {
            guard let object = item as? [String: Any] else { continue }
            guard let rawCategory = (object["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let category = VoiceTraitCategory(rawValue: rawCategory),
                  let rawTitle = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTitle.isEmpty,
                  let rawGuidance = (object["guidance"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawGuidance.isEmpty,
                  let evidenceCount = integerValue(object["evidence_count"]),
                  let confidence = confidenceValue(object["confidence"]),
                  let isErrorRisk = booleanValue(object["is_grammatical_error_risk"])
            else {
                continue
            }

            let matchedTraitID = (object["matched_trait_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let canonicalTopic = (object["canonical_topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            let candidate = SynthesizedVoiceTraitCandidate(
                category: category,
                title: String(rawTitle.prefix(80)),
                guidance: String(rawGuidance.prefix(240)),
                evidenceCount: evidenceCount,
                confidence: confidence,
                isGrammaticalErrorRisk: isErrorRisk,
                matchedTraitID: (matchedTraitID?.isEmpty == false) ? matchedTraitID : nil,
                canonicalTopic: (canonicalTopic?.isEmpty == false) ? canonicalTopic : nil
            )

            guard candidate.evidenceCount >= policy.minEvidenceCount,
                  candidate.confidence >= policy.minConfidence,
                  AntiFossilizationGuard.allows(candidate)
            else {
                continue
            }

            let key = VoiceTraitKeyNormalizer.normalize(
                category: candidate.category,
                title: candidate.title,
                guidance: candidate.guidance
            )
            guard seenKeys.insert(key).inserted else { continue }
            accepted.append(candidate)
        }

        accepted.sort { lhs, rhs in
            if lhs.evidenceCount != rhs.evidenceCount { return lhs.evidenceCount > rhs.evidenceCount }
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            if lhs.category.sortOrder != rhs.category.sortOrder {
                return lhs.category.sortOrder < rhs.category.sortOrder
            }
            return lhs.title < rhs.title
        }
        if accepted.count > policy.maxActiveTraits {
            accepted = Array(accepted.prefix(policy.maxActiveTraits))
        }

        if accepted.isEmpty, !rawTraits.isEmpty {
            throw VoiceProfileValidationError.emptyAfterFilter
        }

        return VoiceProfileSynthesisOutput(
            schemaVersion: VoiceProfileSchema.version,
            traits: accepted,
            compactPromptSummary: rawSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func integerValue(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber else { return nil }
        if type(of: number) == booleanType { return nil }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite, doubleValue >= 0, doubleValue.rounded() == doubleValue else {
            return nil
        }
        return number.intValue
    }

    private static func confidenceValue(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber else { return nil }
        if type(of: number) == booleanType { return nil }
        let value = number.doubleValue
        guard value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    private static func booleanValue(_ raw: Any?) -> Bool? {
        guard let number = raw as? NSNumber, type(of: number) == booleanType else {
            return nil
        }
        return number.boolValue
    }
}

public enum VoiceProfileSummaryBuilder {
    public static func build(
        traits: [UserVoiceTrait],
        policy: VoiceProfileValidationPolicy = .standard
    ) -> String {
        let injectable = traits
            .filter(\.isInjectable)
            .sorted { lhs, rhs in
                if lhs.state == .pinned, rhs.state != .pinned { return true }
                if lhs.state != .pinned, rhs.state == .pinned { return false }
                if lhs.evidenceCount != rhs.evidenceCount { return lhs.evidenceCount > rhs.evidenceCount }
                let lConf = lhs.confidence ?? 0
                let rConf = rhs.confidence ?? 0
                if lConf != rConf { return lConf > rConf }
                if lhs.category.sortOrder != rhs.category.sortOrder {
                    return lhs.category.sortOrder < rhs.category.sortOrder
                }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.traitKey < rhs.traitKey
            }

        let capped = Array(injectable.prefix(policy.maxActiveTraits))
        guard !capped.isEmpty else { return "" }

        let limit = policy.maxSummaryCharacters
        var lines: [String] = []
        var currentLength = 0

        for trait in capped {
            let trimmedGuidance = trait.guidance.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawContent = trimmedGuidance.isEmpty
                ? trait.title.trimmingCharacters(in: .whitespacesAndNewlines)
                : trimmedGuidance
            guard !rawContent.isEmpty else { continue }

            let bulletLine = "- \(rawContent)"
            let separatorCost = lines.isEmpty ? 0 : 1

            if currentLength + separatorCost + bulletLine.count <= limit {
                lines.append(bulletLine)
                currentLength += separatorCost + bulletLine.count
            } else if lines.isEmpty {
                // Single oversized first line: clip cleanly on a word/punctuation boundary.
                let clipped = clipCleanly(bulletLine, maxLength: limit)
                if !clipped.isEmpty {
                    lines.append(clipped)
                }
                break
            } else {
                // Stop on whole-item boundary to prevent partial sentences entering prompts.
                break
            }
        }

        return lines.joined(separator: "\n")
    }

    private static func clipCleanly(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        guard maxLength > 2 else { return String(text.prefix(maxLength)) }
        let prefix = String(text.prefix(maxLength))
        if let lastSpace = prefix.lastIndex(where: { $0 == " " || $0 == "，" || $0 == "," || $0 == "。" || $0 == "." }) {
            let candidate = String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count >= maxLength / 2 {
                return candidate
            }
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum VoiceProfileMerger {
    public struct MergeResult: Sendable, Equatable {
        public var profile: UserVoiceProfile
        public var traitsToPersist: [UserVoiceTrait]
        public var addedCount: Int
        public var updatedCount: Int

        public init(
            profile: UserVoiceProfile,
            traitsToPersist: [UserVoiceTrait],
            addedCount: Int,
            updatedCount: Int
        ) {
            self.profile = profile
            self.traitsToPersist = traitsToPersist
            self.addedCount = addedCount
            self.updatedCount = updatedCount
        }
    }

    public static func merge(
        existingProfile: UserVoiceProfile,
        existingTraits: [UserVoiceTrait],
        suppressedTraitKeys: Set<String>,
        candidates: [SynthesizedVoiceTraitCandidate],
        policy: VoiceProfileValidationPolicy,
        totalAdoptedCount: Int,
        provider: String,
        model: String,
        now: String
    ) -> MergeResult {
        var traitsByKey: [String: UserVoiceTrait] = [:]
        var traitsByID: [String: UserVoiceTrait] = [:]
        for trait in existingTraits where trait.deletedAt == nil {
            traitsByKey[trait.traitKey] = trait
            traitsByID[trait.id] = trait
        }

        let mutedTraits = existingTraits.filter { $0.deletedAt == nil && $0.state == .muted }
        var addedCount = 0
        var updatedCount = 0

        for candidate in candidates {
            let key = VoiceTraitKeyNormalizer.normalize(
                category: candidate.category,
                title: candidate.title,
                guidance: candidate.guidance
            )
            if suppressedTraitKeys.contains(key) {
                continue
            }

            // Approximate muted-trait anti-resurrection check: keep muted state, update metadata only.
            if let mutedMatch = mutedTraits.first(where: { muted in
                VoiceTraitKeyNormalizer.areNearDuplicates(
                    categoryA: candidate.category,
                    titleA: candidate.title,
                    guidanceA: candidate.guidance,
                    categoryB: muted.category,
                    titleB: muted.title,
                    guidanceB: muted.guidance
                )
            }) {
                var updatedMuted = traitsByKey[mutedMatch.traitKey] ?? mutedMatch
                updatedMuted.evidenceCount = max(updatedMuted.evidenceCount, candidate.evidenceCount)
                updatedMuted.confidence = candidate.confidence
                updatedMuted.updatedAt = now
                traitsByKey[updatedMuted.traitKey] = updatedMuted
                traitsByID[updatedMuted.id] = updatedMuted
                continue
            }

            let matchedKey: String?
            if let explicitID = candidate.matchedTraitID, let byID = traitsByID[explicitID] {
                matchedKey = byID.traitKey
            } else if traitsByKey[key] != nil {
                matchedKey = key
            } else {
                matchedKey = traitsByKey.values.first(where: { existing in
                    VoiceTraitKeyNormalizer.areNearDuplicates(
                        categoryA: candidate.category,
                        titleA: candidate.title,
                        guidanceA: candidate.guidance,
                        categoryB: existing.category,
                        titleB: existing.title,
                        guidanceB: existing.guidance
                    )
                })?.traitKey
            }

            if let matchedKey, var existing = traitsByKey[matchedKey] {
                if existing.state == .muted {
                    // Never automatically re-enable a trait that the user explicitly muted.
                    existing.evidenceCount = max(existing.evidenceCount, candidate.evidenceCount)
                    existing.confidence = candidate.confidence
                    existing.updatedAt = now
                    traitsByKey[matchedKey] = existing
                    traitsByID[existing.id] = existing
                } else if existing.sourceOrigin == .userEdited {
                    // Preserve user-edited wording while updating metadata.
                    existing.evidenceCount = max(existing.evidenceCount, candidate.evidenceCount)
                    existing.updatedAt = now
                    traitsByKey[matchedKey] = existing
                    traitsByID[existing.id] = existing
                } else {
                    existing.category = candidate.category
                    existing.title = candidate.title
                    existing.guidance = candidate.guidance
                    existing.evidenceCount = max(existing.evidenceCount, candidate.evidenceCount)
                    existing.confidence = candidate.confidence
                    existing.canonicalTopic = candidate.canonicalTopic ?? existing.canonicalTopic
                    existing.consolidationSource = candidate.matchedTraitID != nil ? "llm_matched" : "local_rule"
                    existing.updatedAt = now
                    traitsByKey[matchedKey] = existing
                    traitsByID[existing.id] = existing
                    updatedCount += 1
                }
            } else {
                let currentActiveCount = traitsByKey.values.filter(\.isInjectable).count
                guard currentActiveCount < policy.maxActiveTraits else {
                    continue
                }
                let created = UserVoiceTrait(
                    id: UUID().uuidString.lowercased(),
                    profileID: existingProfile.id,
                    category: candidate.category,
                    traitKey: key,
                    title: candidate.title,
                    guidance: candidate.guidance,
                    evidenceCount: candidate.evidenceCount,
                    confidence: candidate.confidence,
                    sourceOrigin: .synthesized,
                    state: .active,
                    createdAt: now,
                    updatedAt: now,
                    deletedAt: nil,
                    canonicalTopic: candidate.canonicalTopic,
                    consolidationSource: "local_rule"
                )
                traitsByKey[key] = created
                traitsByID[created.id] = created
                addedCount += 1
            }
        }

        let mergedTraits = Array(traitsByKey.values)
        let summaryText = VoiceProfileSummaryBuilder.build(traits: mergedTraits, policy: policy)

        var nextProfile = existingProfile
        nextProfile.summaryText = summaryText
        nextProfile.lastSynthesizedRecordCount = max(existingProfile.lastSynthesizedRecordCount, totalAdoptedCount)
        nextProfile.lastSynthesizedAt = now
        nextProfile.synthesizerProvider = provider
        nextProfile.synthesizerModel = model
        nextProfile.schemaVersion = VoiceProfileSchema.version
        nextProfile.updatedAt = now

        return MergeResult(
            profile: nextProfile,
            traitsToPersist: mergedTraits,
            addedCount: addedCount,
            updatedCount: updatedCount
        )
    }
}
