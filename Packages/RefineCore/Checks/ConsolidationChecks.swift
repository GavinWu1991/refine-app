import Foundation
import RefineCore

func runConsolidationChecks() async {
    knowledgeNormalizerGroupsThanksVariantsAndSeparatesThanksTo()
    knowledgeArchiveClustersByConceptAndCrossKind()
    slowLoopValidatorAcceptsV1AndV2WithMatchedConcept()
    voiceTraitDedupAndMutedAntiResurrection()
    consolidationValidatorsRejectUnknownAndDuplicateIDs()
}

private func knowledgeNormalizerGroupsThanksVariantsAndSeparatesThanksTo() {
    let k1 = KnowledgeNormalizer.canonicalKey(sourceSpan: "thank you", preferredText: "thanks")
    let k2 = KnowledgeNormalizer.canonicalKey(sourceSpan: "thank you", preferredText: "thanks so much")
    let k3 = KnowledgeNormalizer.canonicalKey(sourceSpan: "Thank you very much", preferredText: "Thanks a lot!")
    let k4 = KnowledgeNormalizer.canonicalKey(sourceSpan: "because of", preferredText: "thanks to")

    expect(k1 == "thanks", "thanks canonical key: \(k1)")
    expect(k2 == "thanks", "thanks so much canonical key: \(k2)")
    expect(k3 == "thanks", "Thanks a lot! canonical key: \(k3)")
    expect(k4 == "thanks to", "thanks to must stay distinct: \(k4)")
    expect(k1 != k4, "thanks must not collide with thanks to")
}

private func knowledgeArchiveClustersByConceptAndCrossKind() {
    let concept = KnowledgeConcept(
        id: "c-thanks",
        kind: "phrasing",
        canonicalKey: "thanks",
        title: "Use concise thanks",
        titleZh: "用更自然的 thanks 替代 thank you",
        canonicalExpression: "thanks",
        canonicalExpressionZh: "谢谢",
        ruleSummary: "Prefer thanks in casual communication.",
        ruleSummaryZh: "日常沟通优先使用 thanks。",
        source: "auto_rule",
        isPinned: true,
        createdAt: "2026-12-10T10:00:00Z",
        updatedAt: "2026-12-10T10:00:00Z"
    )

    let p1 = KnowledgePoint(
        id: "kp-1",
        polishRecordID: "rec-1",
        kind: "phrasing",
        title: "Concise thanks",
        sourceSpan: "thank you",
        preferredText: "thanks",
        rationale: nil,
        confidence: 0.9,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-10T10:00:00Z",
        updatedAt: "2026-12-10T10:00:00Z",
        deletedAt: nil,
        conceptID: "c-thanks",
        canonicalKey: "thanks",
        assignmentSource: "llm_matched"
    )
    let p2 = KnowledgePoint(
        id: "kp-2",
        polishRecordID: "rec-2",
        kind: "tone",
        title: "Warm thanks",
        sourceSpan: "thank you",
        preferredText: "thanks so much",
        rationale: nil,
        confidence: 0.85,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-10T10:01:00Z",
        updatedAt: "2026-12-10T10:01:00Z",
        deletedAt: nil,
        conceptID: nil,
        canonicalKey: nil,
        assignmentSource: nil
    )
    let p3 = KnowledgePoint(
        id: "kp-3",
        polishRecordID: "rec-3",
        kind: "phrasing",
        title: "Preposition thanks to",
        sourceSpan: "because of",
        preferredText: "thanks to",
        rationale: nil,
        confidence: 0.9,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-10T10:02:00Z",
        updatedAt: "2026-12-10T10:02:00Z",
        deletedAt: nil,
        conceptID: nil,
        canonicalKey: nil,
        assignmentSource: nil
    )

    // With concept on p1 and no concept on p2, p1 is grouped by conceptID, p2 by canonicalKey ("thanks").
    // When both lack conceptID, p1 (phrasing) and p2 (tone) merge via Layer 1 cross-kind tolerance.
    let offlineArchive = KnowledgeArchive.build(from: [
        KnowledgePoint(
            id: p1.id, polishRecordID: p1.polishRecordID, kind: p1.kind, title: p1.title,
            sourceSpan: p1.sourceSpan, preferredText: p1.preferredText, rationale: p1.rationale,
            confidence: p1.confidence, schemaVersion: p1.schemaVersion, extractorProvider: p1.extractorProvider,
            extractorModel: p1.extractorModel, createdAt: p1.createdAt, updatedAt: p1.updatedAt, deletedAt: nil
        ),
        p2,
        p3,
    ])
    expect(offlineArchive.clusters.count == 2, "offline archive should yield 2 clusters (thanks + thanks to), got \(offlineArchive.clusters.count)")
    expect(offlineArchive.clusters.first?.frequency == 2, "thanks cluster should have frequency 2")

    let conceptArchive = KnowledgeArchive.build(from: [p1, p3], concepts: [concept])
    expect(conceptArchive.clusters.first?.isPinned == true, "pinned concept sorts first")
    expect(conceptArchive.clusters.first?.displayTitleZh == "用更自然的 thanks 替代 thank you", "concept titleZh shown")
}

private func slowLoopValidatorAcceptsV1AndV2WithMatchedConcept() {
    let v2 = Data(#"""
    {
      "schema_version": "2",
      "knowledge_points": [
        {
          "kind": "phrasing",
          "title": "Use thanks",
          "title_zh": "使用 thanks",
          "source_span": "thank you",
          "preferred_text": "thanks so much",
          "preferred_zh": "非常感谢",
          "rationale": "More natural.",
          "rationale_zh": "更自然。",
          "canonical_pattern": "thanks",
          "canonical_rule_zh": "用 thanks 替代 thank you",
          "matched_concept_id": "c-thanks",
          "error_category": "",
          "pattern_key": "",
          "pattern_title": "",
          "micro_tip": "",
          "confidence": 0.9
        }
      ]
    }
    """#.utf8)
    do {
        let items = try SlowLoopValidator.validate(jsonData: v2)
        expect(items.count == 1, "v2 item count")
        expect(items[0].canonicalPattern == "thanks", "v2 canonicalPattern")
        expect(items[0].matchedConceptID == "c-thanks", "v2 matchedConceptID")
    } catch {
        expect(false, "v2 validation failed: \(error)")
    }
}

private func voiceTraitDedupAndMutedAntiResurrection() {
    let profile = UserVoiceProfile.makeDefault(now: "2026-12-10T10:00:00Z")
    let t1 = UserVoiceTrait(
        id: "trait-1",
        profileID: profile.id,
        category: .stylisticPreference,
        traitKey: VoiceTraitKeyNormalizer.normalize(category: .stylisticPreference, title: "Use brief greetings", guidance: "Keep greetings concise"),
        title: "Use brief greetings",
        guidance: "Keep greetings concise",
        evidenceCount: 3,
        confidence: 0.85,
        sourceOrigin: .synthesized,
        state: .active,
        createdAt: "2026-12-10T10:00:00Z",
        updatedAt: "2026-12-10T10:00:00Z"
    )
    let tMuted = UserVoiceTrait(
        id: "trait-muted",
        profileID: profile.id,
        category: .registerStance,
        traitKey: VoiceTraitKeyNormalizer.normalize(category: .registerStance, title: "Avoid exclamation marks", guidance: "Keep punctuation restrained"),
        title: "Avoid exclamation marks",
        guidance: "Keep punctuation restrained",
        evidenceCount: 4,
        confidence: 0.9,
        sourceOrigin: .synthesized,
        state: .muted,
        createdAt: "2026-12-10T10:00:00Z",
        updatedAt: "2026-12-10T10:00:00Z"
    )

    let dupCandidate = SynthesizedVoiceTraitCandidate(
        category: .registerStance,
        title: "Prefer concise brief greetings",
        guidance: "Keep greetings concise and natural",
        evidenceCount: 5,
        confidence: 0.9,
        isGrammaticalErrorRisk: false
    )
    let mutedParaphrase = SynthesizedVoiceTraitCandidate(
        category: .stylisticPreference,
        title: "Restrained exclamation marks",
        guidance: "Avoid exclamation marks in Slack",
        evidenceCount: 5,
        confidence: 0.9,
        isGrammaticalErrorRisk: false
    )

    let merged = VoiceProfileMerger.merge(
        existingProfile: profile,
        existingTraits: [t1, tMuted],
        suppressedTraitKeys: [],
        candidates: [dupCandidate, mutedParaphrase],
        policy: .standard,
        totalAdoptedCount: 20,
        provider: "openai",
        model: "gpt-4o-mini",
        now: "2026-12-10T12:00:00Z"
    )

    expect(merged.addedCount == 0, "paraphrased duplicate and muted paraphrase must not be added as new traits")
    expect(merged.traitsToPersist.count == 2, "only original 2 traits persist")
    let updatedT1 = merged.traitsToPersist.first { $0.id == "trait-1" }
    expect(updatedT1?.evidenceCount == 5, "evidenceCount accumulated on merged duplicate")
    let stillMuted = merged.traitsToPersist.first { $0.id == "trait-muted" }
    expect(stillMuted?.state == .muted, "muted trait stays muted")
}

private func consolidationValidatorsRejectUnknownAndDuplicateIDs() {
    let validJSON = Data(#"""
    {
      "schema_version": "1",
      "merge_groups": [
        {
          "target_concept_id": "nonexistent-concept",
          "kind": "phrasing",
          "canonical_expression": "thanks",
          "canonical_expression_zh": "谢谢",
          "title": "Use thanks",
          "title_zh": "使用 thanks",
          "rule_summary": "Concise gratitude",
          "rule_summary_zh": "简洁致谢",
          "member_point_ids": ["p1", "p2", "hallucinated-id"]
        },
        {
          "target_concept_id": "",
          "kind": "phrasing",
          "canonical_expression": "duplicate",
          "canonical_expression_zh": "",
          "title": "Duplicate",
          "title_zh": "",
          "rule_summary": "",
          "rule_summary_zh": "",
          "member_point_ids": ["p1"]
        }
      ]
    }
    """#.utf8)
    do {
        let groups = try KnowledgeConsolidationValidator.validate(
            jsonData: validJSON,
            validPointIDs: ["p1", "p2"],
            validConceptIDs: []
        )
        expect(groups.count == 1, "second group dropped because p1 was already assigned")
        expect(groups[0].memberPointIDs == ["p1", "p2"], "hallucinated id filtered out")
        expect(groups[0].targetConceptID == nil, "unknown concept id cleared")
    } catch {
        expect(false, "knowledge consolidation validator failed: \(error)")
    }

    let profile = UserVoiceProfile.makeDefault(now: "2026-12-10T10:00:00Z")
    let t1 = UserVoiceTrait(
        id: "t1", profileID: profile.id, category: .stylisticPreference, traitKey: "k1",
        title: "Use brief greetings", guidance: "Keep greetings short",
        evidenceCount: 3, confidence: 0.9, sourceOrigin: .userEdited, state: .active,
        createdAt: "2026-12-10T10:00:00Z", updatedAt: "2026-12-10T10:00:00Z"
    )
    let t2 = UserVoiceTrait(
        id: "t2", profileID: profile.id, category: .stylisticPreference, traitKey: "k2",
        title: "Short greetings", guidance: "Prefer brief greetings",
        evidenceCount: 2, confidence: 0.8, sourceOrigin: .synthesized, state: .active,
        createdAt: "2026-12-10T10:00:00Z", updatedAt: "2026-12-10T10:00:00Z"
    )
    let tMuted = UserVoiceTrait(
        id: "tm", profileID: profile.id, category: .registerStance, traitKey: "km",
        title: "Avoid emojis", guidance: "No emojis",
        evidenceCount: 2, confidence: 0.8, sourceOrigin: .synthesized, state: .muted,
        createdAt: "2026-12-10T10:00:00Z", updatedAt: "2026-12-10T10:00:00Z"
    )
    let voiceBatchJSON = Data(#"""
    {
      "schema_version": "1",
      "consolidated_groups": [
        {
          "primary_trait_id": "t1",
          "redundant_trait_ids": ["t2", "tm"],
          "category": "stylistic_preference",
          "canonical_topic": "brief-greetings",
          "title": "Model overwrote title",
          "guidance": "Model overwrote guidance",
          "combined_evidence_count": 5
        }
      ]
    }
    """#.utf8)
    do {
        let groups = try VoiceConsolidationValidator.validateBatch(
            jsonData: voiceBatchJSON,
            existingTraitsByID: ["t1": t1, "t2": t2, "tm": tMuted]
        )
        expect(groups.count == 1, "voice batch group validated")
        expect(groups[0].title == "Use brief greetings", "userEdited title preserved")
        expect(groups[0].redundantTraitIDs == ["t2"], "muted trait excluded from batch merge")
    } catch {
        expect(false, "voice consolidation validator failed: \(error)")
    }
}
