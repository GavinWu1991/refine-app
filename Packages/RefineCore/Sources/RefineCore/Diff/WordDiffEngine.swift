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

    /// True when every token is `equal`, i.e. the rewrite made no visible change.
    public var isUnchanged: Bool {
        changes.allSatisfy { change in
            if case .equal = change { return true }
            return false
        }
    }
}

public enum WordDiffEngine {
    public static func diff(original: String, polished: String) -> WordDiff {
        if original == polished {
            return WordDiff(changes: tokenize(original).map { .equal($0) })
        }
        let normalizedOriginal = TextBoundaryNormalizer.normalizeForDiff(original)
        let normalizedPolished = TextBoundaryNormalizer.normalizeForDiff(polished)
        let originalTokens = tokenize(normalizedOriginal)
        let polishedTokens = tokenize(normalizedPolished)
        let difference = polishedTokens.difference(from: originalTokens).inferringMoves()
        return WordDiff(changes: linearChanges(original: originalTokens, polished: polishedTokens, difference: difference))
    }

    /// Splits text into diff tokens. Protected spans (see `ProtectedSpanLexer`) stay whole.
    public static func tokenize(_ text: String) -> [String] {
        ProtectedSpanLexer.tokens(in: text).map { String(text[$0.range]) }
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
}
