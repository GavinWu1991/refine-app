import Foundation

/// Streaming display state machine that prevents half-formed `{{...` placeholders from flickering
/// across SSE chunk boundaries, while replacing completed placeholders for the active display mode.
public struct RedactionStreamDisplayBuffer: Sendable {
    private static let maxPlaceholderLength = 64

    private let map: SessionRedactionMap
    private let mode: RedactionDisplayMode
    private var pending = ""

    public init(map: SessionRedactionMap, mode: RedactionDisplayMode = .masked) {
        self.map = map
        self.mode = mode
    }

    public mutating func append(_ delta: String) -> RedactionDisplayText {
        guard !delta.isEmpty else { return .empty }
        guard !map.isEmpty else { return RedactionDisplayText(text: delta, markUTF16Ranges: []) }
        pending.append(delta)
        return drain(flushAll: false)
    }

    public mutating func finish() -> RedactionDisplayText {
        guard !pending.isEmpty else { return .empty }
        return drain(flushAll: true)
    }

    private mutating func drain(flushAll: Bool) -> RedactionDisplayText {
        var output = ""
        var marks: [Range<Int>] = []
        var cursor = pending.startIndex

        while cursor < pending.endIndex {
            if let openIndex = pending[cursor...].firstIndex(of: "{") {
                if openIndex > cursor {
                    output.append(contentsOf: pending[cursor..<openIndex])
                }
                let remaining = pending[openIndex...]

                if remaining.count == 1 {
                    if flushAll {
                        output.append("{")
                        cursor = pending.endIndex
                    } else {
                        pending = String(remaining)
                        return RedactionDisplayText(text: output, markUTF16Ranges: marks)
                    }
                    break
                }

                if !remaining.hasPrefix("{{") {
                    output.append("{")
                    cursor = pending.index(after: openIndex)
                    continue
                }

                let bodyStart = pending.index(openIndex, offsetBy: 2)
                var scan = bodyStart
                var validBody = true
                var closedEnd: String.Index?

                while scan < pending.endIndex {
                    if pending[scan...].hasPrefix("}}") {
                        closedEnd = pending.index(scan, offsetBy: 2)
                        break
                    }
                    let ch = pending[scan]
                    let isAllowed = ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == " " || ch == "-" || ch == "\t")
                    if !isAllowed {
                        validBody = false
                        break
                    }
                    let currentLength = pending.distance(from: openIndex, to: scan) + 1
                    if currentLength >= Self.maxPlaceholderLength {
                        validBody = false
                        break
                    }
                    scan = pending.index(after: scan)
                }

                if let closedEnd {
                    let candidate = String(pending[openIndex..<closedEnd])
                    let body = pending[bodyStart..<pending.index(closedEnd, offsetBy: -2)]
                    let resolvedEntry = map.entries[candidate]
                        ?? RedactionEngine.canonicalPlaceholderKey(fromCandidateBody: body).flatMap { map.entries[$0] }
                    if let entry = resolvedEntry {
                        let replacement = mode == .original ? entry.originalText : entry.maskedDisplay
                        let start = output.utf16.count
                        output.append(replacement)
                        if mode == .original {
                            let end = output.utf16.count
                            if start < end {
                                marks.append(start..<end)
                            }
                        }
                    } else {
                        output.append(candidate)
                    }
                    cursor = closedEnd
                    continue
                }

                if validBody && !flushAll {
                    pending = String(remaining)
                    return RedactionDisplayText(text: output, markUTF16Ranges: marks)
                }

                output.append("{{")
                cursor = bodyStart
            } else {
                output.append(contentsOf: pending[cursor...])
                cursor = pending.endIndex
            }
        }

        pending = ""
        return RedactionDisplayText(text: output, markUTF16Ranges: marks)
    }
}
