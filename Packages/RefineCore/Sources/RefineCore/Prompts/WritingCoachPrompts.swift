import Foundation

public enum WritingCoachPrompts {
    public static let backTranslationSystem = """
    你是严谨的中英双语核意助手。将用户提供的英文润色稿直译为简洁准确的中文，并检查相对原文是否存在明显的语气强弱变化（如从礼貌请求变为直接命令，或过度软化）。
    只返回 JSON：chinese_literal 为简短中文直译；has_significant_tone_shift 为布尔值；tone_shift_note_zh 为可选简短中文提示（无明显偏移时可为 null）。
    """

    public static let inlineAlternativesSystem = """
    你是英语写作教练。针对指定句子中被替换或新增的词组，提供 2 到 3 个符合上下文语境的替代说法，每个附带简短中文语气标签（如「正式」「中性」「简短」）。
    只返回 JSON：alternatives 数组，每项包含 text（仅替换该词组，不要重复整句）和 tone_tag_zh。
    """

    public static let deepReasonSystem = """
    你是英语写作教练。用不超过 30 字的简明中文解释为何将原文片段改写为目标片段（聚焦语法、搭配或语气差异）。
    只返回 JSON：explanation_zh。
    """

    public static let leechExampleSystem = """
    你是英语记忆教练。用户对某个表达反复遗忘，请换一个全新的真实职场语境造一条简短自然的英文例句，并附中文释义。
    只返回 JSON：example_en 和 meaning_zh。
    """

    public static func backTranslationSchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["chinese_literal", "has_significant_tone_shift"],
            "properties": [
                "chinese_literal": ["type": "string"],
                "tone_shift_note_zh": ["type": ["string", "null"]],
                "has_significant_tone_shift": ["type": "boolean"],
            ],
        ]
    }

    public static func inlineAlternativesSchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["alternatives"],
            "properties": [
                "alternatives": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["text", "tone_tag_zh"],
                        "properties": [
                            "text": ["type": "string"],
                            "tone_tag_zh": ["type": "string"],
                        ],
                    ],
                ],
            ],
        ]
    }

    public static func deepReasonSchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["explanation_zh"],
            "properties": [
                "explanation_zh": ["type": "string"],
            ],
        ]
    }

    public static func leechExampleSchemaObject() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["example_en", "meaning_zh"],
            "properties": [
                "example_en": ["type": "string"],
                "meaning_zh": ["type": "string"],
            ],
        ]
    }

    public static func composeRefinement(
        currentDraft: String,
        chip: RefinementChip,
        style: PolishStyle,
        protectedTerms: [String] = [],
        voiceProfileSummary: String? = nil
    ) -> ComposedPolishPrompt {
        let chipInstruction: String
        switch chip {
        case .shorter:
            chipInstruction = "Make the draft noticeably shorter and tighter while preserving all core facts, asks, and commitments."
        case .softer:
            chipInstruction = "Soften the tone so it sounds warmer, more tactful, and more collaborative without becoming vague or subservient."
        case .moreLikeMe:
            let profile = voiceProfileSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if profile.isEmpty {
                chipInstruction = "Adjust phrasing to sound natural, personal, and authentic rather than stiff or robotic."
            } else {
                chipInstruction = "Lean strongly toward the user's personal voice preferences: \(profile)"
            }
        }

        var system = """
        \(FastLoopPrompts.coreGuardrails)

        Refinement goal (\(chip.titleZh)):
        \(chipInstruction)
        Base style: \(style.name)
        """
        if let glossaryRule = FastLoopPrompts.protectedTermsRule(for: protectedTerms) {
            system += "\n\n\(glossaryRule)"
        }
        let user = """
        Current draft to refine:
        \(currentDraft)
        """
        return ComposedPolishPrompt(systemPrompt: system, userMessage: user)
    }

    public static func backTranslationUserMessage(original: String, polished: String) -> String {
        """
        Original:
        \(original)

        Polished:
        \(polished)
        """
    }

    public static func inlineAlternativesUserMessage(
        sentence: String,
        originalSpan: String,
        currentSpan: String
    ) -> String {
        """
        Context sentence:
        \(sentence)

        Original span: \(originalSpan)
        Current span: \(currentSpan)
        """
    }

    public static func deepReasonUserMessage(originalSpan: String, polishedSpan: String, context: String) -> String {
        """
        Original span: \(originalSpan)
        Polished span: \(polishedSpan)
        Context: \(context)
        """
    }

    public static func parseBackTranslation(from jsonData: Data) throws -> BackTranslationResult {
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let literal = (obj["chinese_literal"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !literal.isEmpty
        else {
            throw LLMError.schemaRejected
        }
        let hasShift = (obj["has_significant_tone_shift"] as? Bool) ?? false
        let note = (obj["tone_shift_note_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return BackTranslationResult(
            chineseLiteral: literal,
            toneShiftNoteZh: (note?.isEmpty == false) ? note : nil,
            hasSignificantToneShift: hasShift
        )
    }

    public static func parseInlineAlternatives(from jsonData: Data, excluding currentSpan: String) throws -> [InlineAlternative] {
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let rawList = obj["alternatives"] as? [[String: Any]]
        else {
            throw LLMError.schemaRejected
        }
        let normalizedCurrent = currentSpan.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var results: [InlineAlternative] = []
        var seen = Set<String>()
        for item in rawList {
            guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { continue }
            let key = text.lowercased()
            guard key != normalizedCurrent, !seen.contains(key) else { continue }
            seen.insert(key)
            let tag = (item["tone_tag_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(InlineAlternative(text: text, toneTagZh: (tag?.isEmpty == false) ? tag! : "中性"))
            if results.count >= 3 { break }
        }
        guard !results.isEmpty else { throw LLMError.schemaRejected }
        return results
    }

    public static func parseDeepReason(from jsonData: Data) throws -> String {
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let text = (obj["explanation_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else {
            throw LLMError.schemaRejected
        }
        return text
    }

    public static func parseLeechExample(from jsonData: Data) throws -> (exampleEn: String, meaningZh: String) {
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let example = (obj["example_en"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let meaning = (obj["meaning_zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !example.isEmpty,
              !meaning.isEmpty
        else {
            throw LLMError.schemaRejected
        }
        return (example, meaning)
    }
}
