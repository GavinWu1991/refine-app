import Foundation

public enum SlowLoopSchema {
    public static let version = "1"
    public static let name = "refine_knowledge_extraction"

    public static func schemaObject() -> [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["schema_version", "knowledge_points"],
        "properties": [
            "schema_version": [
                "type": "string",
                "enum": ["1"],
            ],
            "knowledge_points": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["kind", "title", "source_span", "preferred_text", "rationale", "confidence"],
                    "properties": [
                        "kind": [
                            "type": "string",
                            "enum": ["term", "phrasing", "tone", "glossary"],
                        ],
                        "title": ["type": "string"],
                        "source_span": ["type": "string"],
                        "preferred_text": ["type": "string"],
                        "rationale": ["type": "string"],
                        "confidence": ["type": "number"],
                    ],
                ],
            ],
        ],
    ] }

    public static let system = """
    Extract reusable writing preferences implied by this accepted rewrite.
    Return only JSON that matches the schema. Use an empty knowledge_points array when nothing is worth storing.
    Do not invent facts, names, dates, or numbers not present in the draft or accepted rewrite.
    Quote source_span from the draft when you have one; otherwise use an empty string.
    kind is one of: term, phrasing, tone, glossary.
    Use phrasing or glossary for recurring grammar or expression fixes. Use term only for domain terminology, and tone only for register or politeness shifts.
    Write preferred_text as a short, reusable canonical expression, and reuse the same phrasing for the same recurring fix across messages so the archive can group them.
    Write rationale as one concise reusable rule, or an empty string if none is needed.
    confidence is a number from 0 to 1.
    """

    /// Temporary compatibility prompt for OpenAI-compatible endpoints (e.g. DeepSeek)
    /// that only support `response_format.type = "json_object"` instead of `json_schema`.
    /// Tracked in `openspec/proposals/slow-loop-provider-structured-output-compat.md`.
    public static let systemWithInlineSchema = """
    \(system)
    Return a single JSON object with this exact structure and no extra keys:
    {
      "schema_version": "1",
      "knowledge_points": [
        {
          "kind": "term | phrasing | tone | glossary",
          "title": "short non-empty title",
          "source_span": "quoted span from Draft, or empty string",
          "preferred_text": "non-empty preferred expression",
          "rationale": "brief reason, or empty string",
          "confidence": 0.8
        }
      ]
    }
    """

    public static func userMessage(source: String, polished: String) -> String {
        """
        Draft:
        \(source)

        Accepted rewrite:
        \(polished)
        """
    }

    public static func repairMessage(previous: String, notes: String) -> String {
        let clipped = String(previous.prefix(16_000))
        return """
        The previous response did not satisfy the schema.
        Validation notes:
        \(notes)

        Previous response:
        \(clipped)

        Return only a corrected JSON object. Do not add fields.
        """
    }
}

public struct AcceptedKnowledge: Sendable, Equatable {
    public var kind: String
    public var title: String
    public var sourceSpan: String?
    public var preferredText: String
    public var rationale: String?
    public var confidence: Double

    public init(
        kind: String,
        title: String,
        sourceSpan: String?,
        preferredText: String,
        rationale: String?,
        confidence: Double
    ) {
        self.kind = kind
        self.title = title
        self.sourceSpan = sourceSpan
        self.preferredText = preferredText
        self.rationale = rationale
        self.confidence = confidence
    }
}

public enum SlowLoopValidationError: Error, Sendable, Equatable {
    case invalidJSON
    case schemaVersion
    case emptyAfterFilter
}

public enum SlowLoopValidator {
    private static let kinds: Set<String> = ["term", "phrasing", "tone", "glossary"]

    public static func validate(jsonData: Data) throws -> [AcceptedKnowledge] {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw SlowLoopValidationError.invalidJSON
        }
        let version = (root["schema_version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard version == SlowLoopSchema.version else {
            throw SlowLoopValidationError.schemaVersion
        }
        guard let rawItems = root["knowledge_points"] as? [Any] else {
            throw SlowLoopValidationError.invalidJSON
        }
        var accepted: [AcceptedKnowledge] = []
        for item in rawItems {
            guard accepted.count < 8, let object = item as? [String: Any] else { continue }
            guard let kind = (object["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  kinds.contains(kind),
                  let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let preferred = (object["preferred_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !preferred.isEmpty,
                  let confidence = numericConfidence(object["confidence"])
            else { continue }
            let source = (object["source_span"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let rationale = (object["rationale"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            accepted.append(AcceptedKnowledge(
                kind: kind,
                title: title,
                sourceSpan: source,
                preferredText: preferred,
                rationale: rationale,
                confidence: confidence
            ))
        }
        if accepted.isEmpty, !rawItems.isEmpty {
            throw SlowLoopValidationError.emptyAfterFilter
        }
        return accepted
    }

    private static let booleanType = type(of: NSNumber(value: true))

    private static func numericConfidence(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber else { return nil }
        if type(of: number) == booleanType { return nil }
        let value = number.doubleValue
        guard value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }
}

public enum JSONRepair {
    public static func stripFences(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        trimmed.removeFirst(3)
        if trimmed.lowercased().hasPrefix("json") {
            trimmed.removeFirst(4)
        }
        if let closing = trimmed.range(of: "```", options: .backwards) {
            trimmed = String(trimmed[..<closing.lowerBound])
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
