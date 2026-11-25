import Foundation

public struct SlowLoopClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func extract(source: String, polished: String, credentials: LLMCredentials) async throws -> [AcceptedKnowledge] {
        let first = try await complete(
            credentials: credentials,
            user: SlowLoopSchema.userMessage(source: source, polished: polished),
            allowRepair: true
        )
        switch first {
        case .accepted(let points):
            return points
        case .repair(let notes, let previous):
            let second = try await complete(
                credentials: credentials,
                user: SlowLoopSchema.repairMessage(previous: previous, notes: notes),
                allowRepair: false
            )
            switch second {
            case .accepted(let points):
                return points
            case .repair:
                throw LLMError.emptyContent
            }
        }
    }

    private enum Outcome {
        case accepted([AcceptedKnowledge])
        case repair(notes: String, previous: String)
    }

    private func complete(credentials: LLMCredentials, user: String, allowRepair: Bool) async throws -> Outcome {
        let (text, stop) = try await request(credentials: credentials, user: user)
        if stop == .refused { throw LLMError.refused }
        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else { throw LLMError.emptyContent }
        do {
            let points = try SlowLoopValidator.validate(jsonData: data)
            if stop == .truncated, allowRepair {
                return .repair(notes: "truncated", previous: text)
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

    private func request(credentials: LLMCredentials, user: String) async throws -> (String, Stop) {
        switch credentials.provider {
        case .openai:
            try await openAI(credentials: credentials, user: user)
        case .anthropic:
            try await anthropic(credentials: credentials, user: user)
        }
    }

    private func openAI(credentials: LLMCredentials, user: String) async throws -> (String, Stop) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "chat/completions") else {
            throw LLMError.invalidURL
        }
        let body: [String: Any] = [
            "model": credentials.model,
            "temperature": 0,
            "max_tokens": 2048,
            "messages": [
                ["role": "system", "content": SlowLoopSchema.system],
                ["role": "user", "content": user],
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": SlowLoopSchema.name,
                    "strict": true,
                    "schema": SlowLoopSchema.schemaObject(),
                ],
            ],
        ]
        let object = try await post(url: url, body: body, headers: [
            "Authorization": "Bearer \(credentials.apiKey)",
        ])
        let choice = (object["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if message?["refusal"] != nil { return ("", .refused) }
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

    private func post(url: URL, body: [String: Any], headers: [String: String]) async throws -> [String: Any] {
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
            if http.statusCode == 400 { throw LLMError.schemaRejected }
            throw LLMError.http(status: http.statusCode, body: bodyText)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.invalidResponse
        }
        return object
    }
}

public struct ExtractKnowledge: Sendable {
    private let records: any PolishRecordRepository
    private let knowledge: any KnowledgePointRepository
    private let client: SlowLoopClient

    public init(
        records: any PolishRecordRepository,
        knowledge: any KnowledgePointRepository,
        client: SlowLoopClient = SlowLoopClient()
    ) {
        self.records = records
        self.knowledge = knowledge
        self.client = client
    }

    public func execute(record: PolishRecord, credentials: LLMCredentials) async {
        let now = Timestamp.string()
        do {
            guard let polished = record.polishedText, !polished.isEmpty else {
                try await records.markExtraction(id: record.id, state: ExtractionState.failed, at: now)
                return
            }
            let accepted = try await client.extract(
                source: record.sourceText,
                polished: polished,
                credentials: credentials
            )
            let points = accepted.map { item in
                KnowledgePoint(
                    id: UUID().uuidString.lowercased(),
                    polishRecordID: record.id,
                    kind: item.kind,
                    title: item.title,
                    sourceSpan: item.sourceSpan,
                    preferredText: item.preferredText,
                    rationale: item.rationale,
                    confidence: item.confidence,
                    schemaVersion: SlowLoopSchema.version,
                    extractorProvider: credentials.provider.rawValue,
                    extractorModel: credentials.model,
                    createdAt: now,
                    updatedAt: now,
                    deletedAt: nil
                )
            }
            try await knowledge.insert(points)
            try await records.markExtraction(id: record.id, state: ExtractionState.succeeded, at: Timestamp.string())
        } catch is CancellationError {
            return
        } catch {
            try? await records.markExtraction(id: record.id, state: ExtractionState.failed, at: Timestamp.string())
        }
    }
}
