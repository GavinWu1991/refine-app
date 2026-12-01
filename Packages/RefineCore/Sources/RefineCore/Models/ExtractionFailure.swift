import Foundation

public enum ExtractionFailure: String, Sendable, Equatable, CaseIterable {
    case unreachable
    case rejected
    case unreadable
    case refused
    case unconfigured
    case interrupted
    case unsupportedStructuredOutput = "unsupported_structured_output"

    public static func classify(_ error: Error) -> ExtractionFailure {
        if let llmError = error as? LLMError {
            switch llmError {
            case .refused:
                return .refused
            case .structuredOutputUnsupported:
                return .unsupportedStructuredOutput
            case .schemaRejected, .invalidResponse, .emptyContent, .invalidURL:
                return .unreadable
            case .http(let status, _):
                switch status {
                case 401, 402, 403, 429:
                    return .rejected
                case 500...599:
                    return .unreachable
                default:
                    return .unreadable
                }
            }
        }
        if error is SlowLoopValidationError {
            return .unreadable
        }
        if error is URLError {
            return .unreachable
        }
        return .unreadable
    }
}
