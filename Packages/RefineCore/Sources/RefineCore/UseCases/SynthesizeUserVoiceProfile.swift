import Foundation

public enum VoiceSynthesisTriggerMode: Sendable, Equatable {
    case automatic
    case manual
}

public enum VoiceSynthesisSkipReason: Sendable, Equatable {
    case disabled
    case cooldownOrQuotaNotMet
    case unconfigured
    case insufficientSamples(current: Int, required: Int)
}

public enum VoiceSynthesisOutcome: Sendable, Equatable {
    case skipped(reason: VoiceSynthesisSkipReason)
    case updated(snapshot: VoiceProfileSnapshot, addedCount: Int, updatedCount: Int)
    case emptyTraitsPreserved(snapshot: VoiceProfileSnapshot, isLocalModel: Bool)
    case failed(message: String, snapshot: VoiceProfileSnapshot)
}

public struct VoiceSynthesisCredentials: Sendable {
    public var credentials: LLMCredentials
    public var isLocalLightweight: Bool

    public init(credentials: LLMCredentials, isLocalLightweight: Bool) {
        self.credentials = credentials
        self.isLocalLightweight = isLocalLightweight
    }
}

public struct SynthesizeUserVoiceProfile: Sendable {
    private let repository: any UserVoiceProfileRepository
    private let client: VoiceProfileSynthesizerClient
    private let triggerPolicy: VoiceProfileTriggerPolicy
    private let redactionEngine: RedactionEngine
    private let loadCredentials: @Sendable () -> VoiceSynthesisCredentials?
    private let now: @Sendable () -> Date

    public init(
        repository: any UserVoiceProfileRepository,
        client: VoiceProfileSynthesizerClient = VoiceProfileSynthesizerClient(),
        triggerPolicy: VoiceProfileTriggerPolicy = .defaultPolicy,
        redactionEngine: RedactionEngine = RedactionEngine(),
        loadCredentials: @escaping @Sendable () -> VoiceSynthesisCredentials?,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.repository = repository
        self.client = client
        self.triggerPolicy = triggerPolicy
        self.redactionEngine = redactionEngine
        self.loadCredentials = loadCredentials
        self.now = now
    }

    public func execute(
        mode: VoiceSynthesisTriggerMode,
        redactionPreferences: RedactionPreferences,
        customRules: CompiledCustomRules = .empty
    ) async -> VoiceSynthesisOutcome {
        let currentDate = now()
        let currentISO = Timestamp.string(for: currentDate)

        let snapshot: VoiceProfileSnapshot
        do {
            snapshot = try await repository.loadSnapshot(now: currentISO)
        } catch {
            let fallback = VoiceProfileSnapshot(
                profile: UserVoiceProfile.makeDefault(now: currentISO),
                traits: []
            )
            return .failed(message: "无法读取个人表达画像数据。", snapshot: fallback)
        }

        if mode == .automatic {
            guard snapshot.profile.isEnabled else {
                return .skipped(reason: .disabled)
            }
            guard triggerPolicy.shouldAutoTrigger(snapshot: snapshot, now: currentDate) else {
                return .skipped(reason: .cooldownOrQuotaNotMet)
            }
        }

        guard let resolved = loadCredentials() else {
            if mode == .automatic {
                return .skipped(reason: .unconfigured)
            }
            return .failed(message: "尚未配置可用的大模型连接，请先前往「常规与模型」完成配置与连通性测试。", snapshot: snapshot)
        }

        let rawBundle: VoiceSynthesisSampleBundle
        do {
            rawBundle = try await repository.adoptedSynthesisSamples(limit: triggerPolicy.maxSampleRecords)
        } catch {
            return .failed(message: "读取已采纳润色样本失败，已保留当前画像。", snapshot: snapshot)
        }

        if rawBundle.samples.count < triggerPolicy.minManualSampleRecords {
            return .skipped(
                reason: .insufficientSamples(
                    current: rawBundle.samples.count,
                    required: triggerPolicy.minManualSampleRecords
                )
            )
        }

        let redactedBundle = redactBundle(
            rawBundle,
            preferences: redactionPreferences,
            customRules: customRules
        )
        // Repository already excludes error-category samples; synthesis consumes only that filtered bundle.
        let validationPolicy: VoiceProfileValidationPolicy = resolved.isLocalLightweight
            ? .localLightweight
            : .standard

        do {
            let output = try await client.synthesize(
                bundle: redactedBundle,
                existingTraits: snapshot.traits,
                credentials: resolved.credentials,
                policy: validationPolicy
            )
            if output.traits.isEmpty {
                return .emptyTraitsPreserved(
                    snapshot: snapshot,
                    isLocalModel: resolved.isLocalLightweight
                )
            }

            let merged = VoiceProfileMerger.merge(
                existingProfile: snapshot.profile,
                existingTraits: snapshot.traits,
                suppressedTraitKeys: snapshot.suppressedTraitKeys,
                candidates: output.traits,
                policy: validationPolicy,
                totalAdoptedCount: rawBundle.totalAdoptedCount,
                provider: resolved.credentials.provider.rawValue,
                model: resolved.credentials.model,
                now: currentISO
            )

            let saved = try await repository.saveSynthesisResult(
                profile: merged.profile,
                traits: merged.traitsToPersist,
                at: currentISO
            )
            return .updated(
                snapshot: saved,
                addedCount: merged.addedCount,
                updatedCount: merged.updatedCount
            )
        } catch let error as VoiceProfileValidationError where error == .emptyAfterFilter {
            return .emptyTraitsPreserved(
                snapshot: snapshot,
                isLocalModel: resolved.isLocalLightweight
            )
        } catch {
            if PolishFailure.isCancellation(error) || Task.isCancelled {
                return .failed(message: "已取消刷新，原有画像保持不变。", snapshot: snapshot)
            }
            return .failed(
                message: Self.failureMessage(for: error),
                snapshot: snapshot
            )
        }
    }

    private func redactBundle(
        _ bundle: VoiceSynthesisSampleBundle,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules
    ) -> VoiceSynthesisSampleBundle {
        let scrubbedSamples = bundle.samples.map { sample in
            AdoptedPolishSample(
                recordID: sample.recordID,
                polishedText: scrubText(sample.polishedText, preferences: preferences, customRules: customRules),
                adoptedAt: sample.adoptedAt
            )
        }
        let scrubbedKnowledge = bundle.positiveKnowledge.map { note in
            VoicePositiveKnowledgeSample(
                kind: note.kind,
                title: scrubText(note.title, preferences: preferences, customRules: customRules),
                preferredText: scrubText(note.preferredText, preferences: preferences, customRules: customRules),
                rationale: note.rationale.map { scrubText($0, preferences: preferences, customRules: customRules) },
                confidence: note.confidence
            )
        }
        return VoiceSynthesisSampleBundle(
            samples: scrubbedSamples,
            positiveKnowledge: scrubbedKnowledge,
            totalAdoptedCount: bundle.totalAdoptedCount
        )
    }

    private func scrubText(
        _ text: String,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules
    ) -> String {
        guard !text.isEmpty else { return text }
        var effective = preferences.isEnabled ? preferences : .default
        effective.isEnabled = true
        effective.emailMode = .redact
        effective.enableNetworkIdentifiers = true
        let redacted = redactionEngine.redact(text, preferences: effective, customRules: customRules).redactedText
        return redactionEngine.maskHighRiskForHistory(redacted, customRules: customRules)
    }

    private static func failureMessage(for error: Error) -> String {
        switch error {
        case let llmError as LLMError:
            switch llmError {
            case .http(let status, _):
                return "画像更新请求失败（HTTP \(status)），已保留原有画像。"
            case .refused:
                return "模型拒绝了画像分析请求，已保留原有画像。"
            case .schemaRejected, .structuredOutputUnsupported:
                return "当前模型不支持所需的画像结构化输出格式，已保留原有画像。"
            case .invalidURL, .invalidResponse, .emptyContent:
                return "画像合成响应无法解析，已保留原有画像。"
            }
        case let validationError as VoiceProfileValidationError:
            switch validationError {
            case .invalidJSON, .schemaVersion:
                return "画像合成返回结构异常，已保留原有画像。"
            case .emptyAfterFilter:
                return "未提炼出满足防错与置信度门槛的特征，已保留原有画像。"
            }
        case let urlError as URLError where urlError.code == .notConnectedToInternet:
            return "网络未连接，无法更新画像；原有画像保持不变。"
        default:
            return "画像更新失败，已保留原有画像，请稍后重试。"
        }
    }
}
