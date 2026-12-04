import Foundation
import RefineCore

func runSmartModelRoutingChecks() {
    expect(APIKeyProviderDetector.detect(from: "   \n") == nil, "blank key has no detection")
    expect(APIKeyProviderDetector.detect(from: "sk-ant-secret") == .matched(.anthropic), "anthropic prefix")
    expect(APIKeyProviderDetector.detect(from: "sk-or-v1-secret") == .matched(.openrouter), "openrouter prefix")
    expect(APIKeyProviderDetector.detect(from: "sk-proj-secret") == .matched(.openai), "openai project prefix")
    expect(APIKeyProviderDetector.detect(from: "sk-svcacct-secret") == .matched(.openai), "openai service prefix")
    expect(APIKeyProviderDetector.detect(from: "sk-admin-secret") == .matched(.openai), "openai admin prefix")
    expect(APIKeyProviderDetector.detect(from: "gsk_secret") == .matched(.groq), "groq prefix")
    expect(APIKeyProviderDetector.detect(from: "  sk-ant-secret\n") == .matched(.anthropic), "trimmed anthropic prefix")

    let incomplete = APIKeyProviderDetector.detect(from: "sk-ant")
    expect(incomplete == .ambiguous([.openai, .deepseek, .kimi, .siliconflow, .dashscope]), "incomplete anthropic prefix stays shared")

    let shared = APIKeyProviderDetector.detect(from: "sk-shared")
    expect(shared == .ambiguous([.openai, .deepseek, .kimi, .siliconflow, .dashscope]), "shared sk- candidates")
    if case .ambiguous(let ids) = shared {
        expect(!ids.contains(.anthropic) && !ids.contains(.bigmodel), "shared list excludes unique and non-sk providers")
        expect(String(describing: ids).contains("sk-shared") == false, "candidate result omits the key")
    }

    expect(APIKeyProviderDetector.detect(from: "Bearer sk-ant-test") == .unknown, "bearer wrapper is unknown")
    expect(APIKeyProviderDetector.detect(from: "SK-ANT-secret") == .unknown, "prefix match is case sensitive")
    expect(String(describing: APIKeyProviderDetector.detect(from: "sk-ant-SUPERSECRET") ?? .unknown).contains("SUPERSECRET") == false, "matched result omits the key")

    let anthropic = ProviderCatalog.preset(for: .anthropic)
    expect(anthropic?.polishRecommendationID == "claude-haiku-4-5", "anthropic polish recommendation")
    expect(anthropic?.extractionRecommendationID == "claude-sonnet-4-5", "anthropic extraction recommendation")
    expect(anthropic?.defaultModel == "claude-sonnet-4-5", "default model stays the first catalog entry")
    let deepseek = ProviderCatalog.preset(for: .deepseek)
    expect(deepseek?.polishRecommendationID == "deepseek-chat", "deepseek polish recommendation")
    expect(deepseek?.extractionRecommendationID == "deepseek-chat", "deepseek extraction recommendation")
    expect(ProviderCatalog.preset(for: .customOpenAI)?.polishRecommendationID == nil, "empty catalog has no polish recommendation")

    let factory = ModelRoutingPolicy(
        isHybridEnabled: false,
        fastProviderID: .openai,
        fastModelOverride: nil,
        slowLoopRoute: .followFastLoop,
        syntaxFixRoute: .followFast
    )
    let factoryProjection = TaskRouteProjection(policy: factory)
    expect(factoryProjection.extraction == .followPolish, "hybrid off projects extraction as follow polish")
    expect(factoryProjection.syntaxFix == .followPolish, "syntax fix follow stays follow polish")
    expect(factoryProjection.polish == .useSavedModel, "no polish override projects saved model")
    let factoryWritten = factoryProjection.policy(basedOn: factory)
    expect(factoryWritten.isHybridEnabled == false, "hybrid off stays off")
    expect(factoryWritten.fastModelOverride == nil, "projection does not invent a polish override")
    expect(factoryWritten == factory, "factory policy round-trips")

    var recommendation = factoryProjection
    recommendation.polish = .followRecommendation
    recommendation.extraction = .followRecommendation
    let recommendationWritten = recommendation.policy(basedOn: factory)
    expect(recommendationWritten.fastModelOverride == nil, "follow recommendation does not invent a polish model")
    expect(recommendationWritten.slowLoopRoute == .followFastLoop, "unresolved extraction recommendation follows polish")
    expect(recommendationWritten.isHybridEnabled == false, "unresolved recommendation does not enable hybrid")

    let disabled = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .openai,
        slowLoopRoute: .disabled,
        syntaxFixRoute: .followFast
    )
    expect(TaskRouteProjection(policy: disabled).policy(basedOn: disabled) == disabled, "disabled extraction round-trips")

    let slowCustom = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .openai,
        slowLoopRoute: .custom(providerID: .deepseek, model: "deepseek-chat"),
        syntaxFixRoute: .followFast
    )
    expect(TaskRouteProjection(policy: slowCustom).policy(basedOn: slowCustom) == slowCustom, "custom extraction round-trips")

    let polishOverride = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .openai,
        fastModelOverride: "gpt-4o-mini",
        slowLoopRoute: .followFastLoop,
        syntaxFixRoute: .followFast
    )
    expect(TaskRouteProjection(policy: polishOverride).policy(basedOn: polishOverride) == polishOverride, "polish override round-trips")

    let syntaxCustom = ModelRoutingPolicy(
        isHybridEnabled: false,
        fastProviderID: .openai,
        slowLoopRoute: .followFastLoop,
        syntaxFixRoute: .custom(providerID: .groq, model: "llama-3.1-8b-instant")
    )
    expect(TaskRouteProjection(policy: syntaxCustom).policy(basedOn: syntaxCustom) == syntaxCustom, "syntax custom round-trips without hybrid")

    let openai = ProviderState(
        provider: .openai,
        hasKey: true,
        hasModelName: true,
        status: .accepted,
        checkedAt: "2026-12-04T00:00:00Z"
    )
    let groqDown = ProviderState(
        provider: .groq,
        hasKey: false,
        hasModelName: true,
        status: .notChecked,
        checkedAt: nil
    )
    let states = [openai, groqDown]
    let fastFallback = ProviderSelection.resolveFast(
        policy: ModelRoutingPolicy(isHybridEnabled: false, fastProviderID: .groq),
        states: states
    )
    expect(fastFallback?.providerID == .openai, "unusable polish provider falls back")
    let slowMissing = ProviderSelection.resolveSlow(
        policy: ModelRoutingPolicy(
            isHybridEnabled: true,
            fastProviderID: .openai,
            slowLoopRoute: .custom(providerID: .groq, model: "llama")
        ),
        fastTarget: ResolvedRouteTarget(providerID: .openai),
        states: states
    )
    expect(slowMissing == nil, "unusable extraction custom stays nil")
    let syntaxMissing = ProviderSelection.resolveSyntaxFix(
        policy: ModelRoutingPolicy(syntaxFixRoute: .custom(providerID: .groq, model: "llama")),
        states: states
    )
    expect(syntaxMissing == .unavailable, "unusable syntax custom stays unavailable")
}
