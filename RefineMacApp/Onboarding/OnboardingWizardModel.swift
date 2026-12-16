import AppKit
import Foundation
import RefineCore
import RefineMacSystem

@MainActor
@Observable
final class OnboardingWizardModel {
    static let completedDefaultsKey = "refine.onboarding.completed.v1"

    var currentStep: OnboardingStep
    var accessibilityGranted: Bool
    var rawToken = "" {
        didSet {
            guard rawToken != oldValue else { return }
            handleTokenChanged()
        }
    }
    private(set) var detectionResult: APIKeyDetectionResult?
    var selectedProvider: ProviderPresetID?
    var selectedModel = ""
    private(set) var isVerifying = false
    private(set) var verificationError: String?
    private(set) var canSkipVerification = false
    private(set) var latencyMs: Int?
    private(set) var modelConfigured: Bool
    var quickTryInput = "Please help to check this email ASAP, thanks."
    private(set) var quickTryResult: String?

    private let keys: any APIKeyStore
    private let preferences: UserDefaultsProviderPreferences
    nonisolated(unsafe) private let defaults: UserDefaults
    private let probe: ConnectivityProbe
    private let accessibilityChecker: @Sendable () -> Bool
    private let requestAccessibilityAction: @MainActor () -> Void
    private let onOpenAdvancedSettings: @MainActor () -> Void
    private let onCredentialsSaved: @MainActor () -> Void
    private let onCompleted: @MainActor () -> Void
    private let onDismiss: @MainActor () -> Void

    private var pollingTask: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?

    init(
        initialStep: OnboardingStep = .accessibility,
        keys: any APIKeyStore,
        preferences: UserDefaultsProviderPreferences,
        defaults: UserDefaults = .standard,
        probe: ConnectivityProbe = ConnectivityProbe(),
        accessibilityChecker: @escaping @Sendable () -> Bool = { AccessibilityPermission.isTrusted() },
        requestAccessibilityAction: @escaping @MainActor () -> Void = { AccessibilityPermission.request() },
        onOpenAdvancedSettings: @escaping @MainActor () -> Void = {},
        onCredentialsSaved: @escaping @MainActor () -> Void = {},
        onCompleted: @escaping @MainActor () -> Void = {},
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        self.keys = keys
        self.preferences = preferences
        self.defaults = defaults
        self.probe = probe
        self.accessibilityChecker = accessibilityChecker
        self.requestAccessibilityAction = requestAccessibilityAction
        self.onOpenAdvancedSettings = onOpenAdvancedSettings
        self.onCredentialsSaved = onCredentialsSaved
        self.onCompleted = onCompleted
        self.onDismiss = onDismiss

        let granted = accessibilityChecker()
        self.accessibilityGranted = granted
        let states = LiveProviderSnapshot(keys: keys, preferences: preferences).providerStates()
        let policy = preferences.routingPolicy()
        self.modelConfigured = ProviderSelection.resolveFast(policy: policy, states: states) != nil
        self.currentStep = initialStep

        if let fast = ProviderSelection.resolveFast(policy: policy, states: states) {
            self.selectedProvider = fast.providerID
            self.selectedModel = fast.modelOverride ?? preferences.model(for: fast.providerID)
        }
    }

    func startPollingAccessibility() {
        stopPollingAccessibility()
        refreshAccessibility()
        guard !accessibilityGranted else { return }

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAccessibility()
            }
        }

        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { break }
                self.refreshAccessibility()
                if self.accessibilityGranted || self.currentStep != .accessibility {
                    break
                }
            }
        }
    }

    func stopPollingAccessibility() {
        pollingTask?.cancel()
        pollingTask = nil
        if let observer = activationObserver {
            NotificationCenter.default.removeObserver(observer)
            activationObserver = nil
        }
    }

    func refreshAccessibility() {
        let trusted = accessibilityChecker()
        if trusted != accessibilityGranted {
            accessibilityGranted = trusted
        }
        if trusted {
            stopPollingAccessibility()
        }
    }

    func requestAccessibility() {
        requestAccessibilityAction()
        startPollingAccessibility()
    }

    func advanceFromAccessibility() {
        refreshAccessibility()
        currentStep = modelConfigured ? .ready : .modelSetup
    }

    func selectProvider(_ providerID: ProviderPresetID) {
        selectedProvider = providerID
        let savedModel = preferences.model(for: providerID).trimmingCharacters(in: .whitespacesAndNewlines)
        selectedModel = savedModel.isEmpty ? providerID.defaultModel : savedModel
        verificationError = nil
        canSkipVerification = false
    }

    func verifyAndSave() async {
        verificationError = nil
        canSkipVerification = false
        guard let providerID = selectedProvider else {
            verificationError = "请先选择要使用的模型平台。"
            return
        }
        let cleanedToken = cleanToken(rawToken)
        let requiresKey = ProviderCatalog.preset(for: providerID)?.requiresAPIKeyByDefault ?? true
        if requiresKey && cleanedToken.isEmpty {
            verificationError = "请先粘贴有效的 API Token，或选择下方「使用本机 Ollama」。"
            return
        }
        let modelID = resolvedModelID(for: providerID)
        guard !modelID.isEmpty else {
            verificationError = "请先填写或选择一个模型 ID。"
            return
        }

        isVerifying = true
        defer { isVerifying = false }

        do {
            if !cleanedToken.isEmpty {
                try keys.save(key: cleanedToken, provider: providerID)
            }
        } catch {
            verificationError = formatKeychainError(error)
            return
        }

        let baseURLString = preferences.baseURL(for: providerID)
        guard let baseURL = EndpointPolicy.validateURL(baseURLString) else {
            verificationError = "接口地址无效，请前往高级设置检查。"
            return
        }

        preferences.save(baseURL: baseURLString, model: modelID, provider: providerID)
        preferences.savePreferredProvider(providerID)

        let creds = LLMCredentials(
            provider: providerID,
            apiKey: cleanedToken,
            baseURL: baseURL,
            model: modelID
        )
        let result = await probe.testConnection(creds)
        preferences.saveConnectivity(result.status, at: Timestamp.string(), provider: providerID)

        if result.status == .accepted {
            latencyMs = result.latencyMs
            modelConfigured = true
            rawToken = ""
            onCredentialsSaved()
            currentStep = .ready
        } else {
            if result.failureKind == .authRejected {
                verificationError = result.errorMessage ?? "API Key 鉴权失败，请检查密钥是否有效或余额充足。"
                canSkipVerification = false
            } else {
                verificationError = result.errorMessage ?? "网络连接超时或服务暂不可达。"
                canSkipVerification = true
            }
        }
    }

    func skipVerificationAndSave() {
        verificationError = nil
        guard let providerID = selectedProvider else {
            verificationError = "请先选择要使用的模型平台。"
            return
        }
        let cleanedToken = cleanToken(rawToken)
        let requiresKey = ProviderCatalog.preset(for: providerID)?.requiresAPIKeyByDefault ?? true
        if requiresKey && cleanedToken.isEmpty {
            verificationError = "请先粘贴 API Token。"
            return
        }
        let modelID = resolvedModelID(for: providerID)
        do {
            if !cleanedToken.isEmpty {
                try keys.save(key: cleanedToken, provider: providerID)
            }
        } catch {
            verificationError = formatKeychainError(error)
            return
        }

        preferences.save(baseURL: preferences.baseURL(for: providerID), model: modelID, provider: providerID)
        preferences.savePreferredProvider(providerID)
        preferences.saveConnectivity(.accepted, at: Timestamp.string(), provider: providerID)
        modelConfigured = true
        rawToken = ""
        canSkipVerification = false
        onCredentialsSaved()
        currentStep = .ready
    }

    func useLocalOllama() {
        verificationError = nil
        canSkipVerification = false
        let modelID = ProviderPresetID.ollama.defaultModel
        preferences.save(
            baseURL: ProviderPresetID.ollama.defaultBaseURL.absoluteString,
            model: modelID,
            provider: .ollama
        )
        preferences.savePreferredProvider(.ollama)
        preferences.saveConnectivity(.accepted, at: Timestamp.string(), provider: .ollama)
        selectedProvider = .ollama
        selectedModel = modelID
        modelConfigured = true
        rawToken = ""
        onCredentialsSaved()
        currentStep = .ready
    }

    func runQuickTrySample() {
        let trimmed = quickTryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.lowercased().contains("help to check") {
            quickTryResult = "Could you please take a look at this email when you have a moment? Thanks!"
        } else {
            quickTryResult = trimmed
        }
    }

    func completeAndDismiss() {
        rawToken = ""
        stopPollingAccessibility()
        refreshAccessibility()
        if accessibilityGranted && modelConfigured {
            defaults.set(true, forKey: Self.completedDefaultsKey)
        }
        onCompleted()
        onDismiss()
    }

    func dismissForLater() {
        rawToken = ""
        stopPollingAccessibility()
        onDismiss()
    }

    func openAdvancedSettings() {
        rawToken = ""
        stopPollingAccessibility()
        onDismiss()
        onOpenAdvancedSettings()
    }

    private func handleTokenChanged() {
        verificationError = nil
        canSkipVerification = false
        let detected = APIKeyProviderDetector.detect(from: rawToken)
        detectionResult = detected
        switch detected {
        case .matched(let id):
            selectedProvider = id
            let saved = preferences.model(for: id).trimmingCharacters(in: .whitespacesAndNewlines)
            selectedModel = saved.isEmpty ? id.defaultModel : saved
        case .ambiguous(let candidates):
            if let current = selectedProvider, !candidates.contains(current) {
                selectedProvider = nil
                selectedModel = ""
            }
        case .unknown, .none:
            break
        }
    }

    private func resolvedModelID(for providerID: ProviderPresetID) -> String {
        let trimmed = selectedModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let saved = preferences.model(for: providerID).trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.isEmpty ? providerID.defaultModel : saved
    }

    private func cleanToken(_ value: String) -> String {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2,
           (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'"))
        {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private func formatKeychainError(_ error: Error) -> String {
        if let kc = error as? KeychainError, let status = kc.status {
            return "写入系统登录钥匙串失败（状态码 \(status)），未保存任何明文。"
        }
        return "写入系统登录钥匙串失败：\(error.localizedDescription)"
    }
}
