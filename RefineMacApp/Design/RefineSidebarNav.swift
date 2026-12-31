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
    var badgeCount: Int? = nil
    var shortcutHint: String? = nil
    var showShortcutHint: Bool = false
    var onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

                if let badgeCount, badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(RefineTheme.accentSoft(reduceTransparency: reduceTransparency))
                        )
                        .accessibilityLabel("待处理 \(badgeCount) 项")
                }

                if needsAttention {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(attentionLabel)
                }

                if let shortcutHint, !shortcutHint.isEmpty, isHovered || showShortcutHint {
                    Text("⌘\(shortcutHint)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: RefineTheme.Radius.keycap, style: .continuous)
                                .fill(RefineTheme.trayFill(reduceTransparency: reduceTransparency))
                        )
                        .transition(reduceMotion ? .identity : .opacity)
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
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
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
