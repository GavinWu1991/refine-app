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
        guard let choices = object["choices"] as? [[String: Any]], let choice = choices.first else {
            return []
        }
        var result: [SSEEvent] = []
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
        return result
    }
}

public struct AnthropicSSEParser: Sendable {
    public private(set) var eventName: String?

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
        if eventName == "error" || object["type"] as? String == "error" {
            let error = object["error"] as? [String: Any]
            return .failure(error?["message"] as? String ?? "Anthropic 请求失败。")
        }
        if eventName == "message_stop" || object["type"] as? String == "message_stop" {
            return .done
        }
        if (eventName == "message_delta" || object["type"] as? String == "message_delta"),
           let delta = object["delta"] as? [String: Any],
           delta["stop_reason"] as? String == "max_tokens" {
            return .truncated
        }
        if let delta = object["delta"] as? [String: Any],
           delta["type"] as? String == "text_delta",
           let text = delta["text"] as? String,
           !text.isEmpty {
            return .delta(text)
        }
        return .ignored
    }
}
