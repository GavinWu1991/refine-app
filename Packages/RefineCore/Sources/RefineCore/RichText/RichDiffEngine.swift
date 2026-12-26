import Foundation

public enum RichDiffSegment: Sendable, Equatable {
    case wordChange(WordChange)
    case lockedAttachment(RichAttachmentAnchor)
}

public enum RichDiffEngine {
    public static func diff(original: RichDocumentIR, polished: RichDocumentIR) -> [RichDiffSegment] {
        var segments: [RichDiffSegment] = []
        let maxBlocks = max(original.blocks.count, polished.blocks.count)

        for index in 0..<maxBlocks {
            if index > 0 {
                segments.append(.wordChange(.equal("\n")))
            }
            let origSpans = index < original.blocks.count ? original.blocks[index].spans : []
            let polSpans = index < polished.blocks.count ? polished.blocks[index].spans : []
            segments.append(contentsOf: diffSpans(original: origSpans, polished: polSpans))
        }
        return segments
    }

    public static func apply(_ mode: DiffDisplayMode, to segments: [RichDiffSegment]) -> [RichDiffSegment] {
        switch mode {
        case .full:
            return segments
        case .insertsOnly:
            return segments.compactMap { segment in
                switch segment {
                case let .wordChange(change):
                    switch change {
                    case let .equal(text): return .wordChange(.equal(text))
                    case let .insert(text): return .wordChange(.insert(text))
                    case .delete: return nil
                    case let .move(text): return .wordChange(.equal(text))
                    }
                case .lockedAttachment:
                    return segment
                }
            }
        case .clean:
            return segments.compactMap { segment in
                switch segment {
                case let .wordChange(change):
                    switch change {
                    case let .equal(text), let .insert(text), let .move(text):
                        return .wordChange(.equal(text))
                    case .delete:
                        return nil
                    }
                case .lockedAttachment:
                    return segment
                }
            }
        }
    }

    private static func diffSpans(original: [RichSpan], polished: [RichSpan]) -> [RichDiffSegment] {
        let origParts = splitByAttachments(original)
        let polParts = splitByAttachments(polished)

        var segments: [RichDiffSegment] = []
        let count = max(origParts.count, polParts.count)
        for i in 0..<count {
            let origPart = i < origParts.count ? origParts[i] : .text("")
            let polPart = i < polParts.count ? polParts[i] : .text("")
            switch (origPart, polPart) {
            case let (.attachment(anchor), _), let (_, .attachment(anchor)):
                segments.append(.lockedAttachment(anchor))
            case let (.text(origText), .text(polText)):
                let wordDiff = WordDiffEngine.diff(original: origText, polished: polText)
                segments.append(contentsOf: wordDiff.changes.map { .wordChange($0) })
            }
        }
        return segments
    }

    private enum SpanRun {
        case text(String)
        case attachment(RichAttachmentAnchor)
    }

    private static func splitByAttachments(_ spans: [RichSpan]) -> [SpanRun] {
        var runs: [SpanRun] = []
        var buffer = ""

        func flush() {
            if !buffer.isEmpty {
                runs.append(.text(buffer))
                buffer = ""
            }
        }

        func walk(_ list: [RichSpan]) {
            for span in list {
                switch span {
                case let .text(str, _):
                    buffer += str
                case let .link(node):
                    walk(node.children)
                case let .attachment(anchor):
                    flush()
                    runs.append(.attachment(anchor))
                }
            }
        }

        walk(spans)
        flush()
        return runs
    }
}
