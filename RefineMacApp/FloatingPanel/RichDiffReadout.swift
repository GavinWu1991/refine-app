import AppKit
import SwiftUI
import RefineCore

struct RichDiffReadout: View {
    let segments: [RichDiffSegment]
    var mode: DiffDisplayMode = .full
    var font: Font = RefineTheme.Font.candidateBody

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let filtered = RichDiffEngine.apply(mode, to: segments)
        let paragraphs = splitByNewlines(filtered)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, lineSegments in
                paragraphView(lineSegments)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func paragraphView(_ lineSegments: [RichDiffSegment]) -> some View {
        let hasAttachments = lineSegments.contains {
            if case .lockedAttachment = $0 { return true }
            return false
        }
        if hasAttachments {
            RunWrapLayout(lineSpacing: 4) {
                ForEach(Array(lineSegments.enumerated()), id: \.offset) { _, segment in
                    segmentRunView(segment)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(attributedParagraph(lineSegments))
                .font(font)
                .foregroundStyle(.primary)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func segmentRunView(_ segment: RichDiffSegment) -> some View {
        switch segment {
        case let .wordChange(change):
            Text(tokenAttributed(change))
                .font(font)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        case let .lockedAttachment(anchor):
            HStack(spacing: 4) {
                Image(systemName: anchor.kind == .image ? "photo.fill" : "paperclip")
                    .font(.system(size: 11, weight: .medium))
                Text(anchor.previewLabel)
                    .font(RefineTheme.Font.hint)
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        reduceTransparency
                            ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                            : AnyShapeStyle(.thinMaterial)
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 1)
            )
            .accessibilityLabel("已锁定附件：\(anchor.previewLabel)")
        }
    }

    private func attributedParagraph(_ lineSegments: [RichDiffSegment]) -> AttributedString {
        var result = AttributedString()
        for segment in lineSegments {
            if case let .wordChange(change) = segment {
                result += tokenAttributed(change)
            }
        }
        return result
    }

    private func tokenAttributed(_ change: WordChange) -> AttributedString {
        let wash = GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)
        var piece = AttributedString(change.text)
        piece.foregroundColor = .primary
        switch change {
        case .insert:
            piece.backgroundColor = .green.opacity(wash)
            piece.underlineStyle = .single
        case .delete:
            piece.backgroundColor = .red.opacity(wash)
            piece.strikethroughStyle = .single
        case .move:
            piece.backgroundColor = .orange.opacity(wash)
            piece.appKit.underlineStyle = [.single, .patternDash]
        case .equal:
            break
        }
        return piece
    }

    private func splitByNewlines(_ segments: [RichDiffSegment]) -> [[RichDiffSegment]] {
        var lines: [[RichDiffSegment]] = [[]]
        var coalescedText = ""
        var coalescedKind: String?

        func flushText() {
            guard !coalescedText.isEmpty, let kind = coalescedKind else { return }
            let change: WordChange
            switch kind {
            case "equal": change = .equal(coalescedText)
            case "insert": change = .insert(coalescedText)
            case "delete": change = .delete(coalescedText)
            default: change = .move(coalescedText)
            }
            lines[lines.count - 1].append(.wordChange(change))
            coalescedText = ""
            coalescedKind = nil
        }

        for segment in segments {
            switch segment {
            case let .wordChange(change):
                let kind: String
                switch change {
                case .equal: kind = "equal"
                case .insert: kind = "insert"
                case .delete: kind = "delete"
                case .move: kind = "move"
                }
                if change.text.contains("\n") {
                    flushText()
                    let parts = change.text.components(separatedBy: "\n")
                    for (idx, part) in parts.enumerated() {
                        if idx > 0 {
                            lines.append([])
                        }
                        if !part.isEmpty {
                            let piece: WordChange
                            switch change {
                            case .equal: piece = .equal(part)
                            case .insert: piece = .insert(part)
                            case .delete: piece = .delete(part)
                            case .move: piece = .move(part)
                            }
                            lines[lines.count - 1].append(.wordChange(piece))
                        }
                    }
                } else {
                    if coalescedKind == kind {
                        coalescedText += change.text
                    } else {
                        flushText()
                        coalescedKind = kind
                        coalescedText = change.text
                    }
                }
            case .lockedAttachment:
                flushText()
                lines[lines.count - 1].append(segment)
            }
        }
        flushText()
        return lines
    }
}
