import SwiftUI
import RefineCore

/// Lightweight `⌘K` quick jump & settings search overlay for History and Settings windows.
struct QuickJumpPaletteView: View {
    @Binding var isPresented: Bool
    var onSelect: (QuickJumpEntry) -> Void

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var results: [QuickJumpEntry] {
        QuickJumpCatalog.search(query: query)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(reduceTransparency ? 0.35 : 0.20)
                .ignoresSafeArea()
                .onTapGesture {
                    isPresented = false
                }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)

                        TextField("搜索设置项或历史分区（如 Ollama、脱敏、翻译快捷键）…", text: $query)
                            .textFieldStyle(.plain)
                            .font(.callout)
                            .focused($isSearchFocused)
                            .accessibilityLabel("快速跳转与设置搜索")
                            .onSubmit {
                                confirmSelection()
                            }

                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清空搜索")
                        }

                        RefineKeycap(text: "Esc")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                            .fill(RefineTheme.trayFill(reduceTransparency: reduceTransparency))
                    )

                    RefineHairline()

                    if results.isEmpty {
                        Text("没有找到匹配的分区或设置项")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                                    let isSelected = index == selectedIndex
                                    Button {
                                        isPresented = false
                                        onSelect(entry)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: entry.icon)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(isSelected ? RefineTheme.accent : .secondary)
                                                .frame(width: 18)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.title)
                                                    .font(.callout.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                Text(entry.categoryTitle)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }

                                            Spacer(minLength: 4)

                                            if isSelected {
                                                RefineKeycap(text: "↩", accented: true)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                                                .fill(isSelected
                                                      ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                                                      : .clear)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(entry.title)，\(entry.categoryTitle)")
                                    .accessibilityHint("回车跳转")
                                }
                            }
                        }
                        .frame(maxHeight: 280)
                    }
                }
            }
            .frame(width: 480)
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
            .padding(24)
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                selectedIndex = max(0, selectedIndex - 1)
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !results.isEmpty {
                selectedIndex = min(results.count - 1, selectedIndex + 1)
            }
            return .handled
        }
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
    }

    private func confirmSelection() {
        let current = results
        guard !current.isEmpty else { return }
        let clamped = min(max(0, selectedIndex), current.count - 1)
        let target = current[clamped]
        isPresented = false
        onSelect(target)
    }
}
