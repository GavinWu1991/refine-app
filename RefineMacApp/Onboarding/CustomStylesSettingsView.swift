import SwiftUI
import RefineCore

struct CustomStylesSettingsView: View {
    @Bindable var model: StyleLibraryModel
    @Bindable var candidatePreferences: CandidatePreferenceStore
    @Bindable var navigation: SettingsNavigationState
    var onOpenModelSettings: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var dropTargetID: String?

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                headerCard
                    .id(StylesSettingsAnchor.styleOrdering)

                if let message = model.statusMessage {
                    GlassNoticeBanner(
                        message,
                        tone: model.statusIsError ? .negative : .positive,
                        icon: model.statusIsError ? "exclamationmark.triangle" : "checkmark.circle"
                    )
                }

                if model.isOverQuota {
                    GlassNoticeBanner(
                        "当前已保存 \(model.activeCustomCount) 个自定义风格，超过当前配额上限（\(model.quotaPolicy.maxCustomStyles) 个）。所有已有风格仍可正常使用、排序、编辑与删除，暂不可继续新建。",
                        tone: .warning,
                        icon: "exclamationmark.shield"
                    )
                }

                unifiedOrderCard
                habitPreferencesCard
                sceneToneCard
                    .id(StylesSettingsAnchor.sceneTones)
            }
            .onChange(of: navigation.stylesAnchor) { _, anchor in
                guard let anchor else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(anchor, anchor: .top)
                }
                navigation.stylesAnchor = nil
            }
        }
        .sheet(isPresented: $model.isEditorPresented) {
            StyleEditorSheet(model: model, onOpenModelSettings: onOpenModelSettings)
        }
        .onAppear {
            model.reload()
        }
    }

    // MARK: - Header & Quota Card

    private var headerCard: some View {
        GlassCard {
            HStack(alignment: .center, spacing: GlassMetrics.itemSpacing) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: GlassMetrics.controlSpacing) {
                        Text("润色风格与槽位排序")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        GlassStatusBadge(
                            text: "已创建 \(model.activeCustomCount) / \(model.quotaPolicy.maxCustomStyles) 个自定义风格",
                            tone: model.canCreateCustomStyle ? .neutral : .warning,
                            monospaced: true
                        )
                    }

                    Text("拖拽调整统一排序：排名前 \(model.quotaPolicy.quickCandidateLimit) 位自动进入快速候选框（⌘1–⌘\(model.quotaPolicy.quickCandidateLimit)），其余风格在完整候选框 Tab 栏展示。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                RefineIconButton(
                    systemImage: "plus",
                    tooltip: model.canCreateCustomStyle
                        ? "新建自定义润色风格"
                        : "已达自定义风格上限（\(model.quotaPolicy.maxCustomStyles) 个），请删除不常用风格后再新建",
                    isDisabled: !model.canCreateCustomStyle
                ) {
                    model.startCreate()
                }
            }
        }
    }

    // MARK: - Unified Reorderable Pool

    private var unifiedOrderCard: some View {
        let quick = model.catalog.quickStyles
        let extended = model.catalog.extendedStyles

        return RefineSettingsGroup(icon: "line.3.horizontal.decrease.circle", title: "统一风格列表") {
            sectionBanner(
                title: "快速候选区（排名前 \(model.quotaPolicy.quickCandidateLimit) · 显示在快速候选框，支持 ⌘1 / ⌘2 / ⌘3）",
                accent: true
            )

            ForEach(Array(quick.enumerated()), id: \.element.id) { index, style in
                if index > 0 {
                    RefineHairline()
                }
                styleRow(style: style, rank: index + 1, totalCount: model.catalog.orderedStyles.count)
            }

            RefineHairline(opacity: 0.16)

            sectionBanner(
                title: "扩展风格区（第 \(model.quotaPolicy.quickCandidateLimit + 1) 位及以后 · 仅在完整候选框 Tab 栏展示）",
                accent: false
            )

            if extended.isEmpty {
                HStack {
                    Text("当前没有位于扩展区的风格；新建自定义风格或把内置风格移至第 \(model.quotaPolicy.quickCandidateLimit + 1) 位后将显示在这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            } else {
                ForEach(Array(extended.enumerated()), id: \.element.id) { offset, style in
                    if offset > 0 {
                        RefineHairline()
                    }
                    styleRow(
                        style: style,
                        rank: quick.count + offset + 1,
                        totalCount: model.catalog.orderedStyles.count
                    )
                }
            }
        }
    }

    private func sectionBanner(title: String, accent: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(accent ? RefineTheme.accent : Color.secondary.opacity(0.6))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent ? .primary : .secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
    }

    private func styleRow(style: PolishStyle, rank: Int, totalCount: Int) -> some View {
        let isDropTarget = dropTargetID == style.id

        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .help("拖拽排序")

            Text("\(rank)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(rank <= model.quotaPolicy.quickCandidateLimit ? RefineTheme.accent : .secondary)
                .frame(width: 18, alignment: .center)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(style.name)
                        .font(RefineTheme.Font.rowLabel)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    RefinePillTag(
                        text: style.isBuiltin ? "内置" : "自定义",
                        style: style.isBuiltin ? .neutral : .accent
                    )

                    if rank <= model.quotaPolicy.quickCandidateLimit {
                        RefineKeycap(text: "⌘\(rank)", accented: true)
                    }

                    if let locale = style.targetLocale, !locale.isEmpty {
                        GlassStatusBadge(text: locale, tone: .neutral, monospaced: true)
                    }
                }

                Text(style.summary ?? style.instruction)
                    .font(RefineTheme.Font.rowDesc)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .help(style.summary ?? style.instruction)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button {
                    model.moveStyleUp(id: style.id)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .disabled(rank == 1)
                .help("上移一位")

                Button {
                    model.moveStyleDown(id: style.id)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .disabled(rank == totalCount)
                .help("下移一位")

                if !style.isBuiltin {
                    RefineIconButton(
                        systemImage: "pencil",
                        tooltip: "编辑此风格",
                        controlSize: .mini
                    ) {
                        model.startEdit(style)
                    }

                    RefineIconButton(
                        systemImage: "trash",
                        tooltip: "删除此风格",
                        role: .destructive,
                        controlSize: .mini
                    ) {
                        model.deleteCustomStyle(id: style.id)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            isDropTarget
                ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                : Color.clear
        )
        .contentShape(Rectangle())
        .draggable(style.id)
        .dropDestination(for: String.self) { items, _ in
            guard let draggedID = items.first, draggedID != style.id else {
                return false
            }
            model.moveStyle(draggedID: draggedID, toTargetID: style.id)
            dropTargetID = nil
            return true
        } isTargeted: { targeted in
            dropTargetID = targeted ? style.id : (dropTargetID == style.id ? nil : dropTargetID)
        }
    }

    // MARK: - Habit preferences

    private var habitPreferenceRows: [HabitPreferenceRow] {
        candidatePreferences.preferences.habitPreferenceRows(
            quickCandidateIDs: model.catalog.quickStyleIDs
        )
    }

    private var habitPreferencesCard: some View {
        RefineSettingsGroup(icon: "clock.arrow.circlepath", title: "使用习惯") {
            RefineSettingsRow(
                title: "从使用习惯推荐",
                description: "关闭后，未固定的习惯不再作为起始档；名单仍可查看和清除"
            ) {
                Toggle("从使用习惯推荐", isOn: Binding(
                    get: { candidatePreferences.preferences.enableHabitRecommendation },
                    set: { next in candidatePreferences.update { $0.enableHabitRecommendation = next } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if habitPreferenceRows.isEmpty {
                RefineHairline()
                Text("继续使用后，经常采纳的档会出现在这里")
                    .font(RefineTheme.Font.rowDesc)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            } else {
                ForEach(habitPreferenceRows) { row in
                    RefineHairline()
                    habitRow(row)
                }
            }
        }
    }

    private func habitRow(_ row: HabitPreferenceRow) -> some View {
        let styleName = model.catalog.style(for: row.styleID)?.name ?? row.styleID
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.displayName)
                        .font(RefineTheme.Font.rowLabel)
                        .foregroundStyle(.primary)
                    Text("\(styleName) · \(row.basis)")
                        .font(RefineTheme.Font.rowDesc)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    RefineIconButton(
                        systemImage: "pin",
                        tooltip: "固定当前应用使用此润色风格",
                        controlSize: .mini
                    ) {
                        candidatePreferences.update { prefs in
                            prefs = prefs.pinningHabit(in: row.bundleID, to: row.styleID)
                        }
                    }

                    Menu {
                        ForEach(model.catalog.orderedStyles, id: \.id) { style in
                            Button(style.name) {
                                candidatePreferences.update { prefs in
                                    prefs = prefs.pinningHabit(in: row.bundleID, to: style.id)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("切换该应用的固定润色风格")
                    .help("切换该应用的固定润色风格")
                    .hoverTip("切换该应用的固定润色风格")

                    RefineIconButton(
                        systemImage: "hand.raised.slash",
                        tooltip: "不再为此应用自动推荐风格",
                        controlSize: .mini
                    ) {
                        candidatePreferences.update { prefs in
                            prefs = prefs.dismissingHabit(for: row.bundleID)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Scene tones

    private var sceneToneCard: some View {
        RefineSettingsGroup(icon: "app.badge", title: "场景语气") {
            ForEach(SceneToneCatalog.apps) { app in
                RefineSettingsRow(
                    title: app.displayName,
                    description: "推荐 \(app.recommendedTone.title)"
                ) {
                    Picker(app.displayName, selection: sceneOverrideBinding(for: app.id)) {
                        Text("跟随推荐").tag("auto")
                        Text(TonePreset.casual.title).tag(TonePreset.casual.rawValue)
                        Text(TonePreset.technical.title).tag(TonePreset.technical.rawValue)
                        Text(TonePreset.formal.title).tag(TonePreset.formal.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 140)
                }
                if app.id != SceneToneCatalog.apps.last?.id {
                    RefineHairline()
                }
            }
        }
    }

    private func sceneOverrideBinding(for appID: String) -> Binding<String> {
        Binding(
            get: {
                candidatePreferences.preferences.sceneToneOverrides[appID]?.rawValue ?? "auto"
            },
            set: { raw in
                candidatePreferences.update { prefs in
                    if raw == "auto" {
                        prefs.sceneToneOverrides.removeValue(forKey: appID)
                    } else if let tone = TonePreset(rawValue: raw) {
                        prefs.sceneToneOverrides[appID] = tone
                    }
                }
            }
        )
    }
}
