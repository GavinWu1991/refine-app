import SwiftUI
import RefineCore

/// Compact keyboard cap badge matching the mockup's `.keycap` (5pt radius, 18pt height, monospaced).
struct RefineKeycap: View {
    var text: String
    var accented: Bool = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(text)
            .font(RefineTheme.Font.keycap)
            .foregroundStyle(accented ? .primary : .secondary)
            .frame(minWidth: 18, minHeight: 18)
            .padding(.horizontal, 5)
            .background(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.keycap, style: .continuous)
                    .fill(accented
                          ? RefineTheme.accentSoftStrong(reduceTransparency: reduceTransparency)
                          : RefineTheme.trayFill(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.keycap, style: .continuous)
                    .strokeBorder(
                        accented
                            ? RefineTheme.accentBorder(reduceTransparency: reduceTransparency)
                            : RefineTheme.stroke(reduceTransparency: reduceTransparency),
                        lineWidth: 0.5
                    )
            )
    }
}

/// Hint pair: `[keycap] label`, used in candidate bar footer.
struct RefineKeyHint: View {
    var key: String
    var label: String?

    var body: some View {
        HStack(spacing: 4) {
            RefineKeycap(text: key)
            if let label, !label.isEmpty {
                Text(label)
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// WeType-style segmented tone pill tray (`.tone-pills`) for Casual / Technical / Formal.
struct RefineTonePillBar: View {
    var selected: TonePreset
    var onSelect: (TonePreset) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(TonePreset.allCases.enumerated()), id: \.element.id) { index, tone in
                let isSelected = selected == tone
                Button {
                    if reduceMotion {
                        onSelect(tone)
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            onSelect(tone)
                        }
                    }
                } label: {
                    Text(tone.title)
                        .font(isSelected ? RefineTheme.Font.pillActive : RefineTheme.Font.pill)
                        .foregroundStyle(isSelected ? RefineTheme.accent : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                    .fill(RefineTheme.accentSoft(reduceTransparency: reduceTransparency))
                            }
                        }
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                    .strokeBorder(
                                        RefineTheme.accentBorder(reduceTransparency: reduceTransparency),
                                        lineWidth: 1
                                    )
                            }
                        }
                }
                .buttonStyle(.plain)
                .hoverTip("\(tone.title) (⌘\(index + 1))")
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(RefineTheme.trayFill(reduceTransparency: reduceTransparency))
        )
        .fixedSize()
    }
}

/// Small icon/text toolbar chip inside candidate bar and detail cards (`.icon-btn`).
struct RefineIconChip: View {
    var title: String? = nil
    var systemImage: String? = nil
    var isActive: Bool = false
    var helpText: String = ""
    var action: (() -> Void)? = nil

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if let action {
            Button(action: action) { label }
                .buttonStyle(.plain)
                .accessibilityLabel(title ?? helpText)
                .accessibilityHint(title == nil ? "" : helpText)
                .hoverTip(helpText)
        } else {
            label
                .accessibilityLabel(helpText)
                .hoverTip(helpText)
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
            }
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .foregroundStyle(isActive ? RefineTheme.accent : .secondary)
        .frame(minWidth: 24, minHeight: 24)
        .padding(.horizontal, title == nil ? 4 : 7)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                .fill(isActive
                      ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                      : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous))
    }
}

/// Compact SF Symbol icon button for Settings toolbars and rows, with system `.help` and non-activating `.hoverTip`.
struct RefineIconButton: View {
    var systemImage: String
    var tooltip: String
    var role: ButtonRole? = nil
    var controlSize: ControlSize = .small
    var isDisabled: Bool = false
    var isBusy: Bool = false
    var action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Group {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: controlSize == .mini ? 11 : 12, weight: .medium))
                        .foregroundStyle(role == .destructive ? Color.red : Color.primary)
                }
            }
            .frame(minWidth: controlSize == .mini ? 18 : 20, minHeight: controlSize == .mini ? 16 : 18)
        }
        .buttonStyle(.glass)
        .controlSize(controlSize)
        .disabled(isDisabled || isBusy)
        .accessibilityLabel(tooltip)
        .help(tooltip)
        .hoverTip(tooltip)
    }
}

/// Primary adopt action chip matching `.adopt-chip` while preserving `.primary` text contrast per AGENTS.md §6.
struct RefineAdoptChip: View {
    var title: String
    var keycap: String = "↩"
    var action: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                RefineKeycap(text: keycap, accented: true)
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(GlassMetrics.primaryActionBackground(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        RefineTheme.accentBorder(reduceTransparency: reduceTransparency),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("快捷键 \(keycap)")
    }
}

/// Capsule status/tone tag matching `.pill-tag` from the mockup.
struct RefinePillTag: View {
    enum Style {
        case accent
        case neutral
    }

    var text: String
    var style: Style = .neutral

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(text)
            .font(RefineTheme.Font.tag)
            .foregroundStyle(style == .accent ? RefineTheme.accent : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule()
                    .fill(style == .accent
                          ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                          : RefineTheme.trayFill(reduceTransparency: reduceTransparency))
            )
    }
}

/// Luminare-style segmented pill control (`.lum-seg`) for Settings rows and History diff toggle.
struct RefineSegmentedControl<Value: Hashable>: View {
    struct Option: Identifiable {
        var id: Value { value }
        let value: Value
        let label: String
    }

    var selection: Value
    var options: [Option]
    var onSelect: (Value) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    onSelect(option.value)
                } label: {
                    Text(option.label)
                        .font(isSelected ? RefineTheme.Font.pillActive : RefineTheme.Font.pill)
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                    .fill(RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                            .strokeBorder(
                                                RefineTheme.stroke(reduceTransparency: reduceTransparency),
                                                lineWidth: 0.5
                                            )
                                    )
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(RefineTheme.trayFill(reduceTransparency: reduceTransparency))
        )
        .fixedSize()
    }
}

/// Top-3 compact candidate style pill tray driven by global style ordering.
struct RefineStylePillBar: View {
    var styles: [PolishStyle]
    var selectedStyleID: String
    var onSelect: (String) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(styles.enumerated()), id: \.element.id) { index, style in
                let isSelected = selectedStyleID == style.id
                Button {
                    if reduceMotion {
                        onSelect(style.id)
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            onSelect(style.id)
                        }
                    }
                } label: {
                    Text(style.name)
                        .font(isSelected ? RefineTheme.Font.pillActive : RefineTheme.Font.pill)
                        .foregroundStyle(isSelected ? RefineTheme.accent : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 96)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                    .fill(RefineTheme.accentSoft(reduceTransparency: reduceTransparency))
                            }
                        }
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                    .strokeBorder(
                                        RefineTheme.accentBorder(reduceTransparency: reduceTransparency),
                                        lineWidth: 1
                                    )
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("refine.style.pill.\(style.id)")
                .accessibilityLabel(style.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .hoverTip("\(style.name) (⌘\(index + 1))")
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(RefineTheme.trayFill(reduceTransparency: reduceTransparency))
        )
        .fixedSize()
    }
}

/// Full candidate panel horizontal style tab bar supporting up to 8 styles with Top-3 separator.
struct RefineStyleTabBar: View {
    var styles: [PolishStyle]
    var quickLimit: Int
    var selectedStyleID: String
    var statuses: [String: StyleTabStatus]
    var onSelect: (String) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(styles.enumerated()), id: \.element.id) { index, style in
                        if index == quickLimit && styles.count > quickLimit {
                            Rectangle()
                                .fill(Color.primary.opacity(GlassMetrics.separatorOpacity))
                                .frame(width: 0.5, height: 14)
                                .padding(.horizontal, 3)
                        }

                        let isSelected = style.id == selectedStyleID
                        let status = statuses[style.id] ?? .idle
                        Button {
                            if reduceMotion {
                                onSelect(style.id)
                            } else {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    onSelect(style.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                statusDot(for: status)
                                Text(style.name)
                                    .font(isSelected ? RefineTheme.Font.pillActive : RefineTheme.Font.pill)
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: 112)
                                if index < 8 {
                                    Text("⌘\(index + 1)")
                                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(isSelected ? RefineTheme.accent : .secondary.opacity(0.75))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                        .fill(RefineTheme.accentSoft(reduceTransparency: reduceTransparency))
                                }
                            }
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                                        .strokeBorder(
                                            RefineTheme.accentBorder(reduceTransparency: reduceTransparency),
                                            lineWidth: 1
                                        )
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .id(style.id)
                        .hoverTip(styleHelpText(style: style, index: index, status: status))
                    }
                }
                .padding(3)
            }
            .background(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                    .fill(RefineTheme.trayFill(reduceTransparency: reduceTransparency))
            )
            .onChange(of: selectedStyleID) { _, newValue in
                if reduceMotion {
                    proxy.scrollTo(newValue, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func statusDot(for status: StyleTabStatus) -> some View {
        switch status {
        case .streaming:
            Circle()
                .fill(RefineTheme.accent)
                .frame(width: 5.5, height: 5.5)
        case .completed, .skipped:
            Circle()
                .fill(Color.green.opacity(0.85))
                .frame(width: 5, height: 5)
        case .failed, .empty:
            Circle()
                .fill(Color.red.opacity(0.85))
                .frame(width: 5, height: 5)
        case .idle, .cancelled:
            EmptyView()
        }
    }

    private func styleHelpText(style: PolishStyle, index: Int, status: StyleTabStatus) -> String {
        let shortcut = index < 8 ? " (⌘\(index + 1))" : ""
        var parts = ["\(style.name)\(shortcut)"]
        if let summary = style.summary, !summary.isEmpty {
            parts.append(summary)
        }
        if let statusTip = statusTip(status) {
            parts.append(statusTip)
        }
        return parts.joined(separator: " · ")
    }

    private func statusTip(_ status: StyleTabStatus) -> String? {
        switch status {
        case .streaming:
            "蓝点表示正在生成这一档"
        case .completed:
            "绿点表示这一档已经生成"
        case .skipped:
            "绿点表示这一档无需改写"
        case .failed:
            "红点表示这一档生成失败"
        case .empty:
            "红点表示这一档没有得到结果"
        case .idle, .cancelled:
            nil
        }
    }
}

/// Luminare-style Settings section group (`.lum-section-title` + `.lum-group`).
struct RefineSettingsGroup<Content: View>: View {
    var icon: String
    var title: String
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(RefineTheme.Font.sectionTitle)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.card, style: .continuous)
                    .fill(RefineTheme.cardFill(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.card, style: .continuous)
                    .strokeBorder(
                        RefineTheme.stroke(reduceTransparency: reduceTransparency),
                        lineWidth: 0.75
                    )
            )
        }
    }
}

/// Single row inside a `RefineSettingsGroup` (`.lum-row`).
struct RefineSettingsRow<Control: View>: View {
    var title: String
    var description: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(RefineTheme.Font.rowLabel)
                    .foregroundStyle(.primary)
                if let description, !description.isEmpty {
                    Text(description)
                        .font(RefineTheme.Font.rowDesc)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// Hairline horizontal divider inside `RefineSettingsGroup` or cards.
struct RefineHairline: View {
    var opacity: Double = 0.08

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(opacity))
            .frame(height: 0.5)
    }
}
