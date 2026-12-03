import Foundation

/// Finds the spans that polishing must keep verbatim, and splits text into diff tokens.
///
/// A protected span is always one token, so the word diff never splits it. Rules are tried in a fixed
/// order at each token boundary; the first match wins. Changing the rules or their order changes
/// `WordDiffEngine` output, so update `openspec/specs/fast-loop-polish.md` and the prompt version too.
public enum ProtectedSpanLexer {
    /// One diff token, with its range in the source text. `protected` is set for protected spans.
    public struct Token: Sendable, Equatable {
        public var range: Range<String.Index>
        public var protected: ProtectedSpan.Kind?
    }

    /// Splits `text` into tokens. Concatenating the token texts gives back `text` exactly.
    public static func tokens(in text: String) -> [Token] {
        var result: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            if let match = match(in: text, from: index), match.end > index {
                result.append(Token(range: index..<match.end, protected: match.kind))
                index = match.end
                continue
            }
            let character = text[index]
            if character.isNewline {
                let start = index
                index = text[index...].firstIndex(where: { !$0.isNewline }) ?? text.endIndex
                result.append(Token(range: start..<index, protected: nil))
                continue
            }
            if character.isWhitespace {
                let start = index
                index = text[index...].firstIndex(where: { !$0.isWhitespace || $0.isNewline }) ?? text.endIndex
                result.append(Token(range: start..<index, protected: nil))
                continue
            }
            if isCJK(character) {
                let end = text.index(after: index)
                result.append(Token(range: index..<end, protected: nil))
                index = end
                continue
            }
            if character.isLetter || character.isNumber {
                let start = index
                index = text.index(after: index)
                while index < text.endIndex {
                    let next = text[index]
                    if isCJK(next) || !(next.isLetter || next.isNumber) { break }
                    index = text.index(after: index)
                }
                result.append(Token(range: start..<index, protected: nil))
                continue
            }
            let end = text.index(after: index)
            result.append(Token(range: index..<end, protected: nil))
            index = end
        }
        return result
    }

    /// Every protected span in `text`, in source order.
    public static func spans(in text: String) -> [ProtectedSpan] {
        tokens(in: text).compactMap { token in
            guard let kind = token.protected else { return nil }
            return ProtectedSpan(kind: kind, text: String(text[token.range]), range: token.range)
        }
    }

    /// Protected spans of `source` that `polished` does not contain as many times as `source` does.
    ///
    /// Counts each distinct span text. For a text that appears `n` times in the source and `m` times in
    /// the polished result, the last `n - m` source occurrences are reported, in source order. Nothing is
    /// added back into the polished text.
    public static func missing(source: String, polished: String) -> [ProtectedSpan] {
        let sourceSpans = spans(in: source)
        var seen: [String: Int] = [:]
        var result: [ProtectedSpan] = []
        for span in sourceSpans {
            let occurrence = seen[span.text, default: 0]
            seen[span.text] = occurrence + 1
            if occurrence >= occurrences(of: span.text, in: polished) {
                result.append(span)
            }
        }
        return result
    }

    /// Non-overlapping verbatim occurrences of `needle` in `haystack` that are not embedded inside
    /// a longer ASCII identifier (so pluralizing `user_id` into `user_ids` or turning `PROJ-12` into
    /// `PROJ-123` is detected as missing, while trailing punctuation like `@alice.` still matches).
    static func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty, let firstChar = needle.first, let lastChar = needle.last else { return 0 }
        let checkLeadingBoundary = isIdent(firstChar)
        let checkTrailingBoundary = isIdent(lastChar)
        var count = 0
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            let leadingOK: Bool
            if checkLeadingBoundary, range.lowerBound > haystack.startIndex {
                leadingOK = !isIdent(haystack[haystack.index(before: range.lowerBound)])
            } else {
                leadingOK = true
            }
            let trailingOK: Bool
            if checkTrailingBoundary, range.upperBound < haystack.endIndex {
                trailingOK = !isIdent(haystack[range.upperBound])
            } else {
                trailingOK = true
            }
            if leadingOK && trailingOK {
                count += 1
                searchStart = range.upperBound
            } else {
                searchStart = haystack.index(after: range.lowerBound)
            }
        }
        return count
    }

    /// The end of the protected span starting at `index`, or `nil` if none starts there.
    public static func end(in text: String, from index: String.Index) -> String.Index? {
        match(in: text, from: index)?.end
    }

    /// The protected span starting at `index`, with its kind, or `nil` if none starts there.
    static func match(in text: String, from index: String.Index) -> (end: String.Index, kind: ProtectedSpan.Kind)? {
        if let end = redactionPlaceholder(in: text, from: index) { return (end, .redactionPlaceholder) }
        if let end = backtick(in: text, from: index) { return (end, .backtickCode) }
        if let end = url(in: text, from: index) { return (end, .url) }
        if let end = email(in: text, from: index) { return (end, .email) }
        if let end = jira(in: text, from: index) { return (end, .jiraKey) }
        if let end = gitlabMR(in: text, from: index) { return (end, .gitlabMergeRequest) }
        if let end = prefixedMR(in: text, from: index) { return (end, .prefixedMergeRequest) }
        if let end = githubNumber(in: text, from: index) { return (end, .githubNumber) }
        if let end = mention(in: text, from: index) { return (end, .mention) }
        if let end = identifier(in: text, from: index) {
            let token = text[index..<end]
            if token.contains("_") {
                let screaming = token.allSatisfy { $0 == "_" || ($0.isASCII && ($0.isUppercase || $0.isNumber)) }
                return (end, screaming ? .screamingSnake : .snakeCase)
            }
            return (end, .camelOrPascal)
        }
        return nil
    }

    private static func redactionPlaceholder(in text: String, from index: String.Index) -> String.Index? {
        guard text[index...].hasPrefix("{{") else { return nil }
        let bodyStart = text.index(index, offsetBy: 2)
        guard bodyStart < text.endIndex, isASCIIUpper(text[bodyStart]) else { return nil }
        var cursor = text.index(after: bodyStart)
        var length = 1
        while cursor < text.endIndex, length < 48 {
            let ch = text[cursor]
            if isASCIIUpperOrDigit(ch) || ch == "_" {
                cursor = text.index(after: cursor)
                length += 1
            } else {
                break
            }
        }
        guard length >= 3, text[cursor...].hasPrefix("}}") else { return nil }
        return text.index(cursor, offsetBy: 2)
    }

    private static func backtick(in text: String, from index: String.Index) -> String.Index? {
        guard text[index] == "`" else { return nil }
        var cursor = text.index(after: index)
        while cursor < text.endIndex, text[cursor] != "`", text[cursor] != "\n" {
            cursor = text.index(after: cursor)
        }
        guard cursor < text.endIndex, text[cursor] == "`", cursor > text.index(after: index) else { return nil }
        return text.index(after: cursor)
    }

    private static let urlTrailingPunctuation: Set<Character> = [
        ".", ",", ";", ":", "!", "?", "'", "\"",
        "。", "，", "；", "：", "！", "？", "、", "」", "』", "》", "）", "】",
    ]

    private static let mentionTrailingPunctuation: Set<Character> = [
        ".", ",", ":", ")", "]", "}",
    ]

    private static func url(in text: String, from index: String.Index) -> String.Index? {
        let rest = text[index...]
        let prefix: String
        if rest.hasPrefix("https://") {
            prefix = "https://"
        } else if rest.hasPrefix("http://") {
            prefix = "http://"
        } else {
            return nil
        }
        var cursor = text.index(index, offsetBy: prefix.count)
        let start = cursor
        while cursor < text.endIndex, !text[cursor].isWhitespace {
            cursor = text.index(after: cursor)
        }
        while cursor > start {
            let prevIndex = text.index(before: cursor)
            let last = text[prevIndex]
            if urlTrailingPunctuation.contains(last) {
                cursor = prevIndex
                continue
            }
            if let open = matchingOpeningBracket(for: last) {
                let candidate = text[start..<cursor]
                let openCount = candidate.count { $0 == open }
                let closeCount = candidate.count { $0 == last }
                if closeCount > openCount {
                    cursor = prevIndex
                    continue
                }
            }
            break
        }
        return cursor > start ? cursor : nil
    }

    private static func matchingOpeningBracket(for closing: Character) -> Character? {
        switch closing {
        case ")": "("
        case "]": "["
        case "}": "{"
        default: nil
        }
    }

    private static func email(in text: String, from index: String.Index) -> String.Index? {
        var cursor = index
        guard read(text, from: &cursor, while: isEmailLocal) > index else { return nil }
        guard cursor < text.endIndex, text[cursor] == "@" else { return nil }
        cursor = text.index(after: cursor)
        let domainStart = cursor
        guard read(text, from: &cursor, while: isEmailDomain) > domainStart else { return nil }
        // Trim trailing sentence punctuation (e.g. "alice@example.com.") so the period stays separate.
        while cursor > domainStart, text[text.index(before: cursor)] == "." {
            cursor = text.index(before: cursor)
        }
        let domain = text[domainStart..<cursor]
        guard let lastDot = domain.lastIndex(of: "."), lastDot > domain.startIndex else { return nil }
        let tld = domain[domain.index(after: lastDot)...]
        guard tld.count >= 2, tld.allSatisfy(isASCIILetter), !domain.hasPrefix(".") else { return nil }
        return cursor
    }

    private static func jira(in text: String, from index: String.Index) -> String.Index? {
        var cursor = index
        guard cursor < text.endIndex, isASCIIUpper(text[cursor]) else { return nil }
        cursor = text.index(after: cursor)
        guard read(text, from: &cursor, while: isASCIIUpperOrDigit) > text.index(after: index) else { return nil }
        guard cursor < text.endIndex, text[cursor] == "-" else { return nil }
        cursor = text.index(after: cursor)
        let digits = cursor
        guard read(text, from: &cursor, while: isASCIIDigit) > digits else { return nil }
        return cursor
    }

    private static func gitlabMR(in text: String, from index: String.Index) -> String.Index? {
        guard text[index] == "!" else { return nil }
        var cursor = text.index(after: index)
        let digits = cursor
        guard read(text, from: &cursor, while: isASCIIDigit) > digits else { return nil }
        return cursor
    }

    private static func prefixedMR(in text: String, from index: String.Index) -> String.Index? {
        guard text[index...].hasPrefix("MR") else { return nil }
        var cursor = text.index(index, offsetBy: 2)
        if cursor < text.endIndex, text[cursor] == "!" {
            cursor = text.index(after: cursor)
        }
        let digits = cursor
        guard read(text, from: &cursor, while: isASCIIDigit) > digits else { return nil }
        return cursor
    }

    private static func githubNumber(in text: String, from index: String.Index) -> String.Index? {
        guard text[index] == "#" else { return nil }
        var cursor = text.index(after: index)
        let digits = cursor
        guard read(text, from: &cursor, while: isASCIIDigit) > digits else { return nil }
        return cursor
    }

    private static func mention(in text: String, from index: String.Index) -> String.Index? {
        guard text[index] == "@" else { return nil }
        var cursor = text.index(after: index)
        let name = cursor
        _ = read(text, from: &cursor, while: isMention)
        while cursor > name {
            let prevIndex = text.index(before: cursor)
            if mentionTrailingPunctuation.contains(text[prevIndex]) {
                cursor = prevIndex
            } else {
                break
            }
        }
        return cursor > name ? cursor : nil
    }

    private static func identifier(in text: String, from index: String.Index) -> String.Index? {
        guard isASCIILetter(text[index]) else { return nil }
        var cursor = index
        guard read(text, from: &cursor, while: isIdent) > index else { return nil }
        let token = text[index..<cursor]
        if token.contains("_") {
            return cursor
        }
        let scalars = Array(token)
        guard let upper = scalars.dropFirst().firstIndex(where: { $0.isASCII && $0.isUppercase }) else { return nil }
        guard scalars.index(after: upper) < scalars.endIndex else { return nil }
        return cursor
    }

    private static func read(
        _ text: String,
        from cursor: inout String.Index,
        while predicate: (Character) -> Bool
    ) -> String.Index {
        while cursor < text.endIndex, predicate(text[cursor]) {
            cursor = text.index(after: cursor)
        }
        return cursor
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        let value = scalar.value
        return (0x3400...0x4DBF).contains(value)
            || (0x4E00...0x9FFF).contains(value)
            || (0x3040...0x30FF).contains(value)
            || (0xAC00...0xD7AF).contains(value)
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        character.isASCII && character.isLetter
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    private static func isASCIIUpper(_ character: Character) -> Bool {
        character.isASCII && character.isUppercase
    }

    private static func isASCIIUpperOrDigit(_ character: Character) -> Bool {
        isASCIIUpper(character) || isASCIIDigit(character)
    }

    private static func isIdent(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
    }

    private static func isEmailLocal(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || ".%+-_".contains(character))
    }

    private static func isEmailDomain(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "." || character == "-")
    }

    private static func isMention(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "._-".contains(character))
    }
}
