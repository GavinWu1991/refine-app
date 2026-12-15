import AppKit
import SwiftUI
import RefineCore

struct DiffReadout: View {
    var diff: WordDiff
    var fallback: String
    var mode: DiffDisplayMode = .full
    var polishedText: String = ""
    var polishedMarks: [Range<Int>] = []
    var originalText: String = ""
    var originalMarks: [Range<Int>] = []
    var annotationSpans: [String] = []
    var selectedAnnotationSpan: String? = nil
    var onSelectAnnotation: ((String) -> Void)? = nil

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var hasAliasMarks: Bool {
        !polishedMarks.isEmpty || !originalMarks.isEmpty
    }

    private var hasAnnotations: Bool {
        !annotationSpans.isEmpty
    }

    var body: some View {
        if hasAliasMarks || hasAnnotations {
            markedBody
        } else {
            Text(attributed)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    private var markedBody: some View {
        let filtered = mode.apply(to: diff)
        return Group {
            if filtered.changes.isEmpty {
                AliasMarkedText(text: fallback, markUTF16Ranges: polishedMarks)
            } else {
                RunWrapLayout(lineSpacing: 4) {
                    ForEach(Array(filtered.changes.enumerated()), id: \.offset) { _, change in
                        tokenText(change)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func tokenText(_ change: WordChange) -> some View {
        let marked = tokenIsAlias(change.text)
        let annotation = matchingAnnotation(for: change.text)
        let selected = annotation != nil && annotation == selectedAnnotationSpan
        let wash = GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)
        return Text(tokenAttributed(change, marked: marked, annotated: annotation != nil, selected: selected))
            .background(tokenBackground(change, wash: wash, selected: selected))
            .textSelection(.enabled)
            .focusable(marked || annotation != nil)
            .hoverTip(marked ? AliasMarkCopy.tooltip : (annotation == nil ? "" : "查看这处改写说明"))
            .accessibilityLabel(annotation == nil ? (marked ? "\(change.text)，\(AliasMarkCopy.tooltip)" : change.text) : "\(change.text)，已批注改写")
            .onTapGesture {
                if let annotation {
                    onSelectAnnotation?(annotation)
                }
            }
            .onHover { hovering in
                if hovering, let annotation {
                    onSelectAnnotation?(annotation)
                }
            }
    }

    private func matchingAnnotation(for token: String) -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return nil }
        return annotationSpans.first { span in
            span.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || trimmed.range(of: span, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private func tokenAttributed(_ change: WordChange, marked: Bool, annotated: Bool = false, selected: Bool = false) -> AttributedString {
        var piece = AttributedString(change.text)
        piece.foregroundColor = .primary
        if marked {
            piece.appKit.underlineStyle = [.single, .patternDot]
            piece.appKit.underlineColor = NSColor(RefineTheme.accent)
        } else if annotated {
            if selected {
                piece.appKit.underlineStyle = .single
            } else {
                piece.appKit.underlineStyle = [.single, .patternDot]
            }
            piece.appKit.underlineColor = NSColor(RefineTheme.accent)
        } else {
            switch change {
            case .insert:
                piece.underlineStyle = .single
            case .delete:
                piece.strikethroughStyle = .single
            case .move:
                piece.appKit.underlineStyle = [.single, .patternDash]
            case .equal:
                break
            }
        }
        return piece
    }

    private func tokenBackground(_ change: WordChange, wash: Double, selected: Bool = false) -> Color {
        if selected {
            return RefineTheme.accent.opacity(reduceTransparency ? 0.24 : 0.16)
        }
        switch change {
        case .insert:
            return Color.green.opacity(wash)
        case .delete:
            return Color.red.opacity(wash)
        case .move:
            return Color.orange.opacity(wash)
        case .equal:
            return Color.clear
        }
    }

    private func tokenIsAlias(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        return sliceContains(trimmed, text: polishedText, marks: polishedMarks)
            || sliceContains(trimmed, text: originalText, marks: originalMarks)
    }

    private func sliceContains(_ token: String, text: String, marks: [Range<Int>]) -> Bool {
        let utf16 = text.utf16
        for mark in marks {
            guard mark.lowerBound >= 0, mark.upperBound <= utf16.count, mark.lowerBound < mark.upperBound else { continue }
            let start = utf16.index(utf16.startIndex, offsetBy: mark.lowerBound)
            let end = utf16.index(utf16.startIndex, offsetBy: mark.upperBound)
            let slice = String(decoding: utf16[start..<end], as: UTF16.self)
            if slice.contains(token) { return true }
        }
        return false
    }

    private var attributed: AttributedString {
        let wash = GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)
        let filtered = mode.apply(to: diff)
        guard !filtered.changes.isEmpty else {
            var plain = AttributedString(fallback)
            plain.foregroundColor = .primary
            return plain
        }
        var result = AttributedString()
        for change in filtered.changes {
            var piece = AttributedString(change.text)
            piece.foregroundColor = .primary
            switch change {
            case .insert:
                // Solid underline: the mark carries the meaning, not the green fill.
                piece.backgroundColor = .green.opacity(wash)
                piece.underlineStyle = .single
            case .delete:
                piece.backgroundColor = .red.opacity(wash)
                piece.strikethroughStyle = .single
            case .move:
                // Dashed underline marks text that moved; it is the only cue besides the orange fill.
                piece.backgroundColor = .orange.opacity(wash)
                piece.appKit.underlineStyle = [.single, .patternDash]
            case .equal:
                break
            }
            result += piece
        }
        return result
    }
}
