import Foundation

public struct KnowledgeConsolidationGroup: Sendable, Equatable {
    public var targetConceptID: String?
    public var kind: String
    public var canonicalExpression: String
    public var canonicalExpressionZh: String?
    public var title: String
    public var titleZh: String?
    public var ruleSummary: String?
    public var ruleSummaryZh: String?
    public var memberPointIDs: [String]

    public init(
        targetConceptID: String?,
        kind: String,
        canonicalExpression: String,
        canonicalExpressionZh: String?,
        title: String,
        titleZh: String?,
        ruleSummary: String?,
        ruleSummaryZh: String?,
        memberPointIDs: [String]
    ) {
        self.targetConceptID = targetConceptID
        self.kind = kind
        self.canonicalExpression = canonicalExpression
        self.canonicalExpressionZh = canonicalExpressionZh
        self.title = title
        self.titleZh = titleZh
        self.ruleSummary = ruleSummary
        self.ruleSummaryZh = ruleSummaryZh
        self.memberPointIDs = memberPointIDs
    }
}

public enum KnowledgeConsolidationSchema {
    public static let version = "1"
    public static let name = "refine_knowledge_consolidation"

    public static func schemaObject() -> [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["schema_version", "merge_groups"],
        "properties": [
            "schema_version": [
                "type": "string",
                "enum": ["1"],
            ],
            "merge_groups": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": [
                        "target_concept_id",
                        "kind",
                        "canonical_expression",
                        "canonical_expression_zh",
                        "title",
                        "title_zh",
                        "rule_summary",
                        "rule_summary_zh",
                        "member_point_ids",
                    ],
                    "properties": [
                        "target_concept_id": ["type": "string"],
                        "kind": [
                            "type": "string",
                            "enum": ["term", "phrasing", "tone", "glossary"],
                        ],
                        "canonical_expression": ["type": "string"],
                        "canonical_expression_zh": ["type": "string"],
                        "title": ["type": "string"],
                        "title_zh": ["type": "string"],
                        "rule_summary": ["type": "string"],
                        "rule_summary_zh": ["type": "string"],
                        "member_point_ids": [
                            "type": "array",
                            "items": ["type": "string"],
                        ],
                    ],
                ],
            ],
        ],
    ] }

    public static let system = """
    Consolidate semantically equivalent English writing knowledge points into canonical groups.
    Return only JSON matching the schema. Use an empty merge_groups array if no points should be merged.
    CRITICAL RULES:
    - Group variants of the same underlying expression preference (e.g., "thanks", "thanks so much", "thanks a lot" replacing "thank you") together.
    - NEVER merge surface-similar expressions with distinct grammar or meaning (e.g., gratitude "thanks" vs preposition "thanks to").
    - Only use point_id values from the provided input list. Never invent point IDs or assign the same point_id to multiple groups.
    - Reuse a provided concept_id in target_concept_id when matching an existing concept; otherwise use "".
    - Provide concise English and Simplified Chinese titles and rule summaries.
    """

    public static let systemWithInlineSchema = """
    \(system)
    Return a single JSON object with this exact structure:
    {
      "schema_version": "1",
      "merge_groups": [
        {
          "target_concept_id": "",
          "kind": "phrasing",
          "canonical_expression": "thanks",
          "canonical_expression_zh": "谢谢",
          "title": "Use concise thanks",
          "title_zh": "用更自然简洁的 thanks 替代 thank you",
          "rule_summary": "Prefer thanks in casual communication.",
          "rule_summary_zh": "日常沟通优先使用更简洁的 thanks。",
          "member_point_ids": ["id1", "id2"]
        }
      ]
    }
    """

    public static func userMessage(
        points: [KnowledgePoint],
        existingConcepts: [KnowledgeConcept]
    ) -> String {
        var lines: [String] = []
        if !existingConcepts.isEmpty {
            lines.append("Existing concepts (reuse concept_id in target_concept_id if matching):")
            for concept in existingConcepts.prefix(20) {
                let titleZh = concept.titleZh ?? concept.title
                lines.append("- concept_id=\(concept.id) | kind=\(concept.kind) | canonical=\(concept.canonicalExpression) | title_zh=\(titleZh)")
            }
            lines.append("")
        }
        lines.append("Knowledge points to consolidate:")
        for point in points {
            let span = point.sourceSpan ?? ""
            lines.append("- point_id=\(point.id) | kind=\(point.kind) | source_span=\(span) | preferred=\(point.preferredText) | title=\(point.title)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum KnowledgeConsolidationValidator {
    private static let allowedKinds: Set<String> = ["term", "phrasing", "tone", "glossary"]

    public static func validate(
        jsonData: Data,
        validPointIDs: Set<String>,
        validConceptIDs: Set<String>
    ) throws -> [KnowledgeConsolidationGroup] {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw SlowLoopValidationError.invalidJSON
        }
        let version = (root["schema_version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard version == KnowledgeConsolidationSchema.version else {
            throw SlowLoopValidationError.schemaVersion
        }
        guard let rawGroups = root["merge_groups"] as? [Any] else {
            throw SlowLoopValidationError.invalidJSON
        }

        var assignedPointIDs = Set<String>()
        var groups: [KnowledgeConsolidationGroup] = []

        for item in rawGroups {
            guard let obj = item as? [String: Any],
                  let kind = (obj["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  allowedKinds.contains(kind),
                  let canonicalExpr = (obj["canonical_expression"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !canonicalExpr.isEmpty,
                  let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let rawMembers = obj["member_point_ids"] as? [String]
            else { continue }

            var members: [String] = []
            for rawID in rawMembers {
                let pid = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard validPointIDs.contains(pid), assignedPointIDs.insert(pid).inserted else { continue }
                members.append(pid)
            }
            guard !members.isEmpty else { continue }

            let rawTargetID = (obj["target_concept_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let validatedTargetID = rawTargetID.flatMap { validConceptIDs.contains($0) ? $0 : nil }

            groups.append(KnowledgeConsolidationGroup(
                targetConceptID: validatedTargetID,
                kind: kind,
                canonicalExpression: canonicalExpr,
                canonicalExpressionZh: (obj["canonical_expression_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                title: title,
                titleZh: (obj["title_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                ruleSummary: (obj["rule_summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                ruleSummaryZh: (obj["rule_summary_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                memberPointIDs: members
            ))
        }

        return groups
    }
}
