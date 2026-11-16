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
        case .truncated:
            return "模型输出被截断。"
        case .schemaRejected:
            return "结构化输出被服务端拒绝。"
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
