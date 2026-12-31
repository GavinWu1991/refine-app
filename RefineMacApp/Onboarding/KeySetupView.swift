import AppKit
import SwiftUI
import RefineCore
import RefineMacSystem

struct KeySetupView: View {
    let bootstrap: AppBootstrap
    var navigation: SettingsNavigationState = SettingsNavigationState()

    var body: some View {
        if let model = bootstrap.keys {
            KeySetupContent(
                bootstrap: bootstrap,
                model: model,
                shortcuts: model.shortcuts,
                candidatePreferences: bootstrap.candidatePreferences,
                privacyPreferences: bootstrap.privacyPreferences,
                customRedactionLibrary: bootstrap.customRedactionLibrary,
                styleLibrary: bootstrap.styleLibrary,
                voiceProfile: bootstrap.voiceProfile,
                navigation: navigation
            )
        } else if let error = bootstrap.launchError {
            VStack(spacing: GlassMetrics.itemSpacing) {
                GlassCard {
                    GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.circle")
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("正在启动…")
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct KeySetupContent: View {
    let bootstrap: AppBootstrap
    @Bindable var model: KeySetupModel
    @Bindable var shortcuts: ShortcutRecorderModel
    var candidatePreferences: CandidatePreferenceStore
    var privacyPreferences: PrivacyPreferenceStore
    var customRedactionLibrary: CustomRedactionLibraryModel?
    var styleLibrary: StyleLibraryModel?
    var voiceProfile: VoiceProfileModel?
    @Bindable var navigation: SettingsNavigationState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 192)

            Rectangle()
                .fill(RefineTheme.divider)
                .frame(width: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                    GlassSectionHeader(
                        navigation.selectedTab.title,
                        subtitle: navigation.selectedTab.subtitle,
                        prominent: true
                    )

                    switch navigation.selectedTab {
                    case .general:
                        GeneralSettingsView(
                            candidatePreferences: candidatePreferences,
                            styleLibrary: styleLibrary,
                            updateCoordinator: bootstrap.updateCoordinator,
                            onOpenStyleOrdering: { selectTab(.styles, stylesAnchor: .styleOrdering) },
                            onOpenSceneTones: { selectTab(.styles, stylesAnchor: .sceneTones) },
                            onReviewPreferencesChanged: { [weak bootstrap] in
                                bootstrap?.history?.applyReviewPreferenceChange()
                                bootstrap?.refreshReviewBadge()
                            }
                        )
                    case .shortcuts:
                        ShortcutsAndPermissionsView(
                            model: model,
                            shortcuts: shortcuts,
                            syntaxFixShortcuts: model.syntaxFixShortcuts,
                            translateShortcuts: model.translateShortcuts
                        )
                    case .models:
                        ModelSettingsView(model: model, remoteCatalog: bootstrap.remoteCatalog)
                    case .styles:
                        if let styleLibrary {
                            CustomStylesSettingsView(
                                model: styleLibrary,
                                candidatePreferences: candidatePreferences,
                                navigation: navigation,
                                onOpenModelSettings: { selectTab(.models) }
                            )
                        }
                    case .voiceProfile:
                        if let voiceProfile {
                            VoiceProfileSettingsView(
                                model: voiceProfile,
                                onOpenModelSettings: { selectTab(.models) }
                            )
                        }
                    case .privacy:
                        PrivacySettingsView(
                            privacyPreferences: privacyPreferences,
                            customLibrary: customRedactionLibrary,
                            protectedTermsRepo: bootstrap.protectedTermsRepo
                        )
                    }
                }
                .padding(GlassMetrics.pagePadding)
            }
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Hidden ⌘1–⌘6 tab-switching shortcuts
            HStack(spacing: 0) {
                ForEach(SettingsTab.allCases) { tab in
                    Button(tab.title) {
                        selectTab(tab)
                    }
                    .keyboardShortcut(tab.shortcutDigit, modifiers: .command)
                }
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .sheet(isPresented: Binding(
            get: { customRedactionLibrary?.isLibrarySheetPresented ?? false },
            set: { value in customRedactionLibrary?.isLibrarySheetPresented = value }
        )) {
            if let library = customRedactionLibrary {
                CustomRedactionLibraryView(
                    model: library,
                    privacyPreferences: privacyPreferences
                )
            }
        }
        .onChange(of: navigation.selectedTab) { oldValue, newValue in
            if oldValue == .shortcuts && newValue != .shortcuts && shortcuts.isRecording {
                shortcuts.stop()
            }
        }
        .onAppear {
            model.refreshSystemState()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("设置")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(GuideStatus.settingsStatus(activeSummary: model.activeModelSummary))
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
                    ForEach(SettingsTabGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            RefineSidebarGroupHeader(title: group.title)

                            ForEach(group.tabs) { tab in
                                RefineSidebarRow(
                                    title: tab.title,
                                    icon: tab.icon,
                                    isSelected: navigation.selectedTab == tab,
                                    needsAttention: needsAttention(for: tab),
                                    onSelect: { selectTab(tab) }
                                )
                            }
                        }
                    }
                }
                .padding(10)
            }
            .scrollContentBackground(.hidden)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func needsAttention(for tab: SettingsTab) -> Bool {
        switch tab {
        case .models:
            return model.activeModelSummary == nil
        case .shortcuts:
            return !model.accessibilityTrusted
        default:
            return false
        }
    }

    private func selectTab(_ next: SettingsTab, stylesAnchor: StylesSettingsAnchor? = nil) {
        if navigation.selectedTab == .shortcuts && next != .shortcuts && shortcuts.isRecording {
            shortcuts.stop()
        }
        guard navigation.selectedTab != next else {
            if let stylesAnchor, next == .styles {
                navigation.stylesAnchor = stylesAnchor
            }
            return
        }
        navigation.stylesAnchor = stylesAnchor
        if reduceMotion {
            navigation.selectedTab = next
        } else {
            withAnimation(.easeOut(duration: 0.14)) {
                navigation.selectedTab = next
            }
        }
    }
}
