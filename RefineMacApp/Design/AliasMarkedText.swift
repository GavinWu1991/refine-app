import AppKit
import SwiftUI

enum AliasMarkCopy {
    static let tooltip = "已托名后发送，模型看到的是占位符"
}

struct AliasTextRun: Identifiable {
    let id: Int
    let text: String
    let marked: Bool
}

enum AliasTextSplitter {
    static func runs(text: String, markUTF16Ranges: [Range<Int>]) -> [AliasTextRun] {
        guard !text.isEmpty else { return [] }
        let utf16 = text.utf16
        let spans: [Range<String.Index>] = markUTF16Ranges.compactMap { range in
            guard range.lowerBound >= 0,
                  range.upperBound <= utf16.count,
                  range.lowerBound < range.upperBound
            else { return nil }
            let startUTF = utf16.index(utf16.startIndex, offsetBy: range.lowerBound)
            let endUTF = utf16.index(utf16.startIndex, offsetBy: range.upperBound)
            guard let start = String.Index(startUTF, within: text),
                  let end = String.Index(endUTF, within: text),
                  start < end
            else { return nil }
            return start..<end
        }.sorted { $0.lowerBound < $1.lowerBound }

        var merged: [Range<String.Index>] = []
        for span in spans {
            if let last = merged.last, span.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                merged.append(span)
            }
        }

        var runs: [AliasTextRun] = []
        var cursor = text.startIndex
        var nextID = 0
        for span in merged {
            if cursor < span.lowerBound {
                runs.append(AliasTextRun(id: nextID, text: String(text[cursor..<span.lowerBound]), marked: false))
                nextID += 1
            }
            runs.append(AliasTextRun(id: nextID, text: String(text[span]), marked: true))
            nextID += 1
            cursor = span.upperBound
        }
        if cursor < text.endIndex {
            runs.append(AliasTextRun(id: nextID, text: String(text[cursor..<text.endIndex]), marked: false))
        }
        return runs
    }

    static func markedAttributed(_ text: String) -> AttributedString {
        var piece = AttributedString(text)
        piece.foregroundColor = .primary
        piece.appKit.underlineStyle = [.single, .patternDot]
        piece.appKit.underlineColor = NSColor(RefineTheme.accent)
        return piece
    }
}

struct RunWrapLayout: Layout {
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                usedWidth = max(usedWidth, x)
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width
        }
        usedWidth = max(usedWidth, x)
        let width = maxWidth.isFinite ? min(usedWidth, maxWidth) : usedWidth
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            rowHeight = max(rowHeight, size.height)
            x += size.width
        }
    }
}

struct AliasMarkedText: View {
    var text: String
    var markUTF16Ranges: [Range<Int>]

    var body: some View {
        let runs = AliasTextSplitter.runs(text: text, markUTF16Ranges: markUTF16Ranges)
        if runs.allSatisfy({ !$0.marked }) {
            Text(text)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            RunWrapLayout(lineSpacing: 4) {
                ForEach(runs) { run in
                    if run.marked {
                        Text(AliasTextSplitter.markedAttributed(run.text))
                            .textSelection(.enabled)
                            .focusable()
                            .hoverTip(AliasMarkCopy.tooltip)
                            .accessibilityLabel("\(run.text)，\(AliasMarkCopy.tooltip)")
                    } else {
                        Text(run.text)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
