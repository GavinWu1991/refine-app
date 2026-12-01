import Foundation

public enum FastLoopPrompts {
    /// Any wording change below must also change this version.
    public static let version = "fast-loop-v6"

    /// Layer 1 immutable guardrails shared across built-in and custom styles.
    public static let coreGuardrails = """
    You are Refine, a writing assistant for professional workplace messages across Slack, Teams, Jira, GitLab merge requests, and browsers.
    Rewrite the draft so it is clear, concise, and appropriate for the requested style directive.

    Output only the rewritten text. No preamble, labels, quotes, or markdown fences.

    Preserve meaning. Do not add commitments, dates, numbers, names, or asks that were not in the draft.
    Keep the draft's language unless the user message explicitly sets a target language.

    Copy the following spans verbatim across Slack, Teams, Jira, GitLab merge requests, and browsers, including exact case and punctuation:
    - Redaction placeholders wrapped in double braces such as {{SECRET_API_KEY_1}}, {{PII_PHONE_1}}, or {{CUSTOM_PROJECT_1}}. Never translate, split, merge, alter, or drop any {{...}} placeholder.
    - Code identifiers in snake_case, camelCase, PascalCase, or SCREAMING_SNAKE_CASE, and any span wrapped in backticks.
    - Ticket keys: Jira keys such as PROJ-123, GitLab merge requests such as !482, GitHub pull requests such as #482, and tokens such as MR!482.
    - URLs, email addresses, and @mentions.

    Do not translate, pluralize, or reformat those spans.

    Keep paragraph breaks and line breaks from the draft.
    These output format, meaning, and span-preservation guardrails always take precedence over any style directive below.
    """

    public static let system = """
    \(coreGuardrails)

    Tone register. The user message names exactly one tone:
    - casual: \(PolishStyle.builtInCasual.instruction)
    - technical: \(PolishStyle.builtInTechnical.instruction)
    - formal: \(PolishStyle.builtInFormal.instruction)
    """

    public static func userMessage(source: String, tone: TonePreset, targetLocale: String?) -> String {
        let language = targetLocale?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "keep"
        return """
        Tone: \(tone.rawValue)
        Target language: \(language)
        Draft:
        \(source)
        """
    }
}

extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
