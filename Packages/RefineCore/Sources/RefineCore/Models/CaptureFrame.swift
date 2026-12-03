import Foundation

/// Dominant line ending style in a captured selection.
public enum LineEndingStyle: String, Sendable, Equatable {
    case lf = "\n"
    case crlf = "\r\n"

    public static func detect(in text: String) -> LineEndingStyle {
        var crlfCount = 0
        var lfCount = 0
        for character in text {
            if character == "\r\n" {
                crlfCount += 1
            } else if character == "\n" {
                lfCount += 1
            }
        }
        return (crlfCount > 0 && crlfCount >= lfCount) ? .crlf : .lf
    }
}

/// Read-only structural frame extracted from the original selection to restore leading/trailing
/// whitespace, uniform line indentation, and line-ending style after polishing.
public struct CaptureFrame: Sendable, Equatable {
    public let leadingWhitespace: String
    public let uniformLineIndent: String
    public let lineEndingStyle: LineEndingStyle
    public let trailingWhitespace: String
    public let trailingNewlineCount: Int
    public let isWhitespaceOnly: Bool
    private let rawTrailing: String

    public var hasSingleTrailingNewline: Bool {
        trailingNewlineCount == 1
    }

    public static func extract(from original: String) -> CaptureFrame {
        let isWhitespaceOnly = original.allSatisfy(\.isWhitespace)
        let lineEndingStyle = LineEndingStyle.detect(in: original)
        let leadingWhitespace = String(original.prefix { $0.isWhitespace })
        let rawTrailing = String(original.reversed().prefix { $0.isWhitespace }.reversed())

        var trailingNewlineCount = 0
        var idx = rawTrailing.endIndex
        while idx > rawTrailing.startIndex {
            let prev = rawTrailing.index(before: idx)
            if rawTrailing[prev].isNewline {
                trailingNewlineCount += 1
                idx = prev
            } else {
                break
            }
        }
        let trailingWhitespace = String(rawTrailing[..<idx])
        let uniformLineIndent = Self.detectUniformLineIndent(in: original)

        return CaptureFrame(
            leadingWhitespace: leadingWhitespace,
            uniformLineIndent: uniformLineIndent,
            lineEndingStyle: lineEndingStyle,
            trailingWhitespace: trailingWhitespace,
            trailingNewlineCount: trailingNewlineCount,
            isWhitespaceOnly: isWhitespaceOnly,
            rawTrailing: rawTrailing
        )
    }

    /// Reapplies the captured whitespace, indentation, and line-ending frame around `cleanedPolished`.
    public func reapply(to cleanedPolished: String, isChromiumFamily: Bool = false) -> String {
        let trimmedBody = cleanedPolished.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isWhitespaceOnly else { return trimmedBody }

        var body = Self.normalizeLineEndings(trimmedBody, to: lineEndingStyle)
        if !uniformLineIndent.isEmpty {
            let separator = lineEndingStyle.rawValue
            var lines = body.components(separatedBy: separator)
            for index in 1..<lines.count {
                let line = lines[index]
                if !line.isEmpty && !line.hasPrefix(uniformLineIndent) {
                    lines[index] = uniformLineIndent + line
                }
            }
            body = lines.joined(separator: separator)
        }

        if isChromiumFamily && hasSingleTrailingNewline {
            let singleTrailing = trailingWhitespace + lineEndingStyle.rawValue
            return leadingWhitespace + body + singleTrailing
        }
        return leadingWhitespace + body + rawTrailing
    }

    private static func normalizeLineEndings(_ text: String, to style: LineEndingStyle) -> String {
        let lf = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        switch style {
        case .lf:
            return lf
        case .crlf:
            return lf.replacingOccurrences(of: "\n", with: "\r\n")
        }
    }

    private static func detectUniformLineIndent(in text: String) -> String {
        let lf = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let nonEmptyLines = lf
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard nonEmptyLines.count >= 2 else { return "" }

        let indents = nonEmptyLines.map { line in
            String(line.prefix { $0 == " " || $0 == "\t" })
        }
        guard var common = indents.first, !common.isEmpty else { return "" }
        for indent in indents.dropFirst() {
            while !common.isEmpty && !indent.hasPrefix(common) {
                common.removeLast()
            }
            if common.isEmpty { return "" }
        }
        return common
    }
}
