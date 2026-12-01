import Foundation
import RefineCore
import RefineMacSystem
import RefineStorage

func userMessage(for error: Error) -> String {
    switch error {
    case let error as KeychainError:
        if let status = error.status {
            return "钥匙串操作失败（状态码 \(status)）。密钥没有写入其他位置。"
        }
        return "钥匙串里的数据无法读取。密钥没有写入其他位置。"
    case let error as StorageError:
        switch error {
        case .forbiddenLocation:
            return "数据库路径位于不允许同步的目录，已停止打开。"
        case .walRequired(let mode):
            return "数据库没有进入 WAL 模式（当前为 \(mode)）。"
        }
    case let error as LLMError:
        switch error {
        case .http(let status, _):
            return "模型请求失败（HTTP \(status)）。"
        case .refused:
            return "模型拒绝了这次请求。"
        case .schemaRejected:
            return "结构化输出被服务端拒绝。"
        case .structuredOutputUnsupported:
            return "当前端点或模型不支持所需的结构化输出模式。"
        case .invalidURL, .invalidResponse, .emptyContent:
            return "模型响应无法使用。"
        }
    case let error as URLError where error.code == .notConnectedToInternet:
        return "网络未连接。请检查网络后再试。"
    case is CancellationError:
        return ""
    default:
        return "出了点问题。请再试一次。"
    }
}

/// Card-level text for a failed polish stream. Never includes request or response bodies.
func failureMessage(_ failure: PolishFailure) -> String {
    switch failure {
    case .authRejected:
        return "密钥被拒绝。请在设置里检查这家提供商的密钥。"
    case .timedOut, .network:
        return "联系不上提供商。请检查网络后重试。"
    case .rateLimited:
        return "提供商正在限流，稍后重试。"
    case .quotaExhausted:
        return "这家提供商的额度不足。"
    case .serverError:
        return "提供商服务异常，稍后重试。"
    case .provider:
        return "提供商返回了无法使用的结果。可以换一档，或到设置里检查这家提供商。"
    case .emptyOrMalformed:
        return "无结果。"
    }
}

/// Text for a replacement that did not land. Every case is followed by the 「仅复制」 option in the UI.
func replacementMessage(_ failure: ReplacementFailure) -> String {
    switch failure {
    case .anchorMissing:
        return "找不到原来的选区了（可能已经重新获取）。可以改用「仅复制」。"
    case .appUnavailable:
        return "原应用已经关闭或无法切回前台。可以改用「仅复制」。"
    case .secureField:
        return "当前是密码框，不写入。可以改用「仅复制」。"
    case .selectionChanged:
        return "选区已经变化，没有替换。可以改用「仅复制」。"
    case .timedOut:
        return "原应用没有及时回应，已放弃替换。可以改用「仅复制」。"
    case .pasteFailed:
        return "粘贴没有发出，原文没有改动。可以改用「仅复制」。"
    case .accessibilityDenied:
        return "需要辅助功能权限才能替换。可以改用「仅复制」，或前往系统设置开启权限。"
    }
}
