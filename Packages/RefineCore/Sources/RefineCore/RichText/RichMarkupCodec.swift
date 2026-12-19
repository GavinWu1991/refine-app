import Foundation

public enum RichMarkupError: Error, Sendable, Equatable {
    case malformed(String)
}

public enum RichMarkupCodec {
    public static func encode(_ document: RichDocumentIR) -> String {
        var lines: [String] = []
        var index = 0
        while index < document.blocks.count {
            switch document.blocks[index] {
            case .unorderedListItem:
                var items: [String] = []
                while index < document.blocks.count,
                      case let .unorderedListItem(_, spans) = document.blocks[index] {
                    items.append("<li>\(encodeSpans(spans))</li>")
                    index += 1
                }
                lines.append("<ul>\(items.joined())</ul>")
            case .orderedListItem:
                var items: [String] = []
                while index < document.blocks.count,
                      case let .orderedListItem(_, _, spans) = document.blocks[index] {
                    items.append("<li>\(encodeSpans(spans))</li>")
                    index += 1
                }
                lines.append("<ol>\(items.joined())</ol>")
            case let .paragraph(spans):
                lines.append("<p>\(encodeSpans(spans))</p>")
                index += 1
            case let .heading(level, spans):
                let clamped = min(max(level, 1), 6)
                lines.append("<h\(clamped)>\(encodeSpans(spans))</h\(clamped)>")
                index += 1
            case let .blockquote(spans):
                lines.append("<blockquote>\(encodeSpans(spans))</blockquote>")
                index += 1
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func decode(_ markup: String, original: RichDocumentIR) throws -> RichDocumentIR {
        let trimmed = markup.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw RichMarkupError.malformed("输出为空")
        }

        let originalAttachments = Dictionary(
            original.allAttachments.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let originalLinks = Dictionary(
            original.allLinks.map { ($0.id, $0.url) },
            uniquingKeysWith: { first, _ in first }
        )

        var parser = MarkupParser(
            source: trimmed,
            originalAttachments: originalAttachments,
            originalLinks: originalLinks
        )
        let blocks = try parser.parseBlocks()
        guard !blocks.isEmpty else {
            throw RichMarkupError.malformed("未解析到有效段落结构")
        }
        return RichDocumentIR(blocks: blocks, sourceFormat: original.sourceFormat)
    }

    // MARK: - Encoding Helpers

    private static func encodeSpans(_ spans: [RichSpan]) -> String {
        spans.map { encodeSpan($0) }.joined()
    }

    private static func encodeSpan(_ span: RichSpan) -> String {
        switch span {
        case let .text(text, styles):
            var out = escapeXML(text)
            if styles.contains(.inlineCode) { out = "<code>\(out)</code>" }
            if styles.contains(.strikethrough) { out = "<s>\(out)</s>" }
            if styles.contains(.italic) { out = "<i>\(out)</i>" }
            if styles.contains(.bold) { out = "<b>\(out)</b>" }
            return out
        case let .link(node):
            let escapedID = escapeAttribute(node.id)
            return "<a data-id=\"\(escapedID)\">\(encodeSpans(node.children))</a>"
        case let .attachment(anchor):
            let escapedID = escapeAttribute(anchor.id)
            return "<att id=\"\(escapedID)\"/>"
        }
    }

    private static func escapeXML(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.append(ch)
            }
        }
        return out
    }

    private static func escapeAttribute(_ text: String) -> String {
        escapeXML(text).replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Strict Markup Parser

    private struct MarkupParser {
        private let source: String
        private var index: String.Index
        private let originalAttachments: [String: RichAttachmentAnchor]
        private let originalLinks: [String: String]
        private var paragraphIndex = 0

        init(
            source: String,
            originalAttachments: [String: RichAttachmentAnchor],
            originalLinks: [String: String]
        ) {
            self.source = source
            self.index = source.startIndex
            self.originalAttachments = originalAttachments
            self.originalLinks = originalLinks
        }

        mutating func parseBlocks() throws -> [RichBlock] {
            var blocks: [RichBlock] = []
            skipWhitespace()

            while index < source.endIndex {
                if peekChar() != "<" {
                    let text = try readTextUntil("<")
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(.paragraph(spans: [.text(unescapeXML(text), styles: [])]))
                        paragraphIndex += 1
                    }
                    skipWhitespace()
                    continue
                }

                let token = try readTag()
                if token.isClosing {
                    throw RichMarkupError.malformed("意外的闭合标签 </\(token.name)>")
                }
                if token.isSelfClosing {
                    if token.name == "att" {
                        let anchor = try makeAttachment(from: token)
                        blocks.append(.paragraph(spans: [.attachment(anchor)]))
                        paragraphIndex += 1
                        skipWhitespace()
                        continue
                    }
                    throw RichMarkupError.malformed("不支持顶层自闭合标签 <\(token.name)/>")
                }

                switch token.name {
                case "p":
                    let spans = try parseSpans(untilClosing: "p", activeStyles: [])
                    blocks.append(.paragraph(spans: spans))
                    paragraphIndex += 1
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    let level = Int(String(token.name.dropFirst())) ?? 1
                    let spans = try parseSpans(untilClosing: token.name, activeStyles: [])
                    blocks.append(.heading(level: level, spans: spans))
                    paragraphIndex += 1
                case "blockquote":
                    let spans = try parseSpans(untilClosing: "blockquote", activeStyles: [])
                    blocks.append(.blockquote(spans: spans))
                    paragraphIndex += 1
                case "ul":
                    let items = try parseListItems(container: "ul", ordered: false)
                    blocks.append(contentsOf: items)
                case "ol":
                    let items = try parseListItems(container: "ol", ordered: true)
                    blocks.append(contentsOf: items)
                default:
                    throw RichMarkupError.malformed("不允许的块级标签 <\(token.name)>")
                }
                skipWhitespace()
            }

            return blocks
        }

        private mutating func parseListItems(container: String, ordered: Bool) throws -> [RichBlock] {
            var blocks: [RichBlock] = []
            var itemNumber = 1
            skipWhitespace()

            while index < source.endIndex {
                let token = try readTag()
                if token.isClosing {
                    if token.name == container {
                        return blocks
                    }
                    throw RichMarkupError.malformed("列表闭合标签不匹配：预期 </\(container)>，实际 </\(token.name)>")
                }
                guard !token.isSelfClosing, token.name == "li" else {
                    throw RichMarkupError.malformed("<\(container)> 内只允许 <li>")
                }
                let spans = try parseSpans(untilClosing: "li", activeStyles: [])
                if ordered {
                    blocks.append(.orderedListItem(index: itemNumber, depth: 0, spans: spans))
                    itemNumber += 1
                } else {
                    blocks.append(.unorderedListItem(depth: 0, spans: spans))
                }
                paragraphIndex += 1
                skipWhitespace()
            }

            throw RichMarkupError.malformed("未闭合的列表标签 <\(container)>")
        }

        private mutating func parseSpans(
            untilClosing closingTag: String,
            activeStyles: RichInlineStyles,
            insideLink: Bool = false
        ) throws -> [RichSpan] {
            var spans: [RichSpan] = []

            while index < source.endIndex {
                if peekChar() != "<" {
                    let raw = try readTextUntil("<")
                    let unescaped = unescapeXML(raw)
                    if !unescaped.isEmpty {
                        spans.append(.text(unescaped, styles: activeStyles))
                    }
                    continue
                }

                let token = try readTag()
                if token.isClosing {
                    if token.name == closingTag {
                        return spans
                    }
                    throw RichMarkupError.malformed("标签未正确闭合：预期 </\(closingTag)>，实际 </\(token.name)>")
                }

                if token.isSelfClosing {
                    guard token.name == "att" else {
                        throw RichMarkupError.malformed("不允许的自闭合标签 <\(token.name)/>")
                    }
                    let anchor = try makeAttachment(from: token)
                    spans.append(.attachment(anchor))
                    continue
                }

                switch token.name {
                case "b", "strong":
                    let inner = try parseSpans(untilClosing: token.name, activeStyles: activeStyles.union(.bold), insideLink: insideLink)
                    spans.append(contentsOf: inner)
                case "i", "em":
                    let inner = try parseSpans(untilClosing: token.name, activeStyles: activeStyles.union(.italic), insideLink: insideLink)
                    spans.append(contentsOf: inner)
                case "s", "del":
                    let inner = try parseSpans(untilClosing: token.name, activeStyles: activeStyles.union(.strikethrough), insideLink: insideLink)
                    spans.append(contentsOf: inner)
                case "code":
                    let inner = try parseSpans(untilClosing: token.name, activeStyles: activeStyles.union(.inlineCode), insideLink: insideLink)
                    spans.append(contentsOf: inner)
                case "a":
                    guard !insideLink else {
                        throw RichMarkupError.malformed("不允许嵌套 <a> 标签")
                    }
                    guard let linkID = token.attributes["data-id"], !linkID.isEmpty else {
                        throw RichMarkupError.malformed("<a> 标签缺少 data-id 属性")
                    }
                    let children = try parseSpans(untilClosing: "a", activeStyles: activeStyles, insideLink: true)
                    let url = originalLinks[linkID] ?? ""
                    spans.append(.link(RichLinkNode(id: linkID, url: url, children: children)))
                default:
                    throw RichMarkupError.malformed("不允许的行内标签 <\(token.name)>")
                }
            }

            throw RichMarkupError.malformed("缺少闭合标签 </\(closingTag)>")
        }

        private func makeAttachment(from token: TagToken) throws -> RichAttachmentAnchor {
            guard let id = token.attributes["id"], !id.isEmpty else {
                throw RichMarkupError.malformed("<att/> 缺少 id 属性")
            }
            if let existing = originalAttachments[id] {
                return RichAttachmentAnchor(
                    id: existing.id,
                    kind: existing.kind,
                    previewLabel: existing.previewLabel,
                    displaySize: existing.displaySize,
                    paragraphIndex: paragraphIndex
                )
            }
            return RichAttachmentAnchor(
                id: id,
                kind: .unknown,
                previewLabel: id,
                displaySize: nil,
                paragraphIndex: paragraphIndex
            )
        }

        // MARK: - Lexer Primitives

        private struct TagToken {
            var name: String
            var attributes: [String: String]
            var isClosing: Bool
            var isSelfClosing: Bool
        }

        private func peekChar() -> Character? {
            index < source.endIndex ? source[index] : nil
        }

        private mutating func skipWhitespace() {
            while index < source.endIndex, source[index].isWhitespace {
                index = source.index(after: index)
            }
        }

        private mutating func readTextUntil(_ delimiter: Character) throws -> String {
            let start = index
            while index < source.endIndex, source[index] != delimiter {
                index = source.index(after: index)
            }
            return String(source[start..<index])
        }

        private mutating func readTag() throws -> TagToken {
            guard index < source.endIndex, source[index] == "<" else {
                throw RichMarkupError.malformed("预期标签起始 '<'")
            }
            index = source.index(after: index)
            guard let closeAngle = source[index...].firstIndex(of: ">") else {
                throw RichMarkupError.malformed("标签缺少结束 '>'")
            }
            let rawInside = String(source[index..<closeAngle]).trimmingCharacters(in: .whitespacesAndNewlines)
            index = source.index(after: closeAngle)

            guard !rawInside.isEmpty else {
                throw RichMarkupError.malformed("空标签 <>")
            }

            var body = rawInside
            var isClosing = false
            var isSelfClosing = false

            if body.hasPrefix("/") {
                isClosing = true
                body = String(body.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if body.hasSuffix("/") {
                isSelfClosing = true
                body = String(body.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let parts = splitTagParts(body)
            guard let rawName = parts.first, !rawName.isEmpty else {
                throw RichMarkupError.malformed("无法识别的标签 <\(rawInside)>")
            }
            let name = rawName.lowercased()
            var attributes: [String: String] = [:]
            for attrToken in parts.dropFirst() {
                if let eq = attrToken.firstIndex(of: "=") {
                    let key = String(attrToken[..<eq]).lowercased()
                    var val = String(attrToken[attrToken.index(after: eq)...])
                    if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                        val = String(val.dropFirst().dropLast())
                    }
                    attributes[key] = unescapeXML(val)
                }
            }
            return TagToken(name: name, attributes: attributes, isClosing: isClosing, isSelfClosing: isSelfClosing)
        }

        private func splitTagParts(_ body: String) -> [String] {
            var parts: [String] = []
            var current = ""
            var inQuotes: Character?
            for ch in body {
                if let quote = inQuotes {
                    current.append(ch)
                    if ch == quote {
                        inQuotes = nil
                    }
                } else if ch == "\"" || ch == "'" {
                    inQuotes = ch
                    current.append(ch)
                } else if ch.isWhitespace {
                    if !current.isEmpty {
                        parts.append(current)
                        current = ""
                    }
                } else {
                    current.append(ch)
                }
            }
            if !current.isEmpty {
                parts.append(current)
            }
            return parts
        }

        private func unescapeXML(_ text: String) -> String {
            text
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
    }
}
