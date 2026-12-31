import Foundation

public enum PanelErrorRecoveryKind: String, Equatable, Sendable {
    case networkOrTimeout
    case rateLimitOrQuota
    case authOrMissingConfig
    case selectionDrift
}

public enum PanelRecoveryTone: String, Equatable, Sendable {
    case warning
    case negative
}

public struct FallbackModelTarget: Equatable, Sendable {
    public let providerID: String
    public let displayName: String

    public init(providerID: String, displayName: String) {
        self.providerID = providerID
        self.displayName = displayName
    }
}

public enum PanelRecoveryAction: Equatable, Sendable {
    case retryCurrentStyle
    case switchToFallbackModel(providerID: String, displayName: String)
    case openModelSettings
    case copyResultOnly
}

public struct PanelErrorRecovery: Equatable, Sendable {
    public let kind: PanelErrorRecoveryKind
    public let tone: PanelRecoveryTone
    public let message: String
    public let actionTitle: String
    public let action: PanelRecoveryAction

    public init(
        kind: PanelErrorRecoveryKind,
        tone: PanelRecoveryTone,
        message: String,
        actionTitle: String,
        action: PanelRecoveryAction
    ) {
        self.kind = kind
        self.tone = tone
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }
}

public enum PanelErrorRecoveryResolver {
    public static func resolveNoProvider() -> PanelErrorRecovery {
        PanelErrorRecovery(
            kind: .authOrMissingConfig,
            tone: .warning,
            message: "尚未配置可用的大模型密钥或本地模型。",
            actionTitle: "打开模型设置",
            action: .openModelSettings
        )
    }

    public static func resolve(
        polishFailure: PolishFailure,
        fallbackTarget: FallbackModelTarget?
    ) -> PanelErrorRecovery {
        switch polishFailure {
        case .timedOut, .network, .serverError:
            return PanelErrorRecovery(
                kind: .networkOrTimeout,
                tone: .warning,
                message: polishFailure == .serverError
                    ? "模型服务暂时异常，可直接重试当前档。"
                    : "网络连接超时或不可达，请检查网络后重试。",
                actionTitle: "重试当前档",
                action: .retryCurrentStyle
            )

        case .rateLimited, .quotaExhausted:
            let baseMessage = polishFailure == .rateLimited
                ? "当前模型请求触发限流。"
                : "当前模型额度已用尽。"
            if let fallbackTarget {
                return PanelErrorRecovery(
                    kind: .rateLimitOrQuota,
                    tone: .warning,
                    message: "\(baseMessage)可切换至 \(fallbackTarget.displayName) 继续。",
                    actionTitle: "切换备用/本地模型",
                    action: .switchToFallbackModel(
                        providerID: fallbackTarget.providerID,
                        displayName: fallbackTarget.displayName
                    )
                )
            }
            return PanelErrorRecovery(
                kind: .rateLimitOrQuota,
                tone: .warning,
                message: "\(baseMessage)可在模型设置中添加备用或本地模型。",
                actionTitle: "打开模型设置",
                action: .openModelSettings
            )

        case .authRejected:
            return PanelErrorRecovery(
                kind: .authOrMissingConfig,
                tone: .negative,
                message: "模型密钥鉴权失败，请检查密钥是否有效。",
                actionTitle: "打开模型设置",
                action: .openModelSettings
            )

        case .provider, .emptyOrMalformed:
            return PanelErrorRecovery(
                kind: .networkOrTimeout,
                tone: .warning,
                message: "模型未能返回有效结果，可重试当前档。",
                actionTitle: "重试当前档",
                action: .retryCurrentStyle
            )
        }
    }

    public static func resolveReplacementFailure(_ failure: ReplacementFailure) -> PanelErrorRecovery {
        let message: String
        switch failure {
        case .anchorMissing, .selectionChanged:
            message = "原选区已变化或失效，未能原位替换。已保留结果，可一键复制。"
        case .appUnavailable:
            message = "原应用已关闭或无法切回前台。已保留结果，可一键复制。"
        case .secureField:
            message = "当前位于密码输入框，已禁止自动写入。可一键复制结果。"
        case .timedOut, .pasteFailed:
            message = "原应用未能及时响应写回。已保留结果，可一键复制。"
        case .accessibilityDenied:
            message = "缺少辅助功能权限，未能原位替换。可先复制结果。"
        }
        return PanelErrorRecovery(
            kind: .selectionDrift,
            tone: .warning,
            message: message,
            actionTitle: "仅复制结果",
            action: .copyResultOnly
        )
    }
}
