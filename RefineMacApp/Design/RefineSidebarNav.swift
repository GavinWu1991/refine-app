import SwiftUI

struct RefineSidebarGroupHeader: View {
    var title: String

    var body: some View {
        Text(title)
            .font(RefineTheme.Font.sectionTitle)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.bottom, 2)
    }
}

struct RefineSidebarRow: View {
    var title: String
    var icon: String
    var isSelected: Bool
    var needsAttention: Bool = false
    var attentionLabel: String = "需要配置或授权"
    var shortcutHint: String? = nil
    var onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Capsule()
                    .fill(isSelected ? RefineTheme.accent : Color.clear)
                    .frame(width: 3, height: 14)

                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .frame(width: 16)

                Text(title)
                    .font(RefineTheme.Font.rowLabel)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if needsAttention {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(attentionLabel)
                } else if let shortcutHint, !shortcutHint.isEmpty {
                    Text(shortcutHint)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                    .fill(rowBackground)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                        .strokeBorder(
                            RefineTheme.accentBorder(reduceTransparency: reduceTransparency),
                            lineWidth: 0.75
                        )
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var rowBackground: Color {
        if isSelected {
            return RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
        }
        if isHovered {
            return RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency)
        }
        return Color.clear
    }
}
