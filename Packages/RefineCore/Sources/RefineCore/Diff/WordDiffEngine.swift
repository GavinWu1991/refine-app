import Foundation

public enum WordChange: Sendable, Equatable {
    case equal(String)
    case insert(String)
    case delete(String)
    case move(String)

    public var text: String {
        switch self {
        case .equal(let value), .insert(let value), .delete(let value), .move(let value):
            value
        }
    }
}

public struct WordDiff: Sendable, Equatable {
    public var changes: [WordChange]

    public init(changes: [WordChange]) {
        self.changes = changes
    }
}

public enum WordDiffEngine {
    public static func diff(original: String, polished: String) -> WordDiff {
        let originalTokens = tokenize(original)
        let polishedTokens = tokenize(polished)
        let difference = polishedTokens.difference(from: originalTokens).inferringMoves()
        return WordDiff(changes: linearChanges(original: originalTokens, polished: polishedTokens, difference: difference))
    }

    public static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            if let end = protectedEnd(in: text, from: index), end > index {
                tokens.append(String(text[index..<end]))
                index = end
                continue
            }
            let character = text[index]
            if character.isWhitespace {
                let start = index
                index = text[index...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
                tokens.append(String(text[start..<index]))
                continue
            }
            if isCJK(character) {
                tokens.append(String(character))
                index = text.index(after: index)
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
                tokens.append(String(text[start..<index]))
                continue
            }
            tokens.append(String(character))
            index = text.index(after: index)
        }
        return tokens
    }
}

private extension CollectionDifference.Change {
    var changeOffset: Int {
        switch self {
        case .insert(let offset, _, _), .remove(let offset, _, _):
            offset
        }
    }

    var associatedOffset: Int? {
        switch self {
        case .insert(_, _, let associated), .remove(_, _, let associated):
            associated
        }
    }
}

private extension WordDiffEngine {
    static func linearChanges(
        original: [String],
        polished: [String],
        difference: CollectionDifference<String>
    ) -> [WordChange] {
        let removals = Dictionary(uniqueKeysWithValues: difference.removals.map { ($0.changeOffset, $0) })
        let insertions = Dictionary(uniqueKeysWithValues: difference.insertions.map { ($0.changeOffset, $0) })
        var changes: [WordChange] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < original.count || newIndex < polished.count {
            let before = (oldIndex, newIndex)
            if oldIndex < original.count, let removal = removals[oldIndex], removal.associatedOffset == nil {
                changes.append(.delete(original[oldIndex]))
                oldIndex += 1
                continue
            }
            if newIndex < polished.count, let insertion = insertions[newIndex] {
                if insertion.associatedOffset == nil {
                    changes.append(.insert(polished[newIndex]))
                } else {
                    changes.append(.move(polished[newIndex]))
                }
                newIndex += 1
                continue
            }
            if oldIndex < original.count, removals[oldIndex]?.associatedOffset != nil {
                oldIndex += 1
                continue
            }
            if oldIndex < original.count, newIndex < polished.count {
                changes.append(.equal(original[oldIndex]))
                oldIndex += 1
                newIndex += 1
                continue
            }
            if before == (oldIndex, newIndex) {
                if oldIndex < original.count {
                    changes.append(.delete(original[oldIndex]))
                    oldIndex += 1
                } else if newIndex < polished.count {
                    changes.append(.insert(polished[newIndex]))
                    newIndex += 1
                }
            }
        }
        return changes
    }

    private static func protectedEnd(in text: String, from index: String.Index) -> String.Index? {
        if let end = backtick(in: text, from: index) { return end }
        if let end = url(in: text, from: index) { return end }
        if let end = email(in: text, from: index) { return end }
        if let end = jira(in: text, from: index) { return end }
        if let end = gitlabMR(in: text, from: index) { return end }
        if let end = prefixedMR(in: text, from: index) { return end }
        if let end = githubNumber(in: text, from: index) { return end }
        if let end = mention(in: text, from: index) { return end }
        if let end = identifier(in: text, from: index) { return end }
        return nil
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
        return cursor > start ? cursor : nil
    }

    private static func email(in text: String, from index: String.Index) -> String.Index? {
        var cursor = index
        guard read(text, from: &cursor, while: isEmailLocal) > index else { return nil }
        guard cursor < text.endIndex, text[cursor] == "@" else { return nil }
        cursor = text.index(after: cursor)
        let domainStart = cursor
        guard read(text, from: &cursor, while: isEmailDomain) > domainStart else { return nil }
        let domain = text[domainStart..<cursor]
        guard domain.contains("."), !domain.hasPrefix("."), !domain.hasSuffix(".") else { return nil }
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
        guard read(text, from: &cursor, while: isMention) > name else { return nil }
        return cursor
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
