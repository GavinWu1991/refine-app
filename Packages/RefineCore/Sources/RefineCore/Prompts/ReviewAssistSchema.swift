import Foundation

public enum ReviewAssistSchema {
    public static let weeklyName = "refine_weekly_diagnosis_note"
    public static let distractorName = "refine_cloze_distractors"
    public static let commentName = "refine_sentence_comment"

    public static func weeklySchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["summary_zh", "focus_items"],
            "properties": [
                "summary_zh": ["type": "string"],
                "focus_items": [
                    "type": "array",
                    "items": ["type": "string"],
                ],
            ],
        ]
    }

    public static func distractorSchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["distractors"],
            "properties": [
                "distractors": [
                    "type": "array",
                    "items": ["type": "string"],
                ],
            ],
        ]
    }

    public static func commentSchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["comment_zh"],
            "properties": [
                "comment_zh": ["type": "string"],
            ],
        ]
    }

    public static let weeklySystem = """
    你是英语读写复盘助手。只根据给定的本地诊断摘要写一段中文本周小结。
    返回 JSON：summary_zh 为非空中文段落，focus_items 为 0 到 3 条非空中文短句。
    不要编造用户没有的记录，不要给出打卡或逾期指责。
    """

    public static let distractorSystem = """
    你为英语完形填空生成干扰项。返回 JSON：distractors 恰好 3 条，且都与正确答案不同。
    干扰项应像真实误用，但不要重复正确答案。
    """

    public static let commentSystem = """
    你点评用户刚写下的英语句子。返回 JSON：comment_zh 为非空中文短评。
    对照参考答案，指出是否达意、搭配是否自然。不要羞辱用户。
    """

    public static func weeklyUserMessage(diagnosis: ReadWriteDiagnosis) -> String {
        var lines: [String] = ["本地诊断摘要："]
        if diagnosis.stubbornBlindSpots.isEmpty {
            lines.append("顽固盲区：无")
        } else {
            lines.append("顽固盲区：")
            for spot in diagnosis.stubbornBlindSpots.prefix(8) {
                lines.append("- \(spot.normalizedQuery) ×\(spot.lookupCount) · \(spot.errorCategory.titleZh)")
            }
        }
        if diagnosis.unusedExpressions.isEmpty {
            lines.append("未复用表达：无")
        } else {
            lines.append("未复用表达：")
            for expression in diagnosis.unusedExpressions.prefix(8) {
                lines.append("- \(expression.expressionText) · \(expression.meaningOrTranslation)")
            }
        }
        if diagnosis.appPortraits.isEmpty {
            lines.append("场景画像：无")
        } else {
            lines.append("场景画像：")
            for portrait in diagnosis.appPortraits.prefix(8) {
                let reading = portrait.readingInsufficient ? "阅读样本不足" : portrait.topLookupQueries.joined(separator: "、")
                let writing = portrait.writingInsufficient ? "写作样本不足" : portrait.topErrorCategories.map(\.titleZh).joined(separator: "、")
                lines.append("- \(portrait.appName)：阅读 \(reading)；写作 \(writing)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func parseWeeklyNote(from jsonData: Data) throws -> WeeklyDiagnosisNote {
        guard let object = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw LLMError.schemaRejected
        }
        let summary = (object["summary_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !summary.isEmpty else { throw LLMError.schemaRejected }
        let rawItems = object["focus_items"] as? [Any] ?? []
        let items = rawItems.compactMap { item -> String? in
            guard let text = item as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard items.count <= 3 else { throw LLMError.schemaRejected }
        return WeeklyDiagnosisNote(summaryZh: summary, focusItems: items)
    }

    public static func parseDistractors(from jsonData: Data, answer: String) throws -> [String] {
        guard let object = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let raw = object["distractors"] as? [Any]
        else {
            throw LLMError.schemaRejected
        }
        let answerKey = QueryNormalizer.normalize(answer)
        var unique: [String] = []
        var seen = Set<String>()
        for item in raw {
            guard let text = item as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = QueryNormalizer.normalize(trimmed)
            guard !trimmed.isEmpty, key != answerKey, !seen.contains(key) else { continue }
            seen.insert(key)
            unique.append(trimmed)
        }
        guard unique.count == 3 else { throw LLMError.schemaRejected }
        return unique
    }

    public static func parseComment(from jsonData: Data) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw LLMError.schemaRejected
        }
        let comment = (object["comment_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !comment.isEmpty else { throw LLMError.schemaRejected }
        return comment
    }
}
