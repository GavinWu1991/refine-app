import Foundation

public enum LLMError: Error, Sendable, Equatable {
    case invalidURL
    case invalidResponse
    case http(status: Int, body: String)
    case refused
    case schemaRejected
    case structuredOutputUnsupported
    case emptyContent
}

public enum SSEEvent: Sendable, Equatable {
    case delta(String)
    case usage(LLMTokenUsage)
    case done
    case truncated
    case ignored
    case failure(String)
    case malformed
}

public enum OpenAISSE {
    public static func consume(_ line: String) -> SSEEvent {
        consumeAll(line).first ?? .ignored
    }

    /// Parses one line into zero or more events in order, so a frame carrying both a final delta and
    /// `finish_reason` does not drop its last token.
    static func consumeAll(_ line: String) -> [SSEEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return [] }
        if trimmed.hasPrefix("data:") {
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { return [.done] }
            return events(fromJSON: String(payload))
        }
        if trimmed.hasPrefix("{") {
            return events(fromJSON: trimmed)
        }
        return []
    }

    private static func events(fromJSON json: String) -> [SSEEvent] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [.malformed] }
        if let error = object["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "OpenAI 请求失败。"
            return [.failure(message)]
        }
        var result: [SSEEvent] = []
        if let choices = object["choices"] as? [[String: Any]], let choice = choices.first {
            if let delta = choice["delta"] as? [String: Any], let content = delta["content"] as? String, !content.isEmpty {
                result.append(.delta(content))
            }
            if let finish = choice["finish_reason"] as? String {
                if finish == "length" {
                    result.append(.truncated)
                } else if finish == "stop" {
                    result.append(.done)
                }
            }
        }
        if let usageObject = object["usage"] as? [String: Any],
           let usage = parseOpenAIUsage(usageObject) {
            result.append(.usage(usage))
        }
        return result
    }

    static func parseOpenAIUsage(_ object: [String: Any]) -> LLMTokenUsage? {
        let prompt = object["prompt_tokens"] as? Int
        let completion = object["completion_tokens"] as? Int
        let total = object["total_tokens"] as? Int
        guard prompt != nil || completion != nil || total != nil else { return nil }
        let promptDetails = object["prompt_tokens_details"] as? [String: Any]
        let completionDetails = object["completion_tokens_details"] as? [String: Any]
        let cached = promptDetails?["cached_tokens"] as? Int
        let reasoning = completionDetails?["reasoning_tokens"] as? Int
        return LLMTokenUsage(
            promptTokens: prompt ?? 0,
            completionTokens: completion ?? 0,
            totalTokens: total,
            cachedTokens: cached,
            reasoningTokens: reasoning,
            source: .providerReported
        )
    }
}

public struct AnthropicSSEParser: Sendable {
    public private(set) var eventName: String?
    public private(set) var latestUsage: LLMTokenUsage?
    private var inputTokens: Int?
    private var cacheCreationInputTokens: Int?
    private var cacheReadInputTokens: Int?
    private var outputTokens: Int?

    public init() {}

    public mutating func consume(_ line: String) -> SSEEvent {
        if line.isEmpty {
            eventName = nil
            return .ignored
        }
        if line.hasPrefix("event:") {
            eventName = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return .ignored
        }
        guard line.hasPrefix("data:") else { return .ignored }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .malformed }
        let eventType = eventName ?? (object["type"] as? String)
        if eventType == "error" {
            let error = object["error"] as? [String: Any]
            return .failure(error?["message"] as? String ?? "Anthropic 请求失败。")
        }
        if eventType == "message_start",
           let message = object["message"] as? [String: Any],
           let usage = message["usage"] as? [String: Any] {
            if let input = usage["input_tokens"] as? Int {
                inputTokens = input
            }
            if let cacheCreation = usage["cache_creation_input_tokens"] as? Int {
                cacheCreationInputTokens = cacheCreation
            }
            if let cacheRead = usage["cache_read_input_tokens"] as? Int {
                cacheReadInputTokens = cacheRead
            }
            refreshUsage()
            return .ignored
        }
        if eventType == "message_stop" {
            return .done
        }
        if eventType == "message_delta" {
            if let usage = object["usage"] as? [String: Any],
               let output = usage["output_tokens"] as? Int {
                outputTokens = output
                refreshUsage()
            }
            if let delta = object["delta"] as? [String: Any],
               delta["stop_reason"] as? String == "max_tokens" {
                return .truncated
            }
            return .ignored
        }
        if let delta = object["delta"] as? [String: Any],
           delta["type"] as? String == "text_delta",
           let text = delta["text"] as? String,
           !text.isEmpty {
            return .delta(text)
        }
        return .ignored
    }

    private mutating func refreshUsage() {
        guard inputTokens != nil || outputTokens != nil else { return }
        let baseInput = inputTokens ?? 0
        let cacheCreation = cacheCreationInputTokens ?? 0
        let cacheRead = cacheReadInputTokens ?? 0
        let totalPrompt = baseInput + cacheCreation + cacheRead
        let completion = outputTokens ?? 0
        latestUsage = LLMTokenUsage(
            promptTokens: totalPrompt,
            completionTokens: completion,
            totalTokens: totalPrompt + completion,
            cachedTokens: cacheReadInputTokens,
            reasoningTokens: nil,
            source: .providerReported
        )
    }

    public static func parseUsage(fromMessageObject object: [String: Any]) -> LLMTokenUsage? {
        guard let usage = object["usage"] as? [String: Any] else { return nil }
        let baseInput = usage["input_tokens"] as? Int
        let output = usage["output_tokens"] as? Int
        guard baseInput != nil || output != nil else { return nil }
        let cacheCreation = usage["cache_creation_input_tokens"] as? Int ?? 0
        let cacheRead = usage["cache_read_input_tokens"] as? Int
        let totalPrompt = (baseInput ?? 0) + cacheCreation + (cacheRead ?? 0)
        let completion = output ?? 0
        return LLMTokenUsage(
            promptTokens: totalPrompt,
            completionTokens: completion,
            totalTokens: totalPrompt + completion,
            cachedTokens: cacheRead,
            reasoningTokens: nil,
            source: .providerReported
        )
    }
}
