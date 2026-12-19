import Foundation

public enum RichSourceFormat: String, Sendable, Equatable, Hashable, Codable {
    case rtfd
    case html
    case rtf
}

public struct RichInlineStyles: OptionSet, Sendable, Equatable, Hashable, Codable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let bold = RichInlineStyles(rawValue: 1 << 0)
    public static let italic = RichInlineStyles(rawValue: 1 << 1)
    public static let strikethrough = RichInlineStyles(rawValue: 1 << 2)
    public static let inlineCode = RichInlineStyles(rawValue: 1 << 3)
}

public enum RichAttachmentKind: String, Sendable, Equatable, Hashable, Codable {
    case image
    case file
    case audio
    case embed
    case unknown
}

public struct RichAttachmentSize: Sendable, Equatable, Hashable, Codable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct RichAttachmentAnchor: Sendable, Equatable, Hashable, Codable {
    public var id: String
    public var kind: RichAttachmentKind
    public var previewLabel: String
    public var displaySize: RichAttachmentSize?
    public var paragraphIndex: Int

    public init(
        id: String,
        kind: RichAttachmentKind,
        previewLabel: String,
        displaySize: RichAttachmentSize? = nil,
        paragraphIndex: Int
    ) {
        self.id = id
        self.kind = kind
        self.previewLabel = previewLabel
        self.displaySize = displaySize
        self.paragraphIndex = paragraphIndex
    }

    public var summaryMarker: String {
        switch kind {
        case .image: return "[图片]"
        case .file, .audio, .embed, .unknown: return "[附件]"
        }
    }
}

public struct RichLinkNode: Sendable, Equatable, Hashable, Codable {
    public var id: String
    public var url: String
    public var children: [RichSpan]

    public init(id: String, url: String, children: [RichSpan]) {
        self.id = id
        self.url = url
        self.children = children
    }

    public var visibleText: String {
        children.map(\.plainTextSummary).joined()
    }
}

public enum RichSpan: Sendable, Equatable, Hashable, Codable {
    case text(String, styles: RichInlineStyles)
    case link(RichLinkNode)
    case attachment(RichAttachmentAnchor)

    public var plainTextSummary: String {
        switch self {
        case let .text(string, _):
            return string
        case let .link(node):
            return node.visibleText
        case let .attachment(anchor):
            return anchor.summaryMarker
        }
    }
}

public enum RichBlock: Sendable, Equatable, Hashable, Codable {
    case paragraph(spans: [RichSpan])
    case heading(level: Int, spans: [RichSpan])
    case unorderedListItem(depth: Int, spans: [RichSpan])
    case orderedListItem(index: Int, depth: Int, spans: [RichSpan])
    case blockquote(spans: [RichSpan])

    public var spans: [RichSpan] {
        get {
            switch self {
            case let .paragraph(spans),
                 let .heading(_, spans),
                 let .unorderedListItem(_, spans),
                 let .orderedListItem(_, _, spans),
                 let .blockquote(spans):
                return spans
            }
        }
        set {
            switch self {
            case .paragraph:
                self = .paragraph(spans: newValue)
            case let .heading(level, _):
                self = .heading(level: min(max(level, 1), 6), spans: newValue)
            case let .unorderedListItem(depth, _):
                self = .unorderedListItem(depth: max(depth, 0), spans: newValue)
            case let .orderedListItem(index, depth, _):
                self = .orderedListItem(index: max(index, 1), depth: max(depth, 0), spans: newValue)
            case .blockquote:
                self = .blockquote(spans: newValue)
            }
        }
    }

    public var plainTextSummary: String {
        spans.map(\.plainTextSummary).joined()
    }
}

public struct RichDocumentIR: Sendable, Equatable, Hashable, Codable {
    public var blocks: [RichBlock]
    public var sourceFormat: RichSourceFormat

    public init(blocks: [RichBlock], sourceFormat: RichSourceFormat) {
        self.blocks = blocks
        self.sourceFormat = sourceFormat
    }

    public var allAttachments: [RichAttachmentAnchor] {
        var result: [RichAttachmentAnchor] = []
        for block in blocks {
            collectAttachments(in: block.spans, into: &result)
        }
        return result
    }

    public var allLinks: [RichLinkNode] {
        var result: [RichLinkNode] = []
        for block in blocks {
            for span in block.spans {
                if case let .link(node) = span {
                    result.append(node)
                }
            }
        }
        return result
    }

    public var attachmentCount: Int {
        allAttachments.count
    }

    public var linkCount: Int {
        allLinks.count
    }

    public var hasRichContent: Bool {
        if attachmentCount > 0 || linkCount > 0 {
            return true
        }
        for block in blocks {
            switch block {
            case .paragraph(let spans):
                for span in spans {
                    switch span {
                    case let .text(_, styles) where !styles.isEmpty:
                        return true
                    case .link, .attachment:
                        return true
                    case .text:
                        continue
                    }
                }
            case .heading, .unorderedListItem, .orderedListItem, .blockquote:
                return true
            }
        }
        return false
    }

    public var hasPolishableText: Bool {
        for block in blocks {
            for span in block.spans {
                if spanHasPolishableText(span) {
                    return true
                }
            }
        }
        return false
    }

    public var plainTextSummary: String {
        blocks.map(\.plainTextSummary).joined(separator: "\n")
    }

    public func removingAttachment(id: String) -> RichDocumentIR {
        var copy = self
        copy.blocks = blocks.map { block in
            var updated = block
            updated.spans = removeAttachment(id: id, from: block.spans)
            return updated
        }
        return copy
    }

    private func collectAttachments(in spans: [RichSpan], into result: inout [RichAttachmentAnchor]) {
        for span in spans {
            switch span {
            case let .attachment(anchor):
                result.append(anchor)
            case let .link(node):
                collectAttachments(in: node.children, into: &result)
            case .text:
                break
            }
        }
    }

    private func spanHasPolishableText(_ span: RichSpan) -> Bool {
        switch span {
        case let .text(string, _):
            return !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case let .link(node):
            return node.children.contains { spanHasPolishableText($0) }
        case .attachment:
            return false
        }
    }

    private func removeAttachment(id: String, from spans: [RichSpan]) -> [RichSpan] {
        var out: [RichSpan] = []
        for span in spans {
            switch span {
            case let .attachment(anchor):
                if anchor.id != id {
                    out.append(span)
                }
            case let .link(node):
                var updatedNode = node
                updatedNode.children = removeAttachment(id: id, from: node.children)
                out.append(.link(updatedNode))
            case .text:
                out.append(span)
            }
        }
        return out
    }
}
