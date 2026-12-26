import Foundation
import RefineCore

func runRichTextChecks() {
    richDocumentIRSummaryAndFlags()
    richMarkupCodecRoundTripAndEscaping()
    richMarkupCodecRejectsMalformedMarkup()
    richRedactionBridgeSkipsURLsAndAttachments()
    richPromptIncludesPreservationRules()
    richIntegrityVerifierChecksAllInvariants()
    richDiffEngineKeepsLockedAttachments()
}

private func sampleRichDocument() -> RichDocumentIR {
    let att1 = RichAttachmentAnchor(
        id: "A1",
        kind: .image,
        previewLabel: "图片 #1",
        displaySize: RichAttachmentSize(width: 320, height: 180),
        paragraphIndex: 0
    )
    let link1 = RichLinkNode(
        id: "L1",
        url: "https://example.com/secret-path?token=123",
        children: [.text("查看发布文档", styles: [.bold])]
    )
    return RichDocumentIR(
        blocks: [
            .paragraph(spans: [
                .text("请", styles: []),
                .link(link1),
                .text("并核对 ", styles: []),
                .attachment(att1),
                .text("。", styles: []),
            ]),
            .unorderedListItem(depth: 0, spans: [
                .text("联系 ", styles: [.italic]),
                .text("alice@example.com", styles: [.inlineCode]),
                .text(" 或访问 https://status.example.com/v1", styles: []),
            ]),
        ],
        sourceFormat: .rtfd
    )
}

private func richDocumentIRSummaryAndFlags() {
    let doc = sampleRichDocument()
    expect(doc.hasRichContent, "sample doc has rich content")
    expect(doc.hasPolishableText, "sample doc has polishable text")
    expect(doc.attachmentCount == 1, "attachment count is 1")
    expect(doc.linkCount == 1, "link count is 1")
    expect(doc.plainTextSummary.contains("[图片]"), "summary uses [图片] placeholder")
    expect(doc.plainTextSummary.contains("查看发布文档"), "summary keeps link anchor text")
    expect(!doc.plainTextSummary.contains("secret-path"), "summary hides underlying href")

    let plainOnly = RichDocumentIR(
        blocks: [.paragraph(spans: [.text("hello world", styles: [])])],
        sourceFormat: .rtf
    )
    expect(!plainOnly.hasRichContent, "plain paragraph is not rich content")

    let imageOnly = RichDocumentIR(
        blocks: [.paragraph(spans: [.attachment(RichAttachmentAnchor(
            id: "A1",
            kind: .image,
            previewLabel: "图片 #1",
            paragraphIndex: 0
        ))])],
        sourceFormat: .rtfd
    )
    expect(imageOnly.hasRichContent, "image-only doc has rich content")
    expect(!imageOnly.hasPolishableText, "image-only doc has no polishable text")

    let removed = doc.removingAttachment(id: "A1")
    expect(removed.attachmentCount == 0, "removingAttachment drops A1")
}

private func richMarkupCodecRoundTripAndEscaping() {
    let doc = RichDocumentIR(
        blocks: [
            .heading(level: 2, spans: [.text("Title <1> & \"2\"", styles: [.bold])]),
            .paragraph(spans: [
                .text("Click ", styles: []),
                .link(RichLinkNode(id: "L1", url: "https://refine.app", children: [.text("here", styles: [.italic])])),
                .text(" ", styles: []),
                .attachment(RichAttachmentAnchor(id: "A1", kind: .image, previewLabel: "图片 #1", paragraphIndex: 1)),
            ]),
            .orderedListItem(index: 1, depth: 0, spans: [.text("item", styles: [.inlineCode])]),
        ],
        sourceFormat: .html
    )

    let encoded = RichMarkupCodec.encode(doc)
    expect(encoded.contains("<h2><b>Title &lt;1&gt; &amp; \"2\"</b></h2>"), "escapes XML text")
    expect(encoded.contains("<a data-id=\"L1\"><i>here</i></a>"), "encodes link with data-id only")
    expect(!encoded.contains("https://refine.app"), "href never enters encoded LLM markup")
    expect(encoded.contains("<att id=\"A1\"/>"), "encodes attachment anchor")
    expect(encoded.contains("<ol><li><code>item</code></li></ol>"), "encodes ordered list")

    do {
        let decoded = try RichMarkupCodec.decode(encoded, original: doc)
        expect(decoded == doc, "markup codec round-trips cleanly")
    } catch {
        expect(false, "round-trip decode threw \(error)")
    }
}

private func richMarkupCodecRejectsMalformedMarkup() {
    let doc = sampleRichDocument()
    let malformedCases = [
        "",
        "<p><b>unclosed</p>",
        "<p><script>alert(1)</script></p>",
        "<p><a>missing id</a></p>",
        "<p><att/></p>",
    ]
    for bad in malformedCases {
        do {
            _ = try RichMarkupCodec.decode(bad, original: doc)
            expect(false, "malformed case should throw: \(bad)")
        } catch {
            // Expected
        }
    }
}

private func richRedactionBridgeSkipsURLsAndAttachments() {
    let doc = RichDocumentIR(
        blocks: [
            .paragraph(spans: [
                .text("Contact alice.chen@example.com via ", styles: []),
                .link(RichLinkNode(
                    id: "L1",
                    url: "https://internal.corp/user/bob@example.com",
                    children: [.text("bob@example.com", styles: [])]
                )),
                .text(" ", styles: []),
                .attachment(RichAttachmentAnchor(id: "A1", kind: .image, previewLabel: "图片 #1", paragraphIndex: 0)),
            ])
        ],
        sourceFormat: .html
    )

    let prefs = RedactionPreferences(isEnabled: true, emailMode: .redact)
    let redacted = RichRedactionBridge.redact(doc, preferences: prefs)
    expect(redacted.hasRedactions, "emails in visible text are redacted")
    expect(redacted.document.allLinks.first?.url == "https://internal.corp/user/bob@example.com", "href URL is never redacted")
    expect(redacted.document.allAttachments.count == 1, "attachment anchor preserved")
    expect(!redacted.document.plainTextSummary.contains("alice.chen@example.com"), "redacted summary hides email")

    let outcome = RichRedactionBridge.restore(redacted.document, using: redacted.map)
    if case let .restored(restoredDoc) = outcome {
        expect(restoredDoc == doc, "redaction bridge restores exact original document")
    } else {
        expect(false, "redaction restore should succeed")
    }
}

private func richPromptIncludesPreservationRules() {
    let composed = StylePromptComposer.compose(
        style: .builtInFormal,
        source: "<p>Hello <att id=\"A1\"/></p>",
        richTextMode: true
    )
    expect(composed.systemPrompt.contains("<att id=\"A#\"/>"), "richTextMode appends richTextRule")
    expect(composed.systemPrompt.contains("<a data-id=\"L#\">"), "richTextRule protects link IDs")

    let plain = StylePromptComposer.compose(style: .builtInFormal, source: "Hello", richTextMode: false)
    expect(!plain.systemPrompt.contains("<att id=\"A#\"/>"), "plain mode omits richTextRule")
}

private func richIntegrityVerifierChecksAllInvariants() {
    let doc = sampleRichDocument()
    let validMarkup = """
    <p>请<a data-id="L1"><b>查看发布文档</b></a>并核对<att id="A1"/>。</p>
    <ul><li><i>联系</i> <code>alice@example.com</code> 或访问 https://status.example.com/v1</li></ul>
    """
    expect(RichIntegrityVerifier.verify(original: doc, candidateMarkup: validMarkup).isValid, "valid markup passes")

    let missingAtt = """
    <p>请<a data-id="L1"><b>查看发布文档</b></a>并核对。</p>
    <ul><li><i>联系</i> <code>alice@example.com</code> 或访问 https://status.example.com/v1</li></ul>
    """
    let rMissingAtt = RichIntegrityVerifier.verify(original: doc, candidateMarkup: missingAtt)
    expect(rMissingAtt.violations.contains(.missingAttachment(id: "A1")), "detects missing attachment")

    let dupAtt = """
    <p>请<a data-id="L1"><b>查看发布文档</b></a> <att id="A1"/> <att id="A1"/>。</p>
    <ul><li>https://status.example.com/v1</li></ul>
    """
    let rDupAtt = RichIntegrityVerifier.verify(original: doc, candidateMarkup: dupAtt)
    expect(rDupAtt.violations.contains(.duplicateAttachment(id: "A1")), "detects duplicate attachment")

    let movedAtt = """
    <p>请<a data-id="L1"><b>查看发布文档</b></a>。</p>
    <ul><li><att id="A1"/> https://status.example.com/v1</li></ul>
    """
    let rMovedAtt = RichIntegrityVerifier.verify(original: doc, candidateMarkup: movedAtt)
    expect(
        rMovedAtt.violations.contains(.movedAttachmentParagraph(id: "A1", expectedParagraph: 0, actualParagraph: 1)),
        "detects moved attachment paragraph"
    )

    let missingLink = """
    <p>请查看发布文档 <att id="A1"/>。</p>
    <ul><li>https://status.example.com/v1</li></ul>
    """
    let rMissingLink = RichIntegrityVerifier.verify(original: doc, candidateMarkup: missingLink)
    expect(rMissingLink.violations.contains(.missingLink(id: "L1")), "detects missing link")

    let fabricatedLink = """
    <p>请<a data-id="L1"><b>查看</b></a> <a data-id="L99">x</a> <att id="A1"/>。</p>
    <ul><li>https://status.example.com/v1</li></ul>
    """
    let rFabLink = RichIntegrityVerifier.verify(original: doc, candidateMarkup: fabricatedLink)
    expect(rFabLink.violations.contains(.fabricatedLink(id: "L99")), "detects fabricated link")

    let alteredBareURL = """
    <p>请<a data-id="L1"><b>查看</b></a> <att id="A1"/>。</p>
    <ul><li>https://status.example.com/v2</li></ul>
    """
    let rAlteredURL = RichIntegrityVerifier.verify(original: doc, candidateMarkup: alteredBareURL)
    expect(
        rAlteredURL.violations.contains(.missingProtectedSpan(span: "https://status.example.com/v1")),
        "detects altered bare URL"
    )
}

private func richDiffEngineKeepsLockedAttachments() {
    let orig = RichDocumentIR(
        blocks: [.paragraph(spans: [
            .text("hello ", styles: []),
            .attachment(RichAttachmentAnchor(id: "A1", kind: .image, previewLabel: "图片 #1", paragraphIndex: 0)),
            .text(" world", styles: []),
        ])],
        sourceFormat: .rtfd
    )
    let pol = RichDocumentIR(
        blocks: [.paragraph(spans: [
            .text("hi ", styles: []),
            .attachment(RichAttachmentAnchor(id: "A1", kind: .image, previewLabel: "图片 #1", paragraphIndex: 0)),
            .text(" world", styles: []),
        ])],
        sourceFormat: .rtfd
    )
    let segments = RichDiffEngine.diff(original: orig, polished: pol)
    expect(
        segments.contains {
            if case let .lockedAttachment(anchor) = $0 { return anchor.id == "A1" }
            return false
        },
        "diff engine preserves locked attachment segment"
    )
    expect(
        segments.contains {
            if case .wordChange(.insert) = $0 { return true }
            return false
        } && segments.contains {
            if case .wordChange(.delete) = $0 { return true }
            return false
        },
        "diff engine emits insert and delete highlights"
    )

    let insertsOnly = RichDiffEngine.apply(.insertsOnly, to: segments)
    expect(
        !insertsOnly.contains {
            if case .wordChange(.delete) = $0 { return true }
            return false
        },
        "insertsOnly drops deletions"
    )
    expect(
        insertsOnly.contains {
            if case .wordChange(.insert) = $0 { return true }
            return false
        } && insertsOnly.contains {
            if case let .lockedAttachment(anchor) = $0 { return anchor.id == "A1" }
            return false
        },
        "insertsOnly keeps insertions and locked attachments"
    )

    let clean = RichDiffEngine.apply(.clean, to: segments)
    expect(
        !clean.contains {
            switch $0 {
            case .wordChange(.insert), .wordChange(.delete), .wordChange(.move):
                return true
            default:
                return false
            }
        } && clean.contains {
            if case let .lockedAttachment(anchor) = $0 { return anchor.id == "A1" }
            return false
        },
        "clean mode keeps only equal text and locked attachments"
    )
}
