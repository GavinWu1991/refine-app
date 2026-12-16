import Foundation
import RefineCore

func runOnboardingWizardChecks() {
    checkLaunchDecisionTruthTable()
    checkAPIKeyProviderDetectorPrefixes()
}

private func checkLaunchDecisionTruthTable() {
    // 1. Fresh launch: neither granted nor configured
    let fresh = OnboardingWizardPolicy.evaluateLaunch(
        OnboardingReadiness(accessibilityGranted: false, modelConfigured: false, completedPreviously: false)
    )
    expect(fresh == OnboardingLaunchDecision(shouldAutoPresent: true, initialStep: .accessibility, shouldMarkCompletedSilently: false), "fresh launch opens at accessibility")

    // 2. Partial complete: accessibility granted, model missing
    let needModel = OnboardingWizardPolicy.evaluateLaunch(
        OnboardingReadiness(accessibilityGranted: true, modelConfigured: false, completedPreviously: false)
    )
    expect(needModel == OnboardingLaunchDecision(shouldAutoPresent: true, initialStep: .modelSetup, shouldMarkCompletedSilently: false), "granted without model jumps to modelSetup")

    // 3. Existing user lost accessibility permission after reinstall/re-sign
    let lostPerm = OnboardingWizardPolicy.evaluateLaunch(
        OnboardingReadiness(accessibilityGranted: false, modelConfigured: true, completedPreviously: true)
    )
    expect(lostPerm == OnboardingLaunchDecision(shouldAutoPresent: true, initialStep: .accessibility, shouldMarkCompletedSilently: false), "lost permission jumps to accessibility")

    // 4. Upgraded existing user with both ready, never ran wizard before
    let upgradedReady = OnboardingWizardPolicy.evaluateLaunch(
        OnboardingReadiness(accessibilityGranted: true, modelConfigured: true, completedPreviously: false)
    )
    expect(upgradedReady == OnboardingLaunchDecision(shouldAutoPresent: false, initialStep: .ready, shouldMarkCompletedSilently: true), "upgraded ready user marks completed silently")

    // 5. Completed user with both ready
    let completed = OnboardingWizardPolicy.evaluateLaunch(
        OnboardingReadiness(accessibilityGranted: true, modelConfigured: true, completedPreviously: true)
    )
    expect(completed == OnboardingLaunchDecision(shouldAutoPresent: false, initialStep: .ready, shouldMarkCompletedSilently: false), "completed user does not auto-present")
}

private func checkAPIKeyProviderDetectorPrefixes() {
    expect(APIKeyProviderDetector.detect(from: "   \n ") == nil, "empty input returns nil")
    expect(APIKeyProviderDetector.detect(from: " \"sk-ant-api03-abc\" ") == .matched(.anthropic), "strips quotes & whitespace for anthropic")
    expect(APIKeyProviderDetector.detect(from: "'sk-or-v1-xyz'") == .matched(.openrouter), "openrouter matched")
    expect(APIKeyProviderDetector.detect(from: "sk-proj-123") == .matched(.openai), "openai proj matched")
    expect(APIKeyProviderDetector.detect(from: "sk-svcacct-123") == .matched(.openai), "openai svcacct matched")
    expect(APIKeyProviderDetector.detect(from: "sk-admin-123") == .matched(.openai), "openai admin matched")
    expect(APIKeyProviderDetector.detect(from: "gsk_abcdef") == .matched(.groq), "groq matched")
    expect(APIKeyProviderDetector.detect(from: "AIzaSyTestKey123") == .matched(.gemini), "gemini matched")
    expect(APIKeyProviderDetector.detect(from: "xai-test123") == .matched(.xai), "xai matched")
    expect(APIKeyProviderDetector.detect(from: "0123456789abcdef0123456789abcdef.secretPart") == .matched(.bigmodel), "bigmodel 32-hex.secret matched")
    expect(APIKeyProviderDetector.detect(from: "sk-generic-123") == .ambiguous([.openai, .deepseek, .kimi, .siliconflow, .dashscope]), "generic sk- is ambiguous")
    expect(APIKeyProviderDetector.detect(from: "custom-token-abc") == .unknown, "unknown prefix returns .unknown")
}
