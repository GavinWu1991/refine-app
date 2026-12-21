import Foundation

public struct RichRedactionResult: Sendable, Equatable {
    public var document: RichDocumentIR
    public var map: SessionRedactionMap
    public var totalRedactedCount: Int

    public var hasRedactions: Bool { !map.isEmpty }

    public init(document: RichDocumentIR, map: SessionRedactionMap, totalRedactedCount: Int) {
        self.document = document
        self.map = map
        self.totalRedactedCount = totalRedactedCount
    }
}

public enum RichRedactionRestoreOutcome: Sendable, Equatable {
    case restored(RichDocumentIR)
    case incompletePlaceholders(missing: [String], safeRedactedDocument: RichDocumentIR)
}

public enum RichRedactionBridge {
    private static let segmentDelimiter = "\n\u{2063}REFINE_SEG\u{2063}\n"

    public static func redact(
        _ document: RichDocumentIR,
        engine: RedactionEngine = RedactionEngine(),
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules = .empty,
        externalSpans: [ExternalRedactionSpan] = []
    ) -> RichRedactionResult {
        guard preferences.isEnabled else {
            return RichRedactionResult(document: document, map: .empty, totalRedactedCount: 0)
        }

        var segments: [String] = []
        collectTextSegments(in: document, into: &segments)
        guard !segments.isEmpty else {
            return RichRedactionResult(document: document, map: .empty, totalRedactedCount: 0)
        }

        let joined = segments.joined(separator: segmentDelimiter)
        let result = engine.redact(
            joined,
            preferences: preferences,
            customRules: customRules,
            externalSpans: externalSpans
        )

        guard result.hasRedactions else {
            return RichRedactionResult(document: document, map: .empty, totalRedactedCount: 0)
        }

        let redactedSegments = result.redactedText.components(separatedBy: segmentDelimiter)
        guard redactedSegments.count == segments.count else {
            // Fallback: return unchanged if a detector unexpectedly consumed a delimiter.
            return RichRedactionResult(document: document, map: .empty, totalRedactedCount: 0)
        }

        var cursor = 0
        let updatedDoc = replaceTextSegments(in: document) { _ in
            defer { cursor += 1 }
            return redactedSegments[cursor]
        }

        return RichRedactionResult(
            document: updatedDoc,
            map: result.map,
            totalRedactedCount: result.totalRedactedCount
        )
    }

    public static func restore(
        _ document: RichDocumentIR,
        engine: RedactionEngine = RedactionEngine(),
        using map: SessionRedactionMap
    ) -> RichRedactionRestoreOutcome {
        guard !map.isEmpty else {
            return .restored(document)
        }

        var segments: [String] = []
        collectTextSegments(in: document, into: &segments)
        let joined = segments.joined(separator: segmentDelimiter)

        switch engine.restore(joined, using: map) {
        case let .restored(restoredJoined):
            let restoredSegments = restoredJoined.components(separatedBy: segmentDelimiter)
            guard restoredSegments.count == segments.count else {
                return .incompletePlaceholders(missing: [], safeRedactedDocument: document)
            }
            var cursor = 0
            let restoredDoc = replaceTextSegments(in: document) { _ in
                defer { cursor += 1 }
                return restoredSegments[cursor]
            }
            return .restored(restoredDoc)
        case let .incompletePlaceholders(missing, _):
            let sanitizedDoc = replaceTextSegments(in: document) { segment in
                engine.maskedDisplayText(from: segment, using: map)
            }
            return .incompletePlaceholders(missing: missing, safeRedactedDocument: sanitizedDoc)
        }
    }

    // MARK: - Tree Traversal (skips RichAttachmentAnchor and RichLinkNode.url)

    private static func collectTextSegments(in document: RichDocumentIR, into segments: inout [String]) {
        for block in document.blocks {
            collectTextSegments(in: block.spans, into: &segments)
        }
    }

    private static func collectTextSegments(in spans: [RichSpan], into segments: inout [String]) {
        for span in spans {
            switch span {
            case let .text(string, _):
                segments.append(string)
            case let .link(node):
                collectTextSegments(in: node.children, into: &segments)
            case .attachment:
                break
            }
        }
    }

    private static func replaceTextSegments(
        in document: RichDocumentIR,
        transform: (String) -> String
    ) -> RichDocumentIR {
        var copy = document
        copy.blocks = document.blocks.map { block in
            var updated = block
            updated.spans = replaceTextSegments(in: block.spans, transform: transform)
            return updated
        }
        return copy
    }

    private static func replaceTextSegments(
        in spans: [RichSpan],
        transform: (String) -> String
    ) -> [RichSpan] {
        spans.map { span in
            switch span {
            case let .text(string, styles):
                return .text(transform(string), styles: styles)
            case let .link(node):
                var updated = node
                updated.children = replaceTextSegments(in: node.children, transform: transform)
                return .link(updated)
            case .attachment:
                return span
            }
        }
    }
}
