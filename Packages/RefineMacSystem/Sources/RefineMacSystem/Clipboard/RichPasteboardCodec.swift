import AppKit
import Foundation
import RefineCore

public enum RichPasteboardCodec {
    private static let rtfdType = NSPasteboard.PasteboardType("com.apple.flat-rtfd")
    private static let htmlType = NSPasteboard.PasteboardType.html
    private static let rtfType = NSPasteboard.PasteboardType.rtf

    @MainActor
    public static func decodeFromPasteboard(_ pasteboard: NSPasteboard = .general) -> (document: RichDocumentIR, context: RichAssetContext)? {
        if let rtfdData = pasteboard.data(forType: rtfdType),
           let attributed = try? NSAttributedString(
               data: rtfdData,
               options: [.documentType: NSAttributedString.DocumentType.rtfd],
               documentAttributes: nil
           ) {
            return decodeAttributedString(attributed, format: .rtfd)
        }

        if let htmlData = pasteboard.data(forType: htmlType),
           let htmlString = String(data: htmlData, encoding: .utf8),
           let decoded = decodeHTML(htmlString) {
            return decoded
        }

        if let rtfData = pasteboard.data(forType: rtfType),
           let attributed = try? NSAttributedString(
               data: rtfData,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ) {
            return decodeAttributedString(attributed, format: .rtf)
        }

        return nil
    }

    @MainActor
    public static func encodeToPasteboardPayload(
        document: RichDocumentIR,
        context: RichAssetContext?
    ) -> RichPasteboardPayload {
        let htmlString = renderCleanHTML(document: document, context: context)
        let htmlData = htmlString.data(using: .utf8)

        let attributed = renderAttributedString(document: document, context: context)
        let rtfData = try? attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rtfdData: Data?
        if document.attachmentCount > 0 {
            rtfdData = try? attributed.data(
                from: NSRange(location: 0, length: attributed.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]
            )
        } else {
            rtfdData = nil
        }

        return RichPasteboardPayload(
            rtfdData: rtfdData,
            rtfData: rtfData,
            htmlData: htmlData,
            plainText: document.plainTextSummary
        )
    }

    // MARK: - NSAttributedString -> RichDocumentIR

    @MainActor
    private static func decodeAttributedString(
        _ attributed: NSAttributedString,
        format: RichSourceFormat
    ) -> (document: RichDocumentIR, context: RichAssetContext)? {
        let fullString = attributed.string as NSString
        guard fullString.length > 0 else { return nil }

        var blocks: [RichBlock] = []
        var attachments: [String: RichAssetPayload] = [:]
        var links: [String: String] = [:]
        var attachmentCounter = 0
        var linkCounter = 0

        var location = 0
        var paragraphIndex = 0

        while location < fullString.length {
            let lineRange = fullString.paragraphRange(for: NSRange(location: location, length: 0))
            let trimmedLength = trimmedParagraphLength(in: fullString, range: lineRange)
            let contentRange = NSRange(location: lineRange.location, length: trimmedLength)

            let spans = extractSpans(
                from: attributed,
                range: contentRange,
                paragraphIndex: paragraphIndex,
                attachments: &attachments,
                links: &links,
                attachmentCounter: &attachmentCounter,
                linkCounter: &linkCounter
            )

            let block = classifyAttributedBlock(
                attributed: attributed,
                range: contentRange,
                spans: spans
            )
            blocks.append(block)
            paragraphIndex += 1
            location = NSMaxRange(lineRange)
        }

        let doc = RichDocumentIR(blocks: blocks, sourceFormat: format)
        guard doc.hasRichContent else { return nil }
        let context = RichAssetContext(attachments: attachments, links: links)
        return (doc, context)
    }

    @MainActor
    private static func trimmedParagraphLength(in string: NSString, range: NSRange) -> Int {
        var length = range.length
        while length > 0 {
            let ch = string.character(at: range.location + length - 1)
            if ch == 10 || ch == 13 {
                length -= 1
            } else {
                break
            }
        }
        return length
    }

    @MainActor
    private static func classifyAttributedBlock(
        attributed: NSAttributedString,
        range: NSRange,
        spans: [RichSpan]
    ) -> RichBlock {
        guard range.length > 0,
              let style = attributed.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        else {
            return .paragraph(spans: spans)
        }

        if let list = style.textLists.last {
            let marker = list.markerFormat.rawValue.lowercased()
            let depth = max(0, style.textLists.count - 1)
            if marker.contains("decimal") || marker.contains("alpha") || marker.contains("roman") {
                return .orderedListItem(index: max(1, list.startingItemNumber), depth: depth, spans: spans)
            }
            return .unorderedListItem(depth: depth, spans: spans)
        }

        if style.headerLevel > 0 {
            return .heading(level: min(max(style.headerLevel, 1), 6), spans: spans)
        }

        return .paragraph(spans: spans)
    }

    @MainActor
    private static func extractSpans(
        from attributed: NSAttributedString,
        range: NSRange,
        paragraphIndex: Int,
        attachments: inout [String: RichAssetPayload],
        links: inout [String: String],
        attachmentCounter: inout Int,
        linkCounter: inout Int
    ) -> [RichSpan] {
        guard range.length > 0 else { return [] }
        var spans: [RichSpan] = []

        attributed.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            if let attachment = attrs[.attachment] as? NSTextAttachment {
                attachmentCounter += 1
                let id = "A\(attachmentCounter)"
                let (kind, label, rawData, thumbData, ext) = inspectAttachment(attachment, index: attachmentCounter)
                let size: RichAttachmentSize?
                if attachment.bounds.size.width > 0, attachment.bounds.size.height > 0 {
                    size = RichAttachmentSize(
                        width: Double(attachment.bounds.size.width),
                        height: Double(attachment.bounds.size.height)
                    )
                } else {
                    size = nil
                }
                let anchor = RichAttachmentAnchor(
                    id: id,
                    kind: kind,
                    previewLabel: label,
                    displaySize: size,
                    paragraphIndex: paragraphIndex
                )
                attachments[id] = RichAssetPayload(
                    anchorID: id,
                    kind: kind,
                    previewLabel: label,
                    displaySize: size,
                    rawData: rawData,
                    thumbnailData: thumbData,
                    fileExtension: ext
                )
                spans.append(.attachment(anchor))
                return
            }

            let rawText = (attributed.string as NSString)
                .substring(with: subRange)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
            guard !rawText.isEmpty else { return }

            let styles = inlineStyles(from: attrs)
            if let urlValue = attrs[.link] {
                let urlString: String
                if let url = urlValue as? URL {
                    urlString = url.absoluteString
                } else if let str = urlValue as? String {
                    urlString = str
                } else {
                    urlString = ""
                }
                if !urlString.isEmpty {
                    linkCounter += 1
                    let linkID = "L\(linkCounter)"
                    links[linkID] = urlString
                    spans.append(.link(RichLinkNode(id: linkID, url: urlString, children: [.text(rawText, styles: styles)])))
                    return
                }
            }

            spans.append(.text(rawText, styles: styles))
        }

        return spans
    }

    @MainActor
    private static func inspectAttachment(
        _ attachment: NSTextAttachment,
        index: Int
    ) -> (RichAttachmentKind, String, Data?, Data?, String?) {
        if let image = attachment.image {
            let tiff = image.tiffRepresentation
            let png = tiff.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
            return (.image, "图片 #\(index)", png ?? tiff, png ?? tiff, "png")
        }
        if let wrapper = attachment.fileWrapper {
            let filename = wrapper.preferredFilename ?? wrapper.filename ?? "附件 #\(index)"
            let ext = (filename as NSString).pathExtension.lowercased()
            let data = wrapper.regularFileContents
            if ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff"].contains(ext),
               let data,
               let image = NSImage(data: data) {
                let thumb = image.tiffRepresentation.flatMap {
                    NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
                } ?? data
                return (.image, "图片 #\(index)", data, thumb, ext)
            }
            if ["m4a", "mp3", "wav", "aac"].contains(ext) {
                return (.audio, filename, data, nil, ext)
            }
            return (.file, filename, data, nil, ext.isEmpty ? nil : ext)
        }
        if let data = attachment.contents, let image = NSImage(data: data) {
            let thumb = image.tiffRepresentation.flatMap {
                NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
            } ?? data
            return (.image, "图片 #\(index)", data, thumb, "png")
        }
        return (.unknown, "附件 #\(index)", attachment.contents, nil, nil)
    }

    private static func inlineStyles(from attrs: [NSAttributedString.Key: Any]) -> RichInlineStyles {
        var styles: RichInlineStyles = []
        if let font = attrs[.font] as? NSFont {
            let traits = NSFontManager.shared.traits(of: font)
            if traits.contains(.boldFontMask) { styles.insert(.bold) }
            if traits.contains(.italicFontMask) { styles.insert(.italic) }
            if traits.contains(.fixedPitchFontMask) { styles.insert(.inlineCode) }
        }
        if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
            styles.insert(.strikethrough)
        }
        return styles
    }

    // MARK: - Lightweight HTML Decoder

    @MainActor
    private static func decodeHTML(_ html: String) -> (document: RichDocumentIR, context: RichAssetContext)? {
        guard let htmlData = html.data(using: .utf8),
              let attributed = try? NSAttributedString(
                  data: htmlData,
                  options: [
                      .documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue,
                  ],
                  documentAttributes: nil
              )
        else {
            return nil
        }
        return decodeAttributedString(attributed, format: .html)
    }

    // MARK: - Renderers (Clean HTML & NSAttributedString)

    private static func renderCleanHTML(document: RichDocumentIR, context: RichAssetContext?) -> String {
        var lines: [String] = []
        var index = 0
        while index < document.blocks.count {
            switch document.blocks[index] {
            case .unorderedListItem:
                var items: [String] = []
                while index < document.blocks.count,
                      case let .unorderedListItem(_, spans) = document.blocks[index] {
                    items.append("<li>\(renderHTMLSpans(spans, context: context))</li>")
                    index += 1
                }
                lines.append("<ul>\(items.joined())</ul>")
            case .orderedListItem:
                var items: [String] = []
                while index < document.blocks.count,
                      case let .orderedListItem(_, _, spans) = document.blocks[index] {
                    items.append("<li>\(renderHTMLSpans(spans, context: context))</li>")
                    index += 1
                }
                lines.append("<ol>\(items.joined())</ol>")
            case let .paragraph(spans):
                lines.append("<p>\(renderHTMLSpans(spans, context: context))</p>")
                index += 1
            case let .heading(level, spans):
                let clamped = min(max(level, 1), 6)
                lines.append("<h\(clamped)>\(renderHTMLSpans(spans, context: context))</h\(clamped)>")
                index += 1
            case let .blockquote(spans):
                lines.append("<blockquote>\(renderHTMLSpans(spans, context: context))</blockquote>")
                index += 1
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func renderHTMLSpans(_ spans: [RichSpan], context: RichAssetContext?) -> String {
        spans.map { span -> String in
            switch span {
            case let .text(text, styles):
                var out = escapeHTML(text)
                if styles.contains(.inlineCode) { out = "<code>\(out)</code>" }
                if styles.contains(.strikethrough) { out = "<s>\(out)</s>" }
                if styles.contains(.italic) { out = "<em>\(out)</em>" }
                if styles.contains(.bold) { out = "<strong>\(out)</strong>" }
                return out
            case let .link(node):
                let safeURL = escapeHTML(node.url)
                return "<a href=\"\(safeURL)\">\(renderHTMLSpans(node.children, context: context))</a>"
            case let .attachment(anchor):
                if let payload = context?.attachments[anchor.id] {
                    if let originalTag = payload.originalHTMLTag, !originalTag.isEmpty {
                        return originalTag
                    }
                    if payload.kind == .image, let data = payload.rawData ?? payload.thumbnailData {
                        let b64 = data.base64EncodedString()
                        let mime = payload.fileExtension == "jpg" || payload.fileExtension == "jpeg"
                            ? "image/jpeg"
                            : "image/png"
                        var sizeAttrs = ""
                        if let size = anchor.displaySize {
                            sizeAttrs = " width=\"\(Int(size.width))\" height=\"\(Int(size.height))\""
                        }
                        return "<img src=\"data:\(mime);base64,\(b64)\" alt=\"\(escapeHTML(anchor.previewLabel))\"\(sizeAttrs)/>"
                    }
                }
                return escapeHTML(anchor.summaryMarker)
            }
        }.joined()
    }

    @MainActor
    private static func renderAttributedString(
        document: RichDocumentIR,
        context: RichAssetContext?
    ) -> NSAttributedString {
        let output = NSMutableAttributedString()
        for (idx, block) in document.blocks.enumerated() {
            if idx > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
            let blockString = renderAttributedSpans(block.spans, context: context)
            output.append(blockString)
        }
        return output
    }

    @MainActor
    private static func renderAttributedSpans(
        _ spans: [RichSpan],
        context: RichAssetContext?
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for span in spans {
            switch span {
            case let .text(text, styles):
                let attrs = attributes(for: styles)
                result.append(NSAttributedString(string: text, attributes: attrs))
            case let .link(node):
                let child = renderAttributedSpans(node.children, context: context).mutableCopy() as? NSMutableAttributedString
                    ?? NSMutableAttributedString()
                if let url = URL(string: node.url), child.length > 0 {
                    child.addAttribute(.link, value: url, range: NSRange(location: 0, length: child.length))
                }
                result.append(child)
            case let .attachment(anchor):
                if let payload = context?.attachments[anchor.id],
                   let attachment = makeNSTextAttachment(from: payload, anchor: anchor) {
                    result.append(NSAttributedString(attachment: attachment))
                } else {
                    result.append(NSAttributedString(string: anchor.summaryMarker))
                }
            }
        }
        return result
    }

    @MainActor
    private static func makeNSTextAttachment(
        from payload: RichAssetPayload,
        anchor: RichAttachmentAnchor
    ) -> NSTextAttachment? {
        if payload.kind == .image, let data = payload.rawData ?? payload.thumbnailData,
           let image = NSImage(data: data) {
            let attachment = NSTextAttachment()
            attachment.image = image
            if let size = anchor.displaySize {
                attachment.bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            }
            return attachment
        }
        if let data = payload.rawData {
            let wrapper = FileWrapper(regularFileWithContents: data)
            wrapper.preferredFilename = payload.previewLabel
            return NSTextAttachment(fileWrapper: wrapper)
        }
        return nil
    }

    private static func attributes(for styles: RichInlineStyles) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [:]
        var font = styles.contains(.inlineCode)
            ? NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            : NSFont.systemFont(ofSize: NSFont.systemFontSize)
        if styles.contains(.bold) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        }
        if styles.contains(.italic) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        attrs[.font] = font
        if styles.contains(.strikethrough) {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return attrs
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
