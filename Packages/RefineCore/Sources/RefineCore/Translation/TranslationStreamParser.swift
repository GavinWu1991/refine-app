import Foundation

public struct TranslationStreamParser: Sendable {
    private enum SectionState {
        case preamble
        case meaning
        case items
    }

    private static let meaningMarker = "[SECTION:MEANING]"
    private static let itemsMarker = "[SECTION:ITEMS]"

    private var state: SectionState = .preamble
    private var sawMeaningMarker = false
    private var rawFullText = ""
    private var lineBuffer = ""

    public private(set) var meaningText = ""
    public private(set) var items: [TranslationExpressionItem] = []

    public init() {}

    public mutating func append(_ delta: String) {
        guard !delta.isEmpty else { return }
        rawFullText.append(delta)
        lineBuffer.append(delta)

        while let newlineIndex = lineBuffer.firstIndex(of: "\n") {
            let line = String(lineBuffer[..<newlineIndex])
            lineBuffer.removeSubrange(...newlineIndex)
            processCompleteLine(line)
        }

        // Stream live partial text only when in `.meaning` and not potentially starting a `[SECTION:` tag.
        if state == .meaning, !lineBuffer.isEmpty {
            let trimmedPrefix = lineBuffer.trimmingCharacters(in: .whitespaces)
            if !"[SECTION:".hasPrefix(trimmedPrefix) && !trimmedPrefix.hasPrefix("[SECTION:") {
                meaningText.append(lineBuffer)
                lineBuffer.removeAll(keepingCapacity: true)
            }
        }
    }

    public mutating func finish() -> (meaningText: String, items: [TranslationExpressionItem], usedUnstructuredFallback: Bool) {
        if !lineBuffer.isEmpty {
            processCompleteLine(lineBuffer)
            lineBuffer.removeAll()
        }

        let trimmedMeaning = meaningText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sawMeaningMarker {
            let fallback = rawFullText
                .replacingOccurrences(of: Self.meaningMarker, with: "")
                .replacingOccurrences(of: Self.itemsMarker, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (fallback, [], true)
        }

        return (trimmedMeaning, items, false)
    }

    private mutating func processCompleteLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == Self.meaningMarker {
            sawMeaningMarker = true
            state = .meaning
            return
        }
        if trimmed == Self.itemsMarker {
            state = .items
            return
        }

        switch state {
        case .preamble:
            break
        case .meaning:
            if !meaningText.isEmpty && !meaningText.hasSuffix("\n") {
                meaningText.append("\n")
            } else if meaningText.isEmpty && trimmed.isEmpty {
                return
            }
            meaningText.append(line)
            meaningText.append("\n")
        case .items:
            if let item = Self.parseItemLine(trimmed) {
                items.append(item)
            }
        }
    }

    private static func parseItemLine(_ trimmed: String) -> TranslationExpressionItem? {
        guard !trimmed.isEmpty else { return nil }
        var body = trimmed
        if body.hasPrefix("- ") {
            body = String(body.dropFirst(2))
        } else if body.hasPrefix("* ") {
            body = String(body.dropFirst(2))
        }
        let parts = body.components(separatedBy: "::")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return nil
        }
        let example = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : nil
        return TranslationExpressionItem(
            id: "item-\(parts[0].lowercased())-\(parts[1].count)",
            expression: parts[0],
            explanation: parts[1],
            example: example
        )
    }
}
