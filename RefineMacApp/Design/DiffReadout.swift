import AppKit
import SwiftUI
import RefineCore

struct DiffReadout: View {
    var diff: WordDiff
    var fallback: String
    var mode: DiffDisplayMode = .full

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        Text(attributed)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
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
