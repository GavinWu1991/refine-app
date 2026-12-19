import SwiftUI
import RefineCore

struct RichDiffReadout: View {
    let segments: [RichDiffSegment]
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                richFlowContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(2)
        }
    }

    private var richFlowContent: some View {
        // Group segments by newline for clean paragraph flow while rendering locked attachment pills inline.
        let lines = splitByNewlines(segments)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, lineSegments in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    ForEach(Array(lineSegments.enumerated()), id: \.offset) { _, segment in
                        segmentView(segment)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: RichDiffSegment) -> some View {
        switch segment {
        case let .wordChange(change):
            switch change {
            case let .equal(text):
                Text(text)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.primary)
            case let .insert(text):
                Text(text)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.green.opacity(reduceTransparency ? 0.30 : 0.20))
                    )
            case let .delete(text):
                Text(text)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.secondary)
                    .strikethrough(true, color: .secondary)
                    .padding(.horizontal, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.red.opacity(reduceTransparency ? 0.28 : 0.16))
                    )
            case let .move(text):
                Text(text)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.primary)
                    .underline(true, color: .accentColor)
            }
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
            .padding(.vertical, 3)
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
