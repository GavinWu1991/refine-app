import SwiftUI
import RefineCore
import RefineMacSystem

@MainActor
@Observable
private final class HistoryViewState {
    var hoveredRecordID: String?
    var detailDiffMode: DiffDisplayMode = CandidatePreferences.default.diffMode
    var didInitializeDiffMode = false
}

struct HistoryView: View {
    let bootstrap: AppBootstrap
    private let viewState = HistoryViewState()

    var body: some View {
        if let model = bootstrap.history {
            HistoryContent(
                model: model,
                viewState: viewState,
                candidatePreferences: bootstrap.candidatePreferences,
                defaultDiffMode: bootstrap.candidatePreferences.preferences.diffMode,
                onOpenSettings: { tab, highlightID in
                    bootstrap.openSettings(tab: tab, highlightItemID: highlightID)
                }
            )
            .environment(\.historyTextLens, HistoryTextLens(
                mode: bootstrap.privacyPreferences.preferences.historyTextDisplay,
                preferences: bootstrap.privacyPreferences.preferences,
                rules: bootstrap.customRedactionLibrary?.compiledRules ?? .empty
            ))
        } else if let error = bootstrap.launchError {
            VStack {
                GlassCard {
                    GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.circle")
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("正在打开资料库…")
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct HistoryContent: View {
    @Bindable var model: HistoryModel
    @Bindable var viewState: HistoryViewState
    var candidatePreferences: CandidatePreferenceStore
    var defaultDiffMode: DiffDisplayMode
    var onOpenSettings: (SettingsTab?, String?) -> Void
    @FocusState private var isSearchFocused: Bool
    @State private var customStartDate: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customEndDate: Date = Date()
    @State private var isQuickJumpPresented = false
    @State private var isCommandHeld = false
    @State private var dragStartWidth: Double?
    @State private var flagsMonitor: Any?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var secondarySidebarWidth: Double {
        candidatePreferences.preferences.historySecondarySidebarWidth
    }

    private var isSecondarySidebarCollapsed: Bool {
        candidatePreferences.preferences.isHistorySecondarySidebarCollapsed
    }

    var body: some View {
        HStack(spacing: 0) {
            navigationSidebar
                .frame(width: 192)

            Rectangle()
                .fill(RefineTheme.divider)
                .frame(width: 0.5)

            if model.section == .usage {
                UsageDashboardView(model: model.usageDashboard)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    if !isSecondarySidebarCollapsed {
                        sidebar
                            .frame(width: secondarySidebarWidth)
                            .frame(maxHeight: .infinity)

                        ZStack {
                            Rectangle()
                                .fill(RefineTheme.divider)
                                .frame(width: 0.5)
                            Rectangle()
                                .fill(Color.clear)
                                .frame(width: 6)
                                .contentShape(Rectangle())
                        }
                        .onHover { hovering in
                            if hovering {
                                NSCursor.resizeLeftRight.push()
                            } else {
                                NSCursor.pop()
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let base = dragStartWidth ?? secondarySidebarWidth
                                    if dragStartWidth == nil {
                                        dragStartWidth = base
                                    }
                                    let next = CandidatePreferences.clampedHistorySecondarySidebarWidth(
                                        base + value.translation.width
                                    )
                                    candidatePreferences.update { prefs in
                                        prefs.historySecondarySidebarWidth = next
                                    }
                                }
                                .onEnded { _ in
                                    dragStartWidth = nil
                                }
                        )
                        .accessibilityLabel("调整列表栏宽度")
                    }

                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Button {
                                toggleSecondarySidebar()
                            } label: {
                                Image(systemName: isSecondarySidebarCollapsed ? "sidebar.left" : "sidebar.leading")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .accessibilityLabel(isSecondarySidebarCollapsed ? "展开列表栏" : "折叠列表栏")
                            .accessibilityHint("快捷键 ⌘\\")
                            .help(isSecondarySidebarCollapsed ? "展开列表栏 (⌘\\)" : "折叠列表栏 (⌘\\)")

                            Spacer(minLength: 4)

                            Button {
                                isQuickJumpPresented = true
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 11))
                                    Text("快速跳转")
                                        .font(.caption)
                                    RefineKeycap(text: "⌘K")
                                }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .accessibilityLabel("快速跳转与设置搜索")
                            .accessibilityHint("快捷键 ⌘K")
                        }
                        .padding(.horizontal, GlassMetrics.pagePadding)
                        .padding(.top, 8)
                        .padding(.bottom, 2)

                        detailPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Hidden ⌘1–⌘7 section-switching, ⌘F search-focus, ⌘\ sidebar collapse, and ⌘K quick jump
            HStack(spacing: 0) {
                ForEach(HistorySection.allCases) { section in
                    Button(section.title) {
                        selectSection(section)
                    }
                    .keyboardShortcut(KeyEquivalent(Character(section.shortcutDigit)), modifiers: .command)
                }
                Button("聚焦搜索") {
                    if model.section != .timeline {
                        selectSection(.timeline)
                    }
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                Button("折叠或展开列表栏") {
                    if model.section != .usage {
                        toggleSecondarySidebar()
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)
                Button("快速跳转") {
                    isQuickJumpPresented.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onAppear {
            model.onAppear()
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                isCommandHeld = event.modifierFlags.contains(.command)
                return event
            }
        }
        .onDisappear {
            if let flagsMonitor {
                NSEvent.removeMonitor(flagsMonitor)
                self.flagsMonitor = nil
            }
        }
        .overlay {
            if isQuickJumpPresented {
                QuickJumpPaletteView(isPresented: $isQuickJumpPresented) { entry in
                    handleQuickJump(entry)
                }
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let toast = model.undoToast {
                    UndoToastBanner(
                        message: toast.message,
                        onUndo: { model.performUndoToastAction() },
                        onDismiss: { model.dismissUndoToast() }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let errorMessage = model.actionError {
                    GlassNoticeBanner(errorMessage, tone: .negative, icon: "exclamationmark.circle") {
                        Button("关闭") { model.dismissActionError() }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
        }
        .confirmationDialog(
            model.pendingHide?.title ?? "",
            isPresented: Binding(
                get: { model.pendingHide != nil },
                set: { if !$0 { model.cancelPendingHide() } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = model.pendingHide {
                Button(pending.confirmButtonTitle, role: .destructive) {
                    model.confirmPendingHide()
                }
                Button("取消", role: .cancel) {
                    model.cancelPendingHide()
                }
            }
        } message: {
            Text(model.pendingHide?.message ?? "")
        }
    }

    private var navigationSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("历史与复盘")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(navigationSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, GlassMetrics.panelPadding)
            .padding(.top, 10)
            .padding(.bottom, 12)

            RefineHairline()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(HistorySectionGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            RefineSidebarGroupHeader(title: group.title)

                            ForEach(group.sections) { section in
                                RefineSidebarRow(
                                    title: section.title,
                                    icon: section.icon,
                                    isSelected: model.section == section,
                                    badgeCount: section == .reviewPractice && model.reviewDueCount > 0 ? model.reviewDueCount : nil,
                                    shortcutHint: section.shortcutDigit,
                                    showShortcutHint: isCommandHeld,
                                    onSelect: { selectSection(section) }
                                )
                            }
                        }
                    }
                }
                .padding(10)
            }
            .scrollContentBackground(.hidden)

            Spacer(minLength: 0)

            RefineHairline()

            VStack(spacing: 6) {
                Button {
                    model.reloadCurrentSection()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("刷新当前视图")
                            .font(.caption.weight(.medium))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("刷新当前查看")

                Button {
                    onOpenSettings(nil, nil)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("模型与设置")
                            .font(.caption.weight(.medium))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("打开大模型配置与设置")
            }
            .padding(10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var navigationSubtitle: String {
        switch model.section {
        case .timeline:
            return model.hasMoreTimeline ? "已加载 \(model.records.count)+ 条润色记录" : "\(model.records.count) 条润色记录"
        case .archive:
            return "\(model.archive.clusters.count) 组高频表达"
        case .weakness:
            let hits = model.weaknessArchive.overview.reduce(0) { $0 + $1.hitCount }
            return "\(hits) 次错因命中"
        case .translationVault:
            return "\(model.savedExpressionItems.count) 条素材 · \(model.translationHistoryItems.count) 条译文"
        case .reviewPractice:
            if let badge = model.reviewBadgeText {
                return badge
            }
            return "本地读写诊断与温习"
        case .usage:
            return "本地调用与 Token 统计"
        case .hidden:
            return "\(model.hiddenRecords.count + model.hiddenPoints.count + model.hiddenTranslationRecords.count + model.hiddenSavedExpressions.count) 项已隐藏"
        }
    }

    private func toggleSecondarySidebar() {
        let next = !isSecondarySidebarCollapsed
        if reduceMotion {
            candidatePreferences.update { $0.isHistorySecondarySidebarCollapsed = next }
        } else {
            withAnimation(.easeInOut(duration: 0.16)) {
                candidatePreferences.update { $0.isHistorySecondarySidebarCollapsed = next }
            }
        }
    }

    private func handleQuickJump(_ entry: QuickJumpEntry) {
        switch entry.destination {
        case .historySection(let rawSection):
            if let target = HistorySection(rawValue: rawSection) {
                selectSection(target)
            }
        case .settingsTab(let rawTab, let highlightItemID):
            if let target = SettingsTab(rawValue: rawTab) {
                onOpenSettings(target, highlightItemID)
            }
        }
    }

    private func selectSection(_ next: HistorySection) {
        guard model.section != next else { return }
        if reduceMotion {
            model.section = next
        } else {
            withAnimation(.easeOut(duration: 0.14)) {
                model.section = next
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            switch model.section {
            case .timeline:
                timelineSidebar
            case .archive:
                ArchiveSidebarView(model: model)
            case .weakness:
                WeaknessSidebarView(model: model)
            case .translationVault:
                TranslationVaultSidebarView(model: model)
            case .reviewPractice:
                ReviewPracticeSidebarView(model: model)
            case .usage:
                EmptyView()
            case .hidden:
                HiddenSidebarView(model: model)
            }
        }
        .padding(GlassMetrics.panelPadding)
    }

    private var timelineSidebar: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "历史记录",
                subtitle: sidebarSubtitle
            ) {
                if case .loading = model.phase {
                    GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                } else {
                    GlassStatusBadge(text: model.timelineCountLabel, tone: .neutral, monospaced: true)
                }
            }

            HStack(spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("搜索润色历史或双语知识点…", text: $model.query)
                        .font(.system(size: 12.5))
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                    if !model.query.isEmpty {
                        Button {
                            model.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .help("清空搜索")
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                        .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                        .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 0.75)
                }

                Button {
                    if reduceMotion {
                        model.isAdvancedFilterExpanded.toggle()
                    } else {
                        withAnimation(.easeOut(duration: 0.14)) {
                            model.isAdvancedFilterExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 12))
                        if model.searchFilter.activeFilterCount > 0 {
                            Text("\(model.searchFilter.activeFilterCount)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                        }
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("展开或收起高级筛选")
            }

            if model.isAdvancedFilterExpanded {
                advancedFilterPanel
            }

            if model.searchFilter.activeFilterCount > 0 {
                activeFilterChipsBar
            }

            RefineHairline()

            if case .failed(let message) = model.phase {
                Spacer(minLength: 16)
                ArchiveLoadErrorCard(message: message) {
                    model.reloadTimeline()
                }
                Spacer()
            } else if model.records.isEmpty {
                Spacer(minLength: 16)
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.searchFilter.hasActiveFilters ? "没有匹配的记录" : "暂无历史记录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(model.searchFilter.hasActiveFilters
                             ? "当前搜索或筛选条件没有命中记录，可以调整条件或一键重置。"
                             : "在任意应用中按 \(GlobalShortcutStore.current.display) 润色并采纳后，记录会自动出现在这里。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if model.searchFilter.hasActiveFilters {
                            Button("重置全部筛选") {
                                model.resetAllFilters()
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                        ForEach(model.timelineSections) { section in
                            Section {
                                ForEach(section.records) { record in
                                    HistoryRowTile(
                                        record: record,
                                        isSelected: model.selectedID == record.id,
                                        isHovered: viewState.hoveredRecordID == record.id,
                                        onHoverChanged: { hovering in
                                            if hovering {
                                                viewState.hoveredRecordID = record.id
                                            } else if viewState.hoveredRecordID == record.id {
                                                viewState.hoveredRecordID = nil
                                            }
                                        },
                                        onSelect: { model.selectTimelineRecord(record.id) }
                                    )
                                }
                            } header: {
                                TimelineDateSectionHeader(
                                    title: section.title,
                                    count: section.records.count
                                )
                            }
                        }
                        if model.hasMoreTimeline {
                            HStack(spacing: 8) {
                                Spacer()
                                if model.isLoadingMoreTimeline {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Button("继续向下滚动加载更多") {
                                        model.loadMoreTimeline()
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            .onAppear {
                                model.loadMoreTimeline()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var advancedFilterPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("范围")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .leading)
                Picker("范围", selection: $model.searchFilter.scope) {
                    ForEach(HistorySearchScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Text("时间")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .leading)
                Picker("时间", selection: dateRangePresetBinding) {
                    Text("全部时间").tag("all")
                    Text("今天").tag("today")
                    Text("近 7 天").tag("last7")
                    Text("近 30 天").tag("last30")
                    Text("自定义日期").tag("custom")
                }
                .labelsHidden()
                .controlSize(.small)
            }

            if case .custom = model.searchFilter.dateRange {
                HStack(spacing: 6) {
                    DatePicker("起", selection: $customStartDate, displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.small)
                        .onChange(of: customStartDate) { _, newValue in
                            model.searchFilter.dateRange = .custom(start: newValue, end: customEndDate)
                        }
                    Text("至")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    DatePicker("止", selection: $customEndDate, displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.small)
                        .onChange(of: customEndDate) { _, newValue in
                            model.searchFilter.dateRange = .custom(start: customStartDate, end: newValue)
                        }
                }
                .padding(.leading, 54)
            }

            if !model.filterFacets.apps.isEmpty {
                HStack(spacing: 6) {
                    Text("应用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .leading)
                    Picker("应用", selection: Binding(
                        get: { model.searchFilter.sourceAppBundleID ?? "" },
                        set: { model.searchFilter.sourceAppBundleID = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("全部应用").tag("")
                        ForEach(model.filterFacets.apps) { app in
                            Text(app.displayName).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }

            if !model.filterFacets.styles.isEmpty {
                HStack(spacing: 6) {
                    Text("风格")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .leading)
                    Picker("风格", selection: Binding(
                        get: { model.searchFilter.styleFilter ?? "" },
                        set: { model.searchFilter.styleFilter = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("全部风格").tag("")
                        ForEach(model.filterFacets.styles) { style in
                            Text(style.title).tag(style.key)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }

            HStack(spacing: 6) {
                Text("提炼")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .leading)
                Picker("提炼", selection: Binding(
                    get: { model.searchFilter.extractionState ?? "" },
                    set: { model.searchFilter.extractionState = $0.isEmpty ? nil : $0 }
                )) {
                    Text("全部状态").tag("")
                    Text("知识已提炼").tag(ExtractionState.succeeded)
                    Text("提炼失败").tag(ExtractionState.failed)
                    Text("未提炼或进行中").tag("pending_or_running")
                }
                .labelsHidden()
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Text("知识点")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .leading)
                Picker("知识点", selection: Binding(
                    get: { model.searchFilter.knowledgeKind ?? "" },
                    set: { model.searchFilter.knowledgeKind = $0.isEmpty ? nil : $0 }
                )) {
                    Text("全部类别").tag("")
                    ForEach(KnowledgeArchive.orderedKinds, id: \.self) { kind in
                        Text(HistoryPresentation.knowledgeKindBilingualTitle(kind)).tag(kind)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 0.75)
        )
    }

    private var dateRangePresetBinding: Binding<String> {
        Binding(
            get: {
                switch model.searchFilter.dateRange {
                case .all: return "all"
                case .today: return "today"
                case .last7Days: return "last7"
                case .last30Days: return "last30"
                case .custom: return "custom"
                }
            },
            set: { tag in
                switch tag {
                case "today": model.searchFilter.dateRange = .today
                case "last7": model.searchFilter.dateRange = .last7Days
                case "last30": model.searchFilter.dateRange = .last30Days
                case "custom": model.searchFilter.dateRange = .custom(start: customStartDate, end: customEndDate)
                default: model.searchFilter.dateRange = .all
                }
            }
        )
    }

    private var activeFilterChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if model.searchFilter.scope != .all {
                    removableFilterChip("范围：\(model.searchFilter.scope.title)") {
                        model.searchFilter.scope = .all
                    }
                }
                if model.searchFilter.dateRange.isActive {
                    removableFilterChip(dateRangeChipTitle) {
                        model.searchFilter.dateRange = .all
                    }
                }
                if let appID = model.searchFilter.sourceAppBundleID {
                    let name = model.filterFacets.apps.first(where: { $0.bundleID == appID })?.displayName ?? appID
                    removableFilterChip("应用：\(name)") {
                        model.searchFilter.sourceAppBundleID = nil
                    }
                }
                if let styleKey = model.searchFilter.styleFilter {
                    let name = model.filterFacets.styles.first(where: { $0.key == styleKey })?.title ?? styleKey
                    removableFilterChip("风格：\(name)") {
                        model.searchFilter.styleFilter = nil
                    }
                }
                if let state = model.searchFilter.extractionState {
                    let label = state == "pending_or_running"
                        ? "未提炼/进行中"
                        : HistoryPresentation.extractionBadge(state).label
                    removableFilterChip("提炼：\(label)") {
                        model.searchFilter.extractionState = nil
                    }
                }
                if let kind = model.searchFilter.knowledgeKind {
                    removableFilterChip(HistoryPresentation.knowledgeKindTitle(kind)) {
                        model.searchFilter.knowledgeKind = nil
                    }
                }
                Button("重置") {
                    model.resetAdvancedFilters()
                }
                .buttonStyle(.plain)
                .font(.caption2.weight(.medium))
                .foregroundStyle(RefineTheme.accent)
                .padding(.horizontal, 4)
            }
            .padding(.vertical, 1)
        }
    }

    private var dateRangeChipTitle: String {
        switch model.searchFilter.dateRange {
        case .all: return ""
        case .today: return "今天"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .custom: return "自定义日期"
        }
    }

    private func removableFilterChip(_ text: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("移除此筛选条件")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                .fill(RefineTheme.accentSoft(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                .strokeBorder(RefineTheme.accentBorder(reduceTransparency: reduceTransparency), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var detailPane: some View {
        switch model.section {
        case .timeline:
            timelineDetailPane
        case .archive:
            ArchiveDetailView(model: model)
        case .weakness:
            WeaknessDetailView(model: model)
        case .translationVault:
            TranslationVaultDetailView(model: model)
        case .reviewPractice:
            ReviewPracticeDetailView(model: model)
        case .usage:
            EmptyView()
        case .hidden:
            HiddenDetailView(model: model)
        }
    }

    @ViewBuilder
    private var timelineDetailPane: some View {
        if case .failed(let message) = model.phase {
            VStack {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadTimeline()
                }
                .frame(maxWidth: 420)
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let record = model.selected {
            HistoryDetail(
                record: record,
                points: model.points,
                usageEvents: model.selectedRecordUsageEvents,
                copiedTag: model.copiedTag,
                isRetrying: model.isRetrying(recordID: record.id),
                isReextractingBilingual: model.isReextractingBilingual(recordID: record.id),
                isConsolidatingRecord: model.consolidatingRecordIDs.contains(record.id),
                viewState: viewState,
                initialDiffMode: defaultDiffMode,
                onCopy: { text, tag in
                    guard !text.isEmpty else { return }
                    PasteboardClipboard().copy(text)
                    model.markCopied(tag)
                },
                onRetryExtraction: {
                    model.retryExtraction(for: record)
                },
                onReextractBilingual: {
                    model.reextractBilingual(for: record)
                },
                onConsolidateRecord: {
                    model.consolidateSingleRecord(recordID: record.id)
                },
                onCancelConsolidateRecord: {
                    model.cancelSingleRecordConsolidation(recordID: record.id)
                },
                onHideRecord: {
                    model.requestHideRecord(id: record.id)
                },
                onViewPointInArchive: { point in
                    model.viewInArchive(point: point)
                },
                onHidePoint: { point in
                    model.requestHidePoint(id: point.id)
                },
                teachingPoints: model.visibleTeachingPoints,
                allTeachingCount: model.rankedTeachingPoints.count,
                showAllTeachingCards: model.showAllTeachingCards,
                highlightedTeachingPointID: model.highlightedTeachingPointID,
                annotations: model.teachingAnnotations(for: record),
                recurrenceCount: { model.recurrenceCount(for: $0) },
                onToggleTeachingExpansion: { model.showAllTeachingCards.toggle() },
                onHighlightTeachingPoint: { model.highlightedTeachingPointID = $0 },
                onOpenWeaknessCluster: { point in
                    guard let category = point.resolvedErrorCategory else { return }
                    model.openWeaknessCluster(
                        category: category,
                        clusterKey: WeaknessArchive.clusterKey(for: point)
                    )
                }
            )
        } else {
            VStack {
                GlassCard {
                    VStack(spacing: GlassMetrics.controlSpacing) {
                        Image(systemName: "text.badge.checkmark")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(model.records.isEmpty ? "还没有采纳过的润色" : "选择一条记录查看详情")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("按 \(GlobalShortcutStore.current.display) 唤起悬浮窗完成润色并采纳，即可在此查看词级 Diff 与后台提炼状态。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 360)
                    .padding(.vertical, 8)
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebarSubtitle: String {
        let trimmed = model.searchFilter.trimmedQuery
        if !trimmed.isEmpty {
            return "检索（\(model.searchFilter.scope.title)）：\(trimmed)"
        }
        if model.searchFilter.activeFilterCount > 0 {
            return "已启用 \(model.searchFilter.activeFilterCount) 项高级筛选"
        }
        return "按日期分组展示已采纳润色"
    }
}

private struct TimelineDateSectionHeader: View {
    var title: String
    var count: Int

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(count) 条")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            RefineHairline()
        }
        .background(
            reduceTransparency
                ? Color(nsColor: .windowBackgroundColor)
                : Color(nsColor: .windowBackgroundColor).opacity(0.72)
        )
    }
}

private struct HistoryRowTile: View {
    var record: PolishRecord
    var isSelected: Bool
    var isHovered: Bool
    var onHoverChanged: (Bool) -> Void
    var onSelect: () -> Void
    @Environment(\.historyTextLens) private var historyText

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                Text(historyText.show(record.polishedText ?? record.sourceText))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    RefinePillTag(
                        text: HistoryPresentation.styleTitle(record),
                        style: isSelected ? .accent : .neutral
                    )
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        if let app = record.sourceAppName, !app.isEmpty {
                            Text(app)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text(TimelineDateGrouper.localTimeHHmm(for: record.adoptedAt ?? record.createdAt))
                            .monospacedDigit()
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                    .fill(rowBackground)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                        .strokeBorder(
                            RefineTheme.stroke(reduceTransparency: reduceTransparency),
                            lineWidth: 0.75
                        )
                }
            }
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(RefineTheme.accent)
                        .frame(width: 3)
                        .padding(.vertical, 10)
                        .padding(.leading, 4)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover(perform: onHoverChanged)
    }

    private var rowBackground: Color {
        if isSelected {
            return RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency)
        }
        if isHovered {
            return RefineTheme.controlFill(reduceTransparency: reduceTransparency)
        }
        return .clear
    }
}

private struct HistoryDetail: View {
    var record: PolishRecord
    var points: [KnowledgePoint]
    var usageEvents: [LLMUsageEvent] = []
    var copiedTag: String?
    var isRetrying: Bool
    var isReextractingBilingual: Bool = false
    var isConsolidatingRecord: Bool = false
    @Bindable var viewState: HistoryViewState
    var initialDiffMode: DiffDisplayMode = CandidatePreferences.default.diffMode
    var onCopy: (String, String) -> Void
    var onRetryExtraction: () -> Void
    var onReextractBilingual: () -> Void = {}
    var onConsolidateRecord: () -> Void = {}
    var onCancelConsolidateRecord: () -> Void = {}
    var onHideRecord: () -> Void
    var onViewPointInArchive: (KnowledgePoint) -> Void
    var onHidePoint: (KnowledgePoint) -> Void
    var teachingPoints: [KnowledgePoint] = []
    var allTeachingCount: Int = 0
    var showAllTeachingCards: Bool = false
    var highlightedTeachingPointID: String? = nil
    var annotations: [DiffAnnotation] = []
    var recurrenceCount: (KnowledgePoint) -> Int = { _ in 0 }
    var onToggleTeachingExpansion: () -> Void = {}
    var onHighlightTeachingPoint: (String?) -> Void = { _ in }
    var onOpenWeaknessCluster: (KnowledgePoint) -> Void = { _ in }
    @Environment(\.historyTextLens) private var historyText

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("润色详情与表达复盘")
                            .font(RefineTheme.Font.detailTitle)
                            .foregroundStyle(.primary)
                        Text(headerSubtitle)
                            .font(RefineTheme.Font.detailSubtitle)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        let badge = HistoryPresentation.extractionBadge(record.extractionState)
                        if record.extractionState == ExtractionState.succeeded && !points.isEmpty {
                            RefinePillTag(text: "✓ 已提炼 \(points.count) 个知识点", style: .accent)
                        } else {
                            GlassStatusBadge(text: badge.label, tone: badge.tone, isBusy: badge.isBusy)
                        }
                        RefineIconChip(title: "隐藏", helpText: "隐藏这条记录", action: onHideRecord)
                    }
                }

                // 1. Adopted result first with full / insertsOnly / clean toggle
                polishedSection
                // 2. Source text and compact metadata below
                sourceAndMetadataSection
                // 3. Knowledge points as light chips
                extractionSection
                teachingSection(proxy: proxy)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .onAppear {
            if !viewState.didInitializeDiffMode {
                viewState.detailDiffMode = initialDiffMode
                viewState.didInitializeDiffMode = true
            }
        }
        .onChange(of: highlightedTeachingPointID) { _, newValue in
            guard let newValue else { return }
            proxy.scrollTo("teaching-\(newValue)", anchor: .center)
        }
        }
    }

    @ViewBuilder
    private var extractionSection: some View {
        switch record.extractionState {
        case ExtractionState.succeeded:
            knowledgeSection
        case ExtractionState.failed:
            GlassNoticeBanner(
                HistoryPresentation.extractionFailureMessage(record.extractionError),
                tone: .negative,
                icon: "exclamationmark.circle"
            ) {
                Button("重试") {
                    onRetryExtraction()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(isRetrying)
            }
        default:
            EmptyView()
        }
    }

    private var knowledgeSection: some View {
        let needsBilingualUpgrade = !points.isEmpty && points.contains { !$0.hasBilingualDetails }
        return VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
            HStack(spacing: 6) {
                Text("提炼的知识点 · Knowledge Points")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if !points.isEmpty {
                    Text("\(points.count) 条")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if isConsolidatingRecord {
                    Button {
                        onCancelConsolidateRecord()
                    } label: {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("整理中 · 取消")
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                } else {
                    Button("重新整理") {
                        onConsolidateRecord()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .help("仅针对该条记录重新对齐英语提升档案归属")
                }
                if needsBilingualUpgrade {
                    Button {
                        onReextractBilingual()
                    } label: {
                        HStack(spacing: 4) {
                            if isReextractingBilingual {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                            Text(isReextractingBilingual ? "正在补全双语…" : "重新提炼双语")
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .disabled(isReextractingBilingual)
                    .help("按需重新提炼本条记录的中英双语知识点（失败时保留原英文知识点）")
                }
            }
            if points.isEmpty {
                Text("这次没有需要保存的写法偏好")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(points) { point in
                        KnowledgePointRowView(
                            point: point,
                            onViewInArchive: { onViewPointInArchive(point) },
                            onHidePoint: { onHidePoint(point) }
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func teachingSection(proxy: ScrollViewProxy) -> some View {
        if record.extractionState == ExtractionState.succeeded, !points.isEmpty {
            GlassCard {
                VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                    HStack {
                        Text("本次润色拆解")
                            .font(RefineTheme.Font.sectionTitle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if allTeachingCount > 3 {
                            Button(showAllTeachingCards ? "收起其余说明" : "展开其余 \(allTeachingCount - 3) 条") {
                                onToggleTeachingExpansion()
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                        }
                    }
                    ForEach(teachingPoints) { point in
                        teachingCard(point)
                            .id("teaching-\(point.id)")
                    }
                }
            }
        }
    }

    private func teachingCard(_ point: KnowledgePoint) -> some View {
        let highlighted = highlightedTeachingPointID == point.id
        let annotation = annotations.first(where: { $0.knowledgePointID == point.id })
        let zhTeaching = point.rationaleZh?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let enTeaching = point.rationale?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let teaching = zhTeaching.isEmpty ? enTeaching : zhTeaching
        let recurrence = recurrenceCount(point)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let category = point.resolvedErrorCategory {
                    GlassStatusBadge(text: category.titleZh, tone: .warning)
                }
                if annotation?.anchored == true {
                    GlassStatusBadge(text: "已锚定", tone: .positive)
                }
                Spacer(minLength: 0)
            }
            Text("\(historyText.show(point.sourceSpan ?? "原文片段未标注")) → \(historyText.show(point.preferredText))")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !teaching.isEmpty {
                Text(historyText.show(teaching))
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if recurrence >= 2, point.resolvedErrorCategory != nil {
                Button("近期第 \(recurrence) 次出现 · 查看同类薄弱点") {
                    onOpenWeaknessCluster(point)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(highlighted ? RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency) : RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        }
        .overlay {
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .strokeBorder(
                    highlighted ? GlassMetrics.selectedStrokeColor(reduceTransparency: reduceTransparency) : RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: highlighted ? 1 : 0.75
                )
        }
        .onTapGesture {
            onHighlightTeachingPoint(point.id)
        }
        .onHover { hovering in
            if hovering {
                onHighlightTeachingPoint(point.id)
            }
        }
        .accessibilityAddTraits(.isButton)
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        if let app = record.sourceAppName, !app.isEmpty {
            parts.append("来源：\(app)")
        }
        parts.append(HistoryPresentation.shortTimestamp(record.adoptedAt ?? record.createdAt))
        return parts.joined(separator: " · ")
    }

    private var polishedSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("采纳结果 · 词级 Diff")
                        .font(RefineTheme.Font.sectionTitle)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    RefineSegmentedControl(
                        selection: viewState.detailDiffMode,
                        options: DiffDisplayMode.allCases.map { .init(value: $0, label: $0.title) },
                        onSelect: { viewState.detailDiffMode = $0 }
                    )
                    RefineIconChip(
                        title: copiedTag == "polished" ? "已复制" : "复制结果",
                        isActive: copiedTag == "polished",
                        helpText: "复制采纳后的纯文本"
                    ) {
                        onCopy(historyText.show(record.polishedText ?? ""), "polished")
                    }
                    .disabled((record.polishedText ?? "").isEmpty)
                }
                RefineHairline()
                DiffReadout(
                    diff: WordDiffEngine.diff(
                        original: historyText.show(record.sourceText),
                        polished: historyText.show(record.polishedText ?? "")
                    ),
                    fallback: historyText.show(record.polishedText ?? ""),
                    mode: viewState.detailDiffMode,
                    polishedText: historyText.show(record.polishedText ?? ""),
                    polishedMarks: [],
                    originalText: historyText.show(record.sourceText),
                    originalMarks: [],
                    annotationSpans: annotations.filter(\.anchored).compactMap { annotation in
                        annotation.sourceSpan ?? annotation.preferredText
                    },
                    selectedAnnotationSpan: annotations.first(where: { $0.knowledgePointID == highlightedTeachingPointID }).flatMap { $0.sourceSpan ?? $0.preferredText },
                    onSelectAnnotation: { span in
                        if let match = annotations.first(where: { ($0.sourceSpan ?? $0.preferredText) == span }) {
                            onHighlightTeachingPoint(match.knowledgePointID)
                        }
                    }
                )
                .font(RefineTheme.Font.candidateBody)
                .lineSpacing(4)
            }
        }
    }

    private var sourceAndMetadataSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("原文草稿")
                        .font(RefineTheme.Font.sectionTitle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    RefineIconChip(
                        title: copiedTag == "source" ? "已复制" : "复制原文",
                        isActive: copiedTag == "source",
                        helpText: "复制原文"
                    ) {
                        onCopy(historyText.show(record.sourceText), "source")
                    }
                }

                Text(historyText.show(record.sourceText))
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                RefineHairline()

                HStack(spacing: 18) {
                    MetadataItem(title: "风格", value: HistoryPresentation.styleTitle(record))
                    MetadataItem(title: "模型", value: HistoryPresentation.modelSummary(provider: record.provider, model: record.model))
                    MetadataItem(title: "来源应用", value: record.sourceAppName ?? "草稿输入")
                    Spacer(minLength: 0)
                }

                fastOrSlowTelemetryView
            }
        }
    }

    @ViewBuilder
    private var fastOrSlowTelemetryView: some View {
        let fastEvent = usageEvents.first { $0.loopType == .fast }
        let slowEvent = usageEvents.last { $0.loopType == .slow }
        if fastEvent != nil || slowEvent != nil || record.extractionState == ExtractionState.running {
            RefineHairline()
            VStack(alignment: .leading, spacing: 6) {
                if let fast = fastEvent {
                    MetadataItem(title: "快速润色消耗", value: HistoryPresentation.formatUsageLine(fast))
                }
                if let slow = slowEvent {
                    MetadataItem(title: "后台提炼消耗", value: HistoryPresentation.formatUsageLine(slow))
                } else if record.extractionState == ExtractionState.running {
                    MetadataItem(title: "后台提炼消耗", value: "提炼中…")
                }
            }
        }
    }
}

private struct KnowledgePointRowView: View {
    var point: KnowledgePoint
    var onViewInArchive: () -> Void
    var onHidePoint: () -> Void
    @Environment(\.historyTextLens) private var historyText

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                RefinePillTag(
                    text: HistoryPresentation.knowledgeKindBilingualTitle(point.kind),
                    style: .neutral
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(point.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(RefineTheme.accent)
                    if let titleZh = point.titleZh?.trimmingCharacters(in: .whitespacesAndNewlines), !titleZh.isEmpty {
                        Text(titleZh)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                }
                Spacer(minLength: 4)
                if let confidence = point.confidence {
                    Text(HistoryPresentation.confidenceText(confidence))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                RefineIconChip(title: "在档案中查看", helpText: "跳转到档案簇", action: onViewInArchive)
                RefineIconChip(title: "隐藏", helpText: "隐藏这条知识点", action: onHidePoint)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Prefer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(RefineTheme.accent)
                    Text(historyText.show(point.preferredText))
                        .font(RefineTheme.Font.expandedToneText)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let preferredZh = point.preferredZh?.trimmingCharacters(in: .whitespacesAndNewlines), !preferredZh.isEmpty {
                    Text("中文释义：\(historyText.show(preferredZh))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if let category = point.resolvedErrorCategory {
                GlassStatusBadge(text: category.titleZh, tone: .warning)
            }

            if let patternTitle = point.patternTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !patternTitle.isEmpty {
                Text("模式：\(patternTitle)")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines), !span.isEmpty {
                Text("原文片段：\(historyText.show(span))")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            let enRationale = point.rationale?.trimmingCharacters(in: .whitespacesAndNewlines)
            let zhRationale = point.rationaleZh?.trimmingCharacters(in: .whitespacesAndNewlines)
            if (enRationale != nil && !enRationale!.isEmpty) || (zhRationale != nil && !zhRationale!.isEmpty) {
                VStack(alignment: .leading, spacing: 3) {
                    if let enRationale, !enRationale.isEmpty {
                        Text("Prefer 解释 (EN)：\(historyText.show(enRationale))")
                            .font(RefineTheme.Font.hint)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let zhRationale, !zhRationale.isEmpty {
                        Text("为什么更地道：\(historyText.show(zhRationale))")
                            .font(RefineTheme.Font.hint)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .strokeBorder(
                    RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: 0.75
                )
        )
    }
}

struct MetadataItem: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}

enum HistoryPresentation {
    static func formatUsageLine(_ event: LLMUsageEvent) -> String {
        let duration = event.durationMs < 1000
            ? "\(event.durationMs)ms"
            : String(format: "%.2fs", Double(event.durationMs) / 1000.0)
        var parts: [String] = ["耗时 \(duration)"]
        if let ttft = event.ttftMs {
            parts.append("首字 \(ttft)ms")
        }
        let prefix = event.usageSource == .estimated ? "~" : ""
        parts.append("\(prefix)\(event.promptTokens) 输入 / \(prefix)\(event.completionTokens) 输出 tok")
        if let cached = event.cachedTokens, cached > 0 {
            parts.append("缓存命中 \(cached) tok")
        }
        if event.outcome == .failed {
            parts.append("失败")
        }
        return parts.joined(separator: " · ")
    }

    static func styleTitle(_ record: PolishRecord) -> String {
        if let snapshot = record.styleNameSnapshot?.trimmingCharacters(in: .whitespacesAndNewlines),
           !snapshot.isEmpty {
            return snapshot
        }
        if let styleID = record.styleID, let builtin = PolishStyleID.builtinTone(for: styleID) {
            return builtin.title
        }
        return toneTitle(record.tone)
    }

    static func toneTitle(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "未指定风格" }
        if raw == "syntax_fix" || raw == PolishStyleID.syntaxFix {
            return "语法纠错"
        }
        if let preset = TonePreset(rawValue: raw) {
            return preset.title
        }
        return raw
    }

    static func modelSummary(provider: String?, model: String?) -> String {
        let providerLabel = ProviderCatalog.displayName(forRawID: provider) ?? provider
        switch (providerLabel, model) {
        case let (p?, m?) where !p.isEmpty && !m.isEmpty:
            return "\(p) · \(m)"
        case let (_, m?) where !m.isEmpty:
            return m
        case let (p?, _) where !p.isEmpty:
            return p
        default:
            return "未记录"
        }
    }

    static func extractionBadge(_ state: String) -> (label: String, tone: GlassStatusTone, isBusy: Bool) {
        switch state {
        case ExtractionState.succeeded:
            return ("知识已提炼", .positive, false)
        case ExtractionState.running:
            return ("提炼中", .neutral, true)
        case ExtractionState.failed:
            return ("提炼失败", .negative, false)
        case ExtractionState.notStarted:
            return ("未提炼", .neutral, false)
        default:
            return (state, .neutral, false)
        }
    }

    static func shortTimestamp(_ iso: String) -> String {
        let replaced = iso.replacingOccurrences(of: "T", with: " ")
        if replaced.count >= 16 {
            return String(replaced.prefix(16))
        }
        return replaced
    }

    static func errorCategoryTitle(_ raw: String?) -> String {
        ErrorCategory.parse(raw)?.titleZh ?? "未知错因"
    }

    static func weaknessTrendTitle(_ trend: WeaknessTrend) -> String? {
        switch trend {
        case .recentHigh: "近期高频"
        case .declining: "逐步减少"
        case .hidden: nil
        }
    }

    static func knowledgeKindTitle(_ kind: String) -> String {
        switch kind {
        case "term":
            return "术语"
        case "phrasing":
            return "固定说法"
        case "tone":
            return "语气"
        case "glossary":
            return "词汇对照"
        default:
            return kind
        }
    }

    static func knowledgeKindBilingualTitle(_ kind: String) -> String {
        switch kind {
        case "term":
            return "术语 · Term"
        case "phrasing":
            return "固定说法 · Phrasing"
        case "tone":
            return "语气 · Tone"
        case "glossary":
            return "词汇对照 · Glossary"
        default:
            return kind
        }
    }

    static func confidenceText(_ confidence: Double) -> String {
        String(format: "%.2f", confidence)
    }

    static func extractionFailureMessage(_ code: String?) -> String {
        let prefix = "提炼没有保存，润色已保留"
        guard let code, let failure = ExtractionFailure(rawValue: code) else {
            return "\(prefix)。"
        }
        switch failure {
        case .unreachable:
            return "\(prefix)。当前无法连接模型服务或请求超时。"
        case .rejected:
            return "\(prefix)。密钥被拒绝或额度不足。"
        case .unreadable:
            return "\(prefix)。模型返回的内容无法按约定读取。"
        case .refused:
            return "\(prefix)。模型拒绝了这次提炼请求。"
        case .unconfigured:
            return "\(prefix)。当前没有可用的模型提供商或密钥。"
        case .interrupted:
            return "\(prefix)。上次提炼未能完成，已自动中止。"
        case .unsupportedStructuredOutput:
            return "\(prefix)。当前端点或模型不支持结构化输出，可在设置中切换后台提炼模型或关闭后台提炼。"
        }
    }
}
