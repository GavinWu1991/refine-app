import Foundation

/// Streaming display state machine that prevents half-formed `{{...` placeholders from flickering
/// across SSE chunk boundaries, while replacing completed placeholders with masked display forms.
public struct RedactionStreamDisplayBuffer: Sendable {
    private static let maxPlaceholderLength = 52

    private let map: SessionRedactionMap
    private var pending = ""

    public init(map: SessionRedactionMap) {
        self.map = map
    }

    public mutating func append(_ delta: String) -> String {
        guard !delta.isEmpty else { return "" }
        guard !map.isEmpty else { return delta }
        pending.append(delta)
        return drain(flushAll: false)
    }

    public mutating func finish() -> String {
        guard !pending.isEmpty else { return "" }
        return drain(flushAll: true)
    }

    private mutating func drain(flushAll: Bool) -> String {
        var output = ""
        var cursor = pending.startIndex

        while cursor < pending.endIndex {
            if let openIndex = pending[cursor...].firstIndex(of: "{") {
                if openIndex > cursor {
                    output.append(contentsOf: pending[cursor..<openIndex])
                }
                let remaining = pending[openIndex...]

                // Single trailing "{" at end of chunk: wait for next chunk unless flushing.
                if remaining.count == 1 {
                    if flushAll {
                        output.append("{")
                        cursor = pending.endIndex
                    } else {
                        pending = String(remaining)
                        return output
                    }
                    break
                }

                // Not a "{{" prefix: emit single "{" and continue scanning.
                if !remaining.hasPrefix("{{") {
                    output.append("{")
                    cursor = pending.index(after: openIndex)
                    continue
                }

                // We have "{{". Scan up to maxPlaceholderLength for closing "}}".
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
                    let isAllowed = ch.isASCII && (ch.isUppercase || ch.isNumber || ch == "_")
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
                    if let entry = map.entries[candidate] {
                        output.append(entry.maskedDisplay)
                    } else {
                        output.append(candidate)
                    }
                    cursor = closedEnd
                    continue
                }

                if validBody && !flushAll {
                    // Incomplete but still plausible placeholder at chunk boundary: hold in pending.
                    pending = String(remaining)
                    return output
                }

                // Invalid placeholder or flushAll: emit "{{" as plain text and advance past it.
                output.append("{{")
                cursor = bodyStart
            } else {
                output.append(contentsOf: pending[cursor...])
                cursor = pending.endIndex
            }
        }

        pending = ""
        return output
    }
}
