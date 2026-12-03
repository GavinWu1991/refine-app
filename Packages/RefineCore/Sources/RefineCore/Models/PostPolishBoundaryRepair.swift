import Foundation

/// Deterministic post-polish cleaner executed only after normal stream completion (never on cancel).
public enum PostPolishBoundaryRepair {
    private static let quotePairs: [(open: Character, close: Character, symmetric: Bool)] = [
        ("\"", "\"", true),
        ("“", "”", false),
        ("'", "'", true),
        ("‘", "’", false),
    ]

    /// Strips accidental outer code fences or paired quotes when absent in `original`, aligns
    /// internal line endings with `original`, and trims extraneous trailing blank lines.
    public static func repair(original: String, polished: String) -> String {
        guard !polished.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return polished
        }

        let trimmedOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        var working = polished.trimmingCharacters(in: .whitespacesAndNewlines)

        if let strippedFence = stripOuterCodeFence(from: working, originalTrimmed: trimmedOriginal) {
            working = strippedFence.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let strippedQuotes = stripOuterPairedQuotes(from: working, originalTrimmed: trimmedOriginal) {
            working = strippedQuotes.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !working.isEmpty else {
            return polished
        }

        let style = LineEndingStyle.detect(in: original)
        let lf = working
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return style == .crlf ? lf.replacingOccurrences(of: "\n", with: "\r\n") : lf
    }

    private static func stripOuterCodeFence(from text: String, originalTrimmed: String) -> String? {
        guard !originalTrimmed.hasPrefix("```") else { return nil }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 3 else { return nil }
        let first = lines[0].trimmingCharacters(in: .whitespaces)
        let last = lines[lines.count - 1].trimmingCharacters(in: .whitespaces)
        guard first.hasPrefix("```"), last == "```" else { return nil }

        let innerLines = lines[1..<(lines.count - 1)]
        // Guard against stripping two separate fenced blocks ("```a```\n...\n```b```").
        let hasIntermediateFence = innerLines.contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("```")
        }
        guard !hasIntermediateFence else { return nil }

        let inner = innerLines.joined(separator: "\n")
        return inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : inner
    }

    private static func stripOuterPairedQuotes(from text: String, originalTrimmed: String) -> String? {
        guard text.count >= 2, let first = text.first, let last = text.last else { return nil }
        for pair in quotePairs where first == pair.open && last == pair.close {
            if originalTrimmed.first == pair.open && originalTrimmed.last == pair.close {
                return nil
            }
            let inner = String(text.dropFirst().dropLast())
            guard !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            if pair.symmetric {
                // Avoid stripping `"a" and "b"` where an unescaped matching quote closes early.
                if containsUnescaped(pair.open, in: inner) {
                    return nil
                }
            } else {
                // Avoid stripping `“a” 和 “b”` where depth drops to zero before the end.
                if !isSingleOuterPair(inner: inner, open: pair.open, close: pair.close) {
                    return nil
                }
            }
            return inner
        }
        return nil
    }

    private static func containsUnescaped(_ quote: Character, in text: String) -> Bool {
        var escaped = false
        for ch in text {
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
                continue
            }
            if ch == quote {
                return true
            }
        }
        return false
    }

    private static func isSingleOuterPair(inner: String, open: Character, close: Character) -> Bool {
        var depth = 1
        for ch in inner {
            if ch == open {
                depth += 1
            } else if ch == close {
                depth -= 1
                if depth == 0 {
                    return false
                }
            }
        }
        return depth == 1
    }
}
