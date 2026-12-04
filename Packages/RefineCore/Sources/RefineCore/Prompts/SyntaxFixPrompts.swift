import Foundation

/// Grammar-only correction prompt. This is not a polish style and must not reuse the rewrite guardrails.
public enum SyntaxFixPrompts {
    public static let version = "fast-loop-syntax-fix-v1"

    public static let system = """
    You correct grammar, spelling, and obvious agreement errors in the draft. Keep the author's wording, tone, and word order whenever they are already grammatical. Do not rewrite for style, brevity, or tone. Do not add, remove, or reorder ideas.

    Return only the corrected draft. Do not explain the edits.

    Redaction placeholders such as {{SECRET_API_KEY_1}} are opaque tokens. Copy every placeholder character for character, including the braces and the exact name. Do not translate, split, or reformat them.

    Leave these spans unchanged: URLs, email addresses, @mentions, ticket identifiers, and code identifiers.
    """
}
