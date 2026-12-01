import SwiftUI
import RefineCore

struct CustomStylesSettingsView: View {
    @Bindable var model: StyleLibraryModel
    var onOpenModelSettings: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var dropTargetID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            headerCard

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

                Button("+ 新建风格") {
                    model.startCreate()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(!model.canCreateCustomStyle)
                .help(model.canCreateCustomStyle
                      ? "创建新的自定义润色风格"
                      : "已达自定义风格上限（\(model.quotaPolicy.maxCustomStyles) 个），请删除不常用风格后再新建")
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
                    Button("编辑") {
                        model.startEdit(style)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)

                    Button("删除") {
                        model.deleteCustomStyle(id: style.id)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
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
}
