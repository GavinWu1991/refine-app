import Foundation
import RefineCore

func runTranslationVaultChecks() {
    // 1. QueryNormalizer
    expect(QueryNormalizer.normalize("  Throttle, ") == "throttle", "trims spaces and outer punctuation")
    expect(QueryNormalizer.normalize("  CI/CD   pipeline! ") == "ci/cd pipeline", "collapses internal whitespace and lowercases")
    expect(QueryNormalizer.normalize("well-known") == "well-known", "preserves internal hyphen")
    expect(QueryNormalizer.normalize("don't!") == "don't", "preserves internal apostrophe")
    expect(QueryNormalizer.normalize("...") == "", "pure punctuation normalizes to empty")

    expect(
        QueryNormalizer.isEligibleForBlindSpot(text: "deployment pipeline", inputKind: .wordOrPhrase),
        "wordOrPhrase is eligible"
    )
    expect(
        QueryNormalizer.isEligibleForBlindSpot(text: String(repeating: "a", count: 60), inputKind: .sentenceOrParagraph),
        "<= 60 char sentence is eligible"
    )
    expect(
        !QueryNormalizer.isEligibleForBlindSpot(text: String(repeating: "a", count: 61), inputKind: .sentenceOrParagraph),
        "> 60 char sentence is excluded from blind spots"
    )

    // 2. CandidatePreferences.autoSaveTranslationHistory backward-compatible decode
    let legacyJSON = #"{"defaultTone":"technical","returnCopies":true}"#.data(using: .utf8)!
    let decodedLegacy = try? JSONDecoder().decode(CandidatePreferences.self, from: legacyJSON)
    expect(decodedLegacy?.autoSaveTranslationHistory == true, "legacy preferences default autoSaveTranslationHistory to true")

    var disabledPrefs = CandidatePreferences.default
    disabledPrefs.autoSaveTranslationHistory = false
    if let encoded = try? JSONEncoder().encode(disabledPrefs),
       let roundTripped = try? JSONDecoder().decode(CandidatePreferences.self, from: encoded) {
        expect(roundTripped.autoSaveTranslationHistory == false, "autoSaveTranslationHistory=false round-trips")
    } else {
        expect(false, "CandidatePreferences round-trip failed")
    }

    // 3. CorpusVaultExporter (Markdown & RFC 4180 CSV)
    let sample = SavedExpression(
        id: "expr-1",
        kind: .collocation,
        expressionText: "blue-green, deployment",
        normalizedText: "blue-green deployment",
        meaningOrTranslation: "蓝绿部署 \"零停机\"",
        usageNote: "常用架构发布术语",
        examples: ["We use blue-green deployment."],
        sourceContext: "Line1\nLine2",
        sourceAppName: "Slack",
        lookupCountSnapshot: 3,
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z"
    )
    let md = CorpusVaultExporter.markdown(from: [sample])
    expect(md.contains("## blue-green, deployment"), "markdown contains expression heading")
    expect(md.contains("地道搭配"), "markdown contains category title")
    expect(md.contains("Slack"), "markdown contains source app")

    let csv = CorpusVaultExporter.csv(from: [sample])
    expect(csv.contains("\"blue-green, deployment\""), "csv quotes comma field")
    expect(csv.contains("\"蓝绿部署 \"\"零停机\"\"\""), "csv escapes double quotes")
    expect(csv.contains("\"Line1\nLine2\""), "csv quotes newline field")
}
