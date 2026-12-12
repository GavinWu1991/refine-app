import Foundation
import RefineCore

func runInstantTranslationChecks() {
    // 1. TranslationInputClassifier: kind & direction & oversized threshold
    expect(TranslationInputClassifier.classifyKind("serendipity") == .wordOrPhrase, "single English word")
    expect(TranslationInputClassifier.classifyKind("take it for granted") == .wordOrPhrase, "4-word English phrase")
    expect(TranslationInputClassifier.classifyKind("We should ship this feature today.") == .sentenceOrParagraph, "terminal punctuation is sentence")
    expect(TranslationInputClassifier.classifyKind("first line\nsecond line") == .sentenceOrParagraph, "multiline is paragraph")
    expect(TranslationInputClassifier.classifyKind("一石二鸟") == .wordOrPhrase, "4-char CJK idiom is wordOrPhrase")
    expect(TranslationInputClassifier.classifyKind("这是一个很长的中文句子") == .sentenceOrParagraph, "long CJK text is sentenceOrParagraph")

    expect(TranslationInputClassifier.detectDirection("deployment pipeline") == .toChinese, "English detects toChinese")
    expect(TranslationInputClassifier.detectDirection("部署流水线") == .toEnglish, "Chinese detects toEnglish")
    expect(TranslationInputClassifier.detectDirection("部署 API 网关") == .toEnglish, "majority CJK detects toEnglish")
    expect(TranslationInputClassifier.detectDirection("deploy the 服务") == .toChinese, "majority Latin detects toChinese")

    let exactly2000 = String(repeating: "a", count: 2_000)
    let over2000 = String(repeating: "a", count: 2_001)
    expect(!TranslationInputClassifier.isOversized(exactly2000), "2000 chars is not oversized")
    expect(TranslationInputClassifier.isOversized(over2000), "2001 chars is oversized")

    // 2. TranslationStreamParser: incremental sectioned streaming
    var parser = TranslationStreamParser()
    parser.append("[SECTION:MEANING]\n")
    parser.append("v. 部署；展开\n")
    parser.append("[SECTION:")
    parser.append("ITEMS]\n")
    parser.append("- deploy to production :: 部署到生产环境 :: We will deploy to production tonight.\n")
    parser.append("- blue-green deployment :: 蓝绿部署\n")
    let structured = parser.finish()
    expect(!structured.usedUnstructuredFallback, "sectioned output should not use fallback")
    expect(structured.meaningText == "v. 部署；展开", "meaning text parsed cleanly")
    expect(structured.items.count == 2, "two expression items parsed")
    expect(structured.items[0].expression == "deploy to production", "item 0 expression")
    expect(structured.items[0].explanation == "部署到生产环境", "item 0 explanation")
    expect(structured.items[0].example == "We will deploy to production tonight.", "item 0 example")
    expect(structured.items[1].expression == "blue-green deployment", "item 1 expression")
    expect(structured.items[1].explanation == "蓝绿部署", "item 1 explanation")
    expect(structured.items[1].example == nil, "item 1 optional example")

    // 3. TranslationStreamParser: unstructured fallback
    var fallbackParser = TranslationStreamParser()
    fallbackParser.append("这是一段没有分段标记的自然翻译。")
    let fallback = fallbackParser.finish()
    expect(fallback.usedUnstructuredFallback, "unstructured output triggers fallback")
    expect(fallback.meaningText == "这是一段没有分段标记的自然翻译。", "fallback keeps raw meaning")
    expect(fallback.items.isEmpty, "fallback has empty items")

    // 4. TranslationPrompts
    let composed = TranslationPrompts.compose(
        text: "rollout",
        kind: .wordOrPhrase,
        direction: .toChinese,
        sourceAppName: "Slack"
    )
    expect(composed.systemPrompt.contains("[SECTION:MEANING]"), "prompt requires meaning section")
    expect(composed.systemPrompt.contains("[SECTION:ITEMS]"), "prompt requires items section")
    expect(composed.systemPrompt.contains("Slack"), "prompt includes source app context")
    expect(composed.userMessage.contains("rollout"), "user message contains source text")

    // 5. ProviderSelection.resolveTranslation
    let openAIState = ProviderState(
        provider: .openai,
        hasKey: true,
        hasModelName: true,
        status: .accepted,
        checkedAt: "2026-12-12T10:00:00Z"
    )
    let anthropicDisabled = ProviderState(
        provider: .anthropic,
        hasKey: false,
        hasModelName: true,
        status: .notChecked,
        checkedAt: nil
    )
    let fastTarget = ResolvedRouteTarget(providerID: .openai, modelOverride: nil)

    let followPolicy = ModelRoutingPolicy(translationRoute: .followFast)
    expect(
        ProviderSelection.resolveTranslation(policy: followPolicy, fastTarget: fastTarget, states: [openAIState])
            == .ready(fastTarget),
        "followFast inherits fast target"
    )
    expect(
        ProviderSelection.resolveTranslation(policy: followPolicy, fastTarget: nil, states: [openAIState])
            == .noProvider,
        "followFast without fastTarget returns noProvider"
    )

    let customReadyPolicy = ModelRoutingPolicy(
        translationRoute: .custom(providerID: .openai, model: "gpt-4.1-mini")
    )
    expect(
        ProviderSelection.resolveTranslation(policy: customReadyPolicy, fastTarget: fastTarget, states: [openAIState])
            == .ready(ResolvedRouteTarget(providerID: .openai, modelOverride: "gpt-4.1-mini")),
        "custom usable provider resolves to custom target"
    )

    let customUnavailablePolicy = ModelRoutingPolicy(
        translationRoute: .custom(providerID: .anthropic, model: "claude-3-5-haiku-latest")
    )
    expect(
        ProviderSelection.resolveTranslation(
            policy: customUnavailablePolicy,
            fastTarget: fastTarget,
            states: [openAIState, anthropicDisabled]
        ) == .unavailable,
        "custom unusable provider returns unavailable without falling back"
    )
}
