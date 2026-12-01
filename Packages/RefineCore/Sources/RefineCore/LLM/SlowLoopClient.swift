import Foundation

public struct SlowLoopClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func extract(source: String, polished: String, credentials: LLMCredentials) async throws -> [AcceptedKnowledge] {
        let initialUser = SlowLoopSchema.userMessage(source: source, polished: polished)
        var useJSONObject = credentials.wireProtocol == .openaiCompatible
            && credentials.structuredOutputMode == .jsonObject
        let allowAutoFallback = credentials.wireProtocol == .openaiCompatible
            && credentials.structuredOutputMode == .auto
        let first: Outcome
        do {
            first = try await complete(
                credentials: credentials,
                user: initialUser,
                allowRepair: true,
                useJSONObject: useJSONObject,
                detectUnsupportedJSONSchema: allowAutoFallback && !useJSONObject
            )
        } catch let error as CompatibilityFallbackError {
            guard error == .jsonSchemaUnsupported, allowAutoFallback, !useJSONObject else {
                throw LLMError.schemaRejected
            }
            useJSONObject = true
            let fallback = try await complete(
                credentials: credentials,
                user: initialUser,
                allowRepair: false,
                useJSONObject: true,
                detectUnsupportedJSONSchema: false
            )
            switch fallback {
            case .accepted(let points):
                return points
            case .repair:
                throw LLMError.emptyContent
            }
        }
        switch first {
        case .accepted(let points):
            return points
        case .repair(let notes, let previous):
            let second = try await complete(
                credentials: credentials,
                user: SlowLoopSchema.repairMessage(previous: previous, notes: notes),
                allowRepair: false,
                useJSONObject: useJSONObject,
                detectUnsupportedJSONSchema: false
            )
            switch second {
            case .accepted(let points):
                return points
            case .repair:
                throw LLMError.emptyContent
            }
        }
    }

    private enum CompatibilityFallbackError: Error {
        case jsonSchemaUnsupported
    }

    private enum Outcome {
        case accepted([AcceptedKnowledge])
        case repair(notes: String, previous: String)
    }

    private func complete(
        credentials: LLMCredentials,
        user: String,
        allowRepair: Bool,
        useJSONObject: Bool,
        detectUnsupportedJSONSchema: Bool
    ) async throws -> Outcome {
        let (text, stop) = try await request(
            credentials: credentials,
            user: user,
            useJSONObject: useJSONObject,
            detectUnsupportedJSONSchema: detectUnsupportedJSONSchema
        )
        if stop == .refused { throw LLMError.refused }
        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else { throw LLMError.emptyContent }
        do {
            let points = try SlowLoopValidator.validate(jsonData: data)
            if stop == .truncated {
                if allowRepair {
                    return .repair(notes: "truncated", previous: text)
                }
                throw LLMError.emptyContent
            }
            return .accepted(points)
        } catch {
            if allowRepair, stop != .refused {
                return .repair(notes: String(describing: error), previous: text)
            }
            throw error
        }
    }

    private enum Stop {
        case finished
        case truncated
        case refused
    }

    private func request(
        credentials: LLMCredentials,
        user: String,
        useJSONObject: Bool,
        detectUnsupportedJSONSchema: Bool
    ) async throws -> (String, Stop) {
        switch credentials.wireProtocol {
        case .openaiCompatible:
            try await openAI(
                credentials: credentials,
                user: user,
                useJSONObject: useJSONObject,
                detectUnsupportedJSONSchema: detectUnsupportedJSONSchema
            )
        case .anthropic:
            try await anthropic(credentials: credentials, user: user)
        }
    }

    private func openAI(
        credentials: LLMCredentials,
        user: String,
        useJSONObject: Bool,
        detectUnsupportedJSONSchema: Bool
    ) async throws -> (String, Stop) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "chat/completions") else {
            throw LLMError.invalidURL
        }
        let systemPrompt = useJSONObject ? SlowLoopSchema.systemWithInlineSchema : SlowLoopSchema.system
        let responseFormat: [String: Any] = useJSONObject
            ? ["type": "json_object"]
            : [
                "type": "json_schema",
                "json_schema": [
                    "name": SlowLoopSchema.name,
                    "strict": true,
                    "schema": SlowLoopSchema.schemaObject(),
                ],
            ]
        let body: [String: Any] = [
            "model": credentials.model,
            "temperature": 0,
            "max_tokens": 2048,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": user],
            ],
            "response_format": responseFormat,
        ]
        var headers: [String: String] = [:]
        let trimmedKey = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            headers["Authorization"] = "Bearer \(trimmedKey)"
        }
        let object = try await post(
            url: url,
            body: body,
            headers: headers,
            detectUnsupportedJSONSchema: detectUnsupportedJSONSchema
        )
        let choice = (object["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if let refusal = message?["refusal"] as? String,
           !refusal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ("", .refused)
        }
        let text = message?["content"] as? String ?? ""
        let finish = choice?["finish_reason"] as? String
        if finish == "length" { return (text, .truncated) }
        return (text, .finished)
    }

    private func anthropic(credentials: LLMCredentials, user: String) async throws -> (String, Stop) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "v1/messages") else {
            throw LLMError.invalidURL
        }
        let body: [String: Any] = [
            "model": credentials.model,
            "max_tokens": 2048,
            "temperature": 0,
            "system": SlowLoopSchema.system,
            "messages": [
                ["role": "user", "content": user],
            ],
            "output_config": [
                "format": [
                    "type": "json_schema",
                    "schema": SlowLoopSchema.schemaObject(),
                ],
            ],
        ]
        let object = try await post(url: url, body: body, headers: [
            "x-api-key": credentials.apiKey,
            "anthropic-version": LLMHTTP.anthropicVersion,
        ])
        let blocks = object["content"] as? [[String: Any]] ?? []
        let text = blocks.first { $0["type"] as? String == "text" }?["text"] as? String ?? ""
        switch object["stop_reason"] as? String {
        case "refusal":
            return (text, .refused)
        case "max_tokens":
            return (text, .truncated)
        default:
            return (text, .finished)
        }
    }

    private func post(
        url: URL,
        body: [String: Any],
        headers: [String: String],
        detectUnsupportedJSONSchema: Bool = false
    ) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.httpBody = try LLMHTTP.jsonBody(body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LLMError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data.prefix(4_000), encoding: .utf8) ?? ""
            if http.statusCode == 400 {
                if detectUnsupportedJSONSchema,
                   bodyText.localizedCaseInsensitiveContains("json_schema")
                    || bodyText.localizedCaseInsensitiveContains("response_format") {
                    throw CompatibilityFallbackError.jsonSchemaUnsupported
                }
                throw LLMError.schemaRejected
            }
            throw LLMError.http(status: http.statusCode, body: bodyText)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.invalidResponse
        }
        return object
    }
}
