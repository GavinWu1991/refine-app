import Foundation
import RefineCore

func runSyntaxFixChecks() {
    let system = SyntaxFixPrompts.system
    expect(!system.contains("Rewrite the draft"), "syntax prompt does not rewrite")
    expect(system.contains("{{"), "syntax prompt keeps redaction placeholders")
    expect(system.contains("URL"), "syntax prompt protects spans")
    expect(SyntaxFixPrompts.version == "fast-loop-syntax-fix-v1", "syntax prompt version")

    let composed = TabPromptComposer.compose(
        style: .syntaxFix,
        source: "he go home",
        voiceProfileSummary: "always formal"
    )
    expect(!composed.systemPrompt.contains("Rewrite the draft"), "composed syntax prompt does not rewrite")
    expect(!composed.systemPrompt.contains("always formal"), "syntax prompt ignores voice")
    expect(!composed.userMessage.contains("Style:"), "syntax user message has no style line")
    expect(composed.userMessage.contains("Target language: keep"), "syntax user message keeps language")
    expect(composed.userMessage.contains("he go home"), "syntax user message includes the draft")

    let polish = TabPromptComposer.compose(style: .builtInCasual, source: "hi", voiceProfileSummary: nil)
    expect(polish.systemPrompt.contains("Rewrite the draft"), "polish prompt still rewrites")
    expect(polish.userMessage.contains("Style:"), "polish user message names the style")

    expect(!PolishStyleID.allBuiltins.contains(PolishStyleID.syntaxFix), "syntax fix is not a builtin polish style")
    expect(PolishStyle.syntaxFix.name == "语法纠错", "syntax fix display name")
    expect(PolishStyle.builtIns.allSatisfy { $0.id != PolishStyleID.syntaxFix }, "built-in list omits syntax fix")

    let same = SyntaxFixSummary.make(original: "Hello world.", corrected: "Hello world.")
    expect(!same.hasChanges && same.editRatio == 0 && !same.heavyEdit, "identical text is unchanged")

    let padded = SyntaxFixSummary.make(original: "\n Hello world. \n", corrected: "Hello world.")
    expect(!padded.hasChanges, "surrounding whitespace is not a change")

    let punctuation = SyntaxFixSummary.make(original: "Hello world.", corrected: "Hello world!")
    expect(punctuation.hasChanges && punctuation.editRatio == 0 && !punctuation.heavyEdit, "punctuation-only change has ratio 0")

    let short = SyntaxFixSummary.make(original: "one two three", corrected: "alpha beta gamma")
    expect(short.hasChanges && short.originalWordCount < 6 && !short.heavyEdit, "short text does not warn")

    let heavyOriginal = (1...6).map { "word\($0)" }.joined(separator: " ")
    let heavyCorrected = "alpha beta gamma word4 word5 word6"
    let heavy = SyntaxFixSummary.make(original: heavyOriginal, corrected: heavyCorrected)
    expect(heavy.originalWordCount >= 6 && heavy.editRatio > 0.35 && heavy.heavyEdit, "six words with a large edit warns")

    let boundaryOriginal = (1...20).map { "word\($0)" }.joined(separator: " ")
    let boundaryCorrected = (1...7).map { "alt\($0)" }.joined(separator: " ")
        + " "
        + (8...20).map { "word\($0)" }.joined(separator: " ")
    let boundary = SyntaxFixSummary.make(original: boundaryOriginal, corrected: boundaryCorrected)
    expect(boundary.originalWordCount == 20 && abs(boundary.editRatio - 0.35) < 0.0001 && !boundary.heavyEdit, "ratio equal to 0.35 does not warn")

    let ollama = ProviderState(
        provider: .ollama,
        category: .local,
        hasKey: false,
        allowsEmptyKey: true,
        hasModelName: true,
        status: .accepted,
        checkedAt: "2026-12-01T10:00:00Z"
    )
    let deepseek = ProviderState(
        provider: .deepseek,
        category: .cloud,
        hasKey: true,
        allowsEmptyKey: false,
        hasModelName: true,
        status: .accepted,
        checkedAt: "2026-12-01T09:00:00Z"
    )
    let groq = ProviderState(
        provider: .groq,
        category: .cloud,
        hasKey: false,
        allowsEmptyKey: false,
        hasModelName: true,
        status: .notChecked,
        checkedAt: nil
    )
    let states = [ollama, deepseek, groq]
    let follow = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .ollama,
        fastModelOverride: "qwen",
        slowLoopRoute: .followFastLoop
    )
    let followed = ProviderSelection.resolveSyntaxFix(policy: follow, states: states)
    expect(
        followed == .ready(ResolvedRouteTarget(providerID: .ollama, modelOverride: "qwen")),
        "syntax fix follows the polish model"
    )
    expect(
        ProviderSelection.resolveFast(policy: follow, states: states)
            == ResolvedRouteTarget(providerID: .ollama, modelOverride: "qwen"),
        "follow-fast syntax route does not change polish"
    )

    let custom = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .ollama,
        fastModelOverride: "qwen",
        slowLoopRoute: .custom(providerID: .deepseek, model: "slow-model"),
        syntaxFixRoute: .custom(providerID: .deepseek, model: "cheap")
    )
    expect(
        ProviderSelection.resolveSyntaxFix(policy: custom, states: states)
            == .ready(ResolvedRouteTarget(providerID: .deepseek, modelOverride: "cheap")),
        "custom syntax route uses its own model"
    )
    expect(
        ProviderSelection.resolveFast(policy: custom, states: states)
            == ResolvedRouteTarget(providerID: .ollama, modelOverride: "qwen"),
        "custom syntax route does not change polish"
    )
    expect(
        ProviderSelection.resolveSlow(
            policy: custom,
            fastTarget: ProviderSelection.resolveFast(policy: custom, states: states),
            states: states
        ) == ResolvedRouteTarget(providerID: .deepseek, modelOverride: "slow-model"),
        "custom syntax route does not change slow loop"
    )

    let unavailable = ModelRoutingPolicy(
        syntaxFixRoute: .custom(providerID: .groq, model: "cheap")
    )
    expect(
        ProviderSelection.resolveSyntaxFix(policy: unavailable, states: states) == .unavailable,
        "unusable custom syntax provider does not fall back"
    )
    let blankModel = ModelRoutingPolicy(
        syntaxFixRoute: .custom(providerID: .deepseek, model: "  ")
    )
    expect(
        ProviderSelection.resolveSyntaxFix(policy: blankModel, states: states) == .unavailable,
        "blank custom syntax model does not fall back"
    )
    expect(
        ProviderSelection.resolveSyntaxFix(policy: ModelRoutingPolicy(), states: []) == .noProvider,
        "missing polish provider is no provider"
    )

    let legacy = Data(#"{"defaultTone":"technical","diffMode":"full"}"#.utf8)
    let decoded = try? JSONDecoder().decode(CandidatePreferences.self, from: legacy)
    expect(decoded?.pinSyntaxFixFirst == false, "old candidate preferences stay unpinned")
    expect(!CandidatePreferences.default.pinSyntaxFixFirst, "pin defaults to false")

    let empty = CapturePresentation.make(
        rawText: "",
        route: .direct,
        bundleIdentifier: nil,
        appName: nil,
        frame: nil
    )
    expect(empty.isDraft && !empty.isWhitespaceOnly, "empty selection stays a draft")
    let spaces = CapturePresentation.make(
        rawText: " \n\t",
        route: .direct,
        bundleIdentifier: nil,
        appName: nil,
        frame: nil
    )
    expect(spaces.isDraft && spaces.isWhitespaceOnly, "whitespace selection is flagged")

    let catalog = ResolvedStyleCatalog.defaultCatalog.insertingSyntaxFixFirst()
    expect(catalog.quickStyles.first?.id == PolishStyleID.syntaxFix, "syntax fix can lead the quick list")
    expect(catalog.orderedStyles.contains { $0.id == PolishStyleID.technical }, "polish styles stay available")
}
