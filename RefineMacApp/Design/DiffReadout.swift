import SwiftUI
import RefineCore

struct DiffReadout: View {
    var diff: WordDiff
    var fallback: String

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        Text(attributed)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private var attributed: AttributedString {
        let wash = GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)
        guard !diff.changes.isEmpty else {
            var plain = AttributedString(fallback)
            plain.foregroundColor = .primary
            return plain
        }
        var result = AttributedString()
        for change in diff.changes {
            var piece = AttributedString(change.text)
            piece.foregroundColor = .primary
            switch change {
            case .insert:
                piece.backgroundColor = .green.opacity(wash)
                if differentiateWithoutColor {
                    piece.underlineStyle = .single
                }
            case .delete:
                piece.backgroundColor = .red.opacity(wash)
                piece.strikethroughStyle = .single
            case .move:
                piece.backgroundColor = .orange.opacity(wash)
                if differentiateWithoutColor {
                    piece.underlineStyle = .single
                }
            case .equal:
                break
            }
            result += piece
        }
        return result
    }
}
