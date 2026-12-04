import Foundation

public enum PolishSkipReason: String, Sendable, Equatable {
    case protectedOnly
    case trivialAck
    case modelApproved
    case noSubstantiveDiff
}

public enum SkipPrecheck {
    public static func evaluate(
        source: String,
        targetLocale: String?,
        forceRewrite: Bool,
        enabled: Bool
    ) -> PolishSkipReason? {
        if !enabled || forceRewrite || isTranslation(targetLocale) {
            return nil
        }
        if isTrivialAcknowledgement(source) {
            return .trivialAck
        }
        if isProtectedOnly(source) {
            return .protectedOnly
        }
        return nil
    }

    private static func isTranslation(_ targetLocale: String?) -> Bool {
        guard let trimmed = targetLocale?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return false
        }
        return trimmed != "keep"
    }

    private static func isTrivialAcknowledgement(_ source: String) -> Bool {
        var text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = text.last, last == "." || last == "!" {
            text.removeLast()
        }
        let folded = text.lowercased()
        return folded == "lgtm" || folded == "ack" || folded == "sgtm" || folded == "+1" || folded == "done" || folded == "thanks"
    }

    private static func isProtectedOnly(_ source: String) -> Bool {
        let meaningful = ProtectedSpanLexer.tokens(in: source).filter { token in
            if token.protected != nil { return true }
            let text = String(source[token.range])
            return text.contains { !$0.isWhitespace }
        }
        guard !meaningful.isEmpty else { return false }
        return meaningful.allSatisfy { $0.protected != nil }
    }
}
