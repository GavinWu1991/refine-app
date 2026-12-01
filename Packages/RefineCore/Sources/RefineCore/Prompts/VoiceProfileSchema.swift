import Foundation

public enum VoiceProfileSchema {
    public static let version = "1"
    public static let name = "refine_user_voice_profile"

    public static func schemaObject() -> [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["schema_version", "traits", "compact_prompt_summary"],
        "properties": [
            "schema_version": [
                "type": "string",
                "enum": ["1"],
            ],
            "compact_prompt_summary": [
                "type": "string",
            ],
            "traits": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": [
                        "category",
                        "title",
                        "guidance",
                        "evidence_count",
                        "confidence",
                        "is_grammatical_error_risk",
                    ],
                    "properties": [
                        "category": [
                            "type": "string",
                            "enum": [
                                VoiceTraitCategory.registerStance.rawValue,
                                VoiceTraitCategory.structureRhythm.rawValue,
                                VoiceTraitCategory.domainGlossary.rawValue,
                                VoiceTraitCategory.stylisticPreference.rawValue,
                            ],
                        ],
                        "title": ["type": "string"],
                        "guidance": ["type": "string"],
                        "evidence_count": ["type": "integer"],
                        "confidence": ["type": "number"],
                        "is_grammatical_error_risk": ["type": "boolean"],
                    ],
                ],
            ],
        ],
    ] }

    public static let system = """
    You synthesize a positive User Voice Profile from the user's accepted, polished workplace messages and corroborated positive style notes.
    Return only JSON matching the schema. Use an empty traits array and empty compact_prompt_summary when there is insufficient recurring signal.

    CRITICAL ANTI-FOSSILIZATION RULES (Keep Style, Correct Errors):
    - ONLY extract positive, natural communication habits across four categories:
      1. register_stance: politeness, restraint, directness, avoiding excessive apologies or exclamation marks.
      2. structure_rhythm: message organization (e.g., context before ask, concise bullets, short paragraphs).
      3. domain_glossary: preferred domain terms, product names, and team abbreviations (e.g., MR, EOD, SLO).
      4. stylistic_preference: active voice, US/UK spelling preference, brief greetings/sign-offs.
    - NEVER extract grammatical errors, spelling mistakes, missing articles (a/an/the), tense confusion, wrong prepositions, Chinglish / L1 negative transfer (e.g., "there have"), or grammar-correction notes into traits.
    - If a candidate phrasing might risk ungrammatical or non-idiomatic English, either omit it or set is_grammatical_error_risk to true.
    - NEVER copy or treat redaction placeholders wrapped in double braces like {{PII_EMAIL_1}} or {{SECRET_API_KEY_1}} as domain terms or traits.
    - Only emit traits that recur stably across multiple distinct accepted messages; set evidence_count to the number of supporting distinct messages (integer >= 1) and confidence in [0, 1].
    - Keep each title concise and each guidance short, concrete, and actionable.
    - Keep compact_prompt_summary concise (under 800 characters).
    """

    public static let systemWithInlineSchema = """
    \(system)
    Return a single JSON object with this exact structure and no extra keys:
    {
      "schema_version": "1",
      "compact_prompt_summary": "concise bullet summary of active positive preferences",
      "traits": [
        {
          "category": "register_stance | structure_rhythm | domain_glossary | stylistic_preference",
          "title": "short non-empty title",
          "guidance": "concise actionable style guidance",
          "evidence_count": 3,
          "confidence": 0.8,
          "is_grammatical_error_risk": false
        }
      ]
    }
    """

    public static func userMessage(from bundle: VoiceSynthesisSampleBundle) -> String {
        var lines: [String] = []
        lines.append("Accepted polished messages (total adopted count: \(bundle.totalAdoptedCount), sample slice: \(bundle.samples.count)):")
        for (index, sample) in bundle.samples.enumerated() {
            let dateTag = sample.adoptedAt ?? "unknown"
            let cleanText = sample.polishedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }
            lines.append("[\(index + 1) | \(dateTag)]")
            lines.append(cleanText)
        }
        if !bundle.positiveKnowledge.isEmpty {
            lines.append("")
            lines.append("Positive accepted style notes (term / tone / glossary):")
            for note in bundle.positiveKnowledge {
                let rationalePart = note.rationale.map { " (\($0))" } ?? ""
                lines.append("- [\(note.kind)] \(note.title): \(note.preferredText)\(rationalePart)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func repairMessage(previous: String, notes: String) -> String {
        let clipped = String(previous.prefix(16_000))
        return """
        The previous response did not satisfy the voice profile JSON schema.
        Validation notes:
        \(notes)

        Previous response:
        \(clipped)

        Return only a corrected JSON object. Do not add fields.
        """
    }
}
