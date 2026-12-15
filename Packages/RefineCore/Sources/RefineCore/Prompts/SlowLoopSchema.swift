import Foundation

public enum SlowLoopSchema {
    public static let version = "2"
    public static let acceptedVersions: Set<String> = ["1", "2"]
    public static let name = "refine_knowledge_extraction"

    public static func schemaObject() -> [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["schema_version", "knowledge_points"],
        "properties": [
            "schema_version": [
                "type": "string",
                "enum": ["2"],
            ],
            "knowledge_points": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": [
                        "kind",
                        "title",
                        "title_zh",
                        "source_span",
                        "preferred_text",
                        "preferred_zh",
                        "rationale",
                        "rationale_zh",
                        "canonical_pattern",
                        "canonical_rule_zh",
                        "matched_concept_id",
                        "error_category",
                        "pattern_key",
                        "pattern_title",
                        "micro_tip",
                        "confidence",
                    ],
                    "properties": [
                        "kind": [
                            "type": "string",
                            "enum": ["term", "phrasing", "tone", "glossary"],
                        ],
                        "title": ["type": "string"],
                        "title_zh": ["type": "string"],
                        "source_span": ["type": "string"],
                        "preferred_text": ["type": "string"],
                        "preferred_zh": ["type": "string"],
                        "rationale": ["type": "string"],
                        "rationale_zh": ["type": "string"],
                        "canonical_pattern": ["type": "string"],
                        "canonical_rule_zh": ["type": "string"],
                        "matched_concept_id": ["type": "string"],
                        "error_category": [
                            "type": "string",
                            "enum": [
                                "",
                                "article_determiner",
                                "verb_tense",
                                "preposition",
                                "collocation_idiom",
                                "sentence_structure",
                                "tech_terminology",
                                "tone_register",
                            ],
                        ],
                        "pattern_key": ["type": "string"],
                        "pattern_title": ["type": "string"],
                        "micro_tip": ["type": "string"],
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
    Provide bilingual English and Simplified Chinese fields for every knowledge point:
    - title: concise English title.
    - title_zh: concise Simplified Chinese title corresponding to title.
    - preferred_text: short, reusable canonical English expression; reuse the same phrasing for the same recurring fix across messages so the archive can group them.
    - preferred_zh: concise Simplified Chinese meaning or equivalent of preferred_text, or an empty string if none is needed.
    - rationale: one concise reusable rule in English explaining why preferred_text is preferred, or an empty string if none is needed.
    - rationale_zh: one concise Simplified Chinese explanation of why preferred_text is preferred and when to use it, or an empty string if none is needed.
    - canonical_pattern: short canonical English core expression stripped of temporary modifiers (e.g., "thanks" for both "thanks" and "thanks so much").
    - canonical_rule_zh: concise Simplified Chinese rule title summarizing the canonical pattern, or an empty string if none is needed.
    - matched_concept_id: exact id of an existing archive concept from the provided hints if this rewrite expresses the same rule; otherwise empty string "".
    confidence is a number from 0 to 1.
    error_category is "" when the point is a positive preference rather than a correction.
    Otherwise error_category is one of:
    article_determiner, verb_tense, preposition, collocation_idiom,
    sentence_structure, tech_terminology, tone_register.
    pattern_key is a short reusable kebab-case key for the same root cause across sentences.
    Reuse a recommended key when it fits, for example:
    missing-article, article-a-an, discuss-without-about, on-not-in-weekday,
    there-are-not-there-have, open-a-pr, kick-off-meeting.
    pattern_title is a short human title for that pattern.
    rationale_zh should explain in one concise Simplified Chinese sentence why the rewrite is more natural.
    micro_tip is an optional short memory hint, or "".
    source_span must be copied from the Draft when possible; otherwise "".
    """

    /// Shared inline schema prompt for OpenAI-compatible endpoints operating in `json_object` mode.
    public static let systemWithInlineSchema = """
    \(system)
    Return a single JSON object with this exact structure and no extra keys:
    {
      "schema_version": "2",
      "knowledge_points": [
        {
          "kind": "term | phrasing | tone | glossary",
          "title": "short non-empty English title",
          "title_zh": "concise Simplified Chinese title",
          "source_span": "quoted span from Draft, or empty string",
          "preferred_text": "non-empty canonical English preferred expression",
          "preferred_zh": "concise Simplified Chinese meaning of preferred_text, or empty string",
          "rationale": "brief English reason why preferred_text is preferred, or empty string",
          "rationale_zh": "brief Simplified Chinese explanation why preferred_text is preferred, or empty string",
          "canonical_pattern": "short canonical core English expression",
          "canonical_rule_zh": "concise Simplified Chinese canonical rule title, or empty string",
          "matched_concept_id": "matching existing concept id or empty string",
          "error_category": "empty string or one of article_determiner, verb_tense, preposition, collocation_idiom, sentence_structure, tech_terminology, tone_register",
          "pattern_key": "short reusable kebab-case key, or empty string",
          "pattern_title": "short human title for that pattern, or empty string",
          "micro_tip": "optional short memory hint, or empty string",
          "confidence": 0.8
        }
      ]
    }
    """

    public static func userMessage(
        source: String,
        polished: String,
        candidateConcepts: [KnowledgeConcept] = []
    ) -> String {
        var sections: [String] = []
        if !candidateConcepts.isEmpty {
            var hintLines: [String] = [
                "Existing archive concepts (reuse matched_concept_id when this rewrite expresses the same rule; otherwise use \"\"):",
            ]
            var totalChars = hintLines[0].count
            for concept in candidateConcepts.prefix(10) {
                let titlePart = concept.titleZh ?? concept.title
                let line = "- id=\(concept.id) | kind=\(concept.kind) | pattern=\(concept.canonicalExpression) | title_zh=\(titlePart)"
                if totalChars + line.count + 1 > 1200 { break }
                hintLines.append(line)
                totalChars += line.count + 1
            }
            if hintLines.count > 1 {
                sections.append(hintLines.joined(separator: "\n"))
            }
        }
        sections.append("""
        Draft:
        \(source)

        Accepted rewrite:
        \(polished)
        """)
        return sections.joined(separator: "\n\n")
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
    public var titleZh: String?
    public var sourceSpan: String?
    public var preferredText: String
    public var preferredZh: String?
    public var rationale: String?
    public var rationaleZh: String?
    public var canonicalPattern: String?
    public var canonicalRuleZh: String?
    public var matchedConceptID: String?
    public var errorCategory: String?
    public var patternKey: String?
    public var patternTitle: String?
    public var microTip: String?
    public var confidence: Double

    public init(
        kind: String,
        title: String,
        titleZh: String? = nil,
        sourceSpan: String?,
        preferredText: String,
        preferredZh: String? = nil,
        rationale: String?,
        rationaleZh: String? = nil,
        canonicalPattern: String? = nil,
        canonicalRuleZh: String? = nil,
        matchedConceptID: String? = nil,
        errorCategory: String? = nil,
        patternKey: String? = nil,
        patternTitle: String? = nil,
        microTip: String? = nil,
        confidence: Double
    ) {
        self.kind = kind
        self.title = title
        self.titleZh = titleZh
        self.sourceSpan = sourceSpan
        self.preferredText = preferredText
        self.preferredZh = preferredZh
        self.rationale = rationale
        self.rationaleZh = rationaleZh
        self.canonicalPattern = canonicalPattern
        self.canonicalRuleZh = canonicalRuleZh
        self.matchedConceptID = matchedConceptID
        self.errorCategory = errorCategory
        self.patternKey = patternKey
        self.patternTitle = patternTitle
        self.microTip = microTip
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
    private static let v2RequiredKeys = ["error_category", "pattern_key", "pattern_title", "micro_tip"]

    public static func validate(jsonData: Data, sourceText: String? = nil) throws -> [AcceptedKnowledge] {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw SlowLoopValidationError.invalidJSON
        }
        let version = (root["schema_version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let version, SlowLoopSchema.acceptedVersions.contains(version) else {
            throw SlowLoopValidationError.schemaVersion
        }
        guard let rawItems = root["knowledge_points"] as? [Any] else {
            throw SlowLoopValidationError.invalidJSON
        }
        var accepted: [AcceptedKnowledge] = []
        for item in rawItems {
            guard accepted.count < 8, let object = item as? [String: Any] else { continue }
            if version == "2" {
                let missingRequired = v2RequiredKeys.contains { object[$0] == nil }
                if missingRequired { continue }
            }
            guard let kind = (object["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  kinds.contains(kind),
                  let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let preferred = (object["preferred_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !preferred.isEmpty,
                  let confidence = numericConfidence(object["confidence"])
            else { continue }

            let rawCategory = (object["error_category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rawCategory.isEmpty, ErrorCategory.parse(rawCategory) == nil {
                continue
            }

            let titleZh = (object["title_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let source = (object["source_span"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let preferredZh = (object["preferred_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let rationale = (object["rationale"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let rationaleZh = (object["rationale_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let canonicalPattern = (object["canonical_pattern"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let canonicalRuleZh = (object["canonical_rule_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let matchedConceptID = (object["matched_concept_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let patternKey = (object["pattern_key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let patternTitle = (object["pattern_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let microTip = (object["micro_tip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            _ = sourceText
            accepted.append(AcceptedKnowledge(
                kind: kind,
                title: title,
                titleZh: titleZh,
                sourceSpan: source,
                preferredText: preferred,
                preferredZh: preferredZh,
                rationale: rationale,
                rationaleZh: rationaleZh,
                canonicalPattern: canonicalPattern,
                canonicalRuleZh: canonicalRuleZh,
                matchedConceptID: matchedConceptID,
                errorCategory: rawCategory.nilIfEmpty,
                patternKey: patternKey,
                patternTitle: patternTitle,
                microTip: microTip,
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
