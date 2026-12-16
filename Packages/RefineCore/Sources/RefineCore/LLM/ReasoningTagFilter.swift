import Foundation

/// Pure value-type streaming state machine that strips a single leading
/// `<think>...</think>`, `<thought>...</thought>`, or `<thinking>...</thinking>`
/// block (with optional leading whitespace) while passing through all subsequent
/// XML/HTML tags in the body intact.
public struct ReasoningTagFilter: Sendable, Equatable {
    private enum State: Equatable {
        case leading(buffer: String)
        case insideTag(closingTag: String, tail: String, discardLeadingBodyWhitespace: Bool)
        case trimPostTagWhitespace
        case passthrough
    }

    private struct TagPair {
        let open: String
        let close: String
    }

    private static let supportedTags: [TagPair] = [
        TagPair(open: "<think>", close: "</think>"),
        TagPair(open: "<thought>", close: "</thought>"),
        TagPair(open: "<thinking>", close: "</thinking>"),
    ]

    private var state: State = .leading(buffer: "")

    public init() {}

    public mutating func consume(_ chunk: String) -> String {
        guard !chunk.isEmpty else { return "" }
        var output = ""
        process(chunk, output: &output)
        return output
    }

    public mutating func finish() -> String {
        switch state {
        case .leading(let buffer):
            state = .passthrough
            return buffer
        case .insideTag:
            state = .passthrough
            return ""
        case .trimPostTagWhitespace, .passthrough:
            state = .passthrough
            return ""
        }
    }

    private mutating func process(_ incoming: String, output: inout String) {
        var remaining = incoming
        while !remaining.isEmpty {
            switch state {
            case .passthrough:
                output.append(remaining)
                return

            case .trimPostTagWhitespace:
                let stripped = dropLeadingWhitespace(remaining)
                if stripped.isEmpty {
                    return
                }
                state = .passthrough
                output.append(stripped)
                return

            case .leading(let buffer):
                let combined = buffer + remaining
                remaining = ""

                let trimmed = dropLeadingWhitespace(combined)
                if trimmed.isEmpty {
                    state = .leading(buffer: combined)
                    return
                }

                let lowerTrimmed = trimmed.lowercased()
                if let matched = Self.supportedTags.first(where: { lowerTrimmed.hasPrefix($0.open) }) {
                    let afterOpen = String(trimmed.dropFirst(matched.open.count))
                    state = .insideTag(closingTag: matched.close, tail: "", discardLeadingBodyWhitespace: true)
                    remaining = afterOpen
                    continue
                }

                // If trimmed is still a strict prefix of any supported opening tag, keep buffering.
                if Self.supportedTags.contains(where: { $0.open.hasPrefix(lowerTrimmed) }) {
                    state = .leading(buffer: combined)
                    return
                }

                // Confirmed non-tag body content: emit full buffer (including any leading whitespace) and go passthrough.
                state = .passthrough
                output.append(combined)
                return

            case .insideTag(let closingTag, let tail, _):
                let combined = tail + remaining
                remaining = ""

                if let range = combined.range(of: closingTag, options: .caseInsensitive) {
                    let afterClose = String(combined[range.upperBound...])
                    state = .trimPostTagWhitespace
                    remaining = afterClose
                    continue
                }

                let keepCount = max(0, closingTag.count - 1)
                let newTail = combined.count > keepCount ? String(combined.suffix(keepCount)) : combined
                state = .insideTag(closingTag: closingTag, tail: newTail, discardLeadingBodyWhitespace: true)
                return
            }
        }
    }

    private func dropLeadingWhitespace(_ text: String) -> String {
        guard let firstNonWhitespace = text.firstIndex(where: { !$0.isWhitespace }) else {
            return ""
        }
        return String(text[firstNonWhitespace...])
    }
}
