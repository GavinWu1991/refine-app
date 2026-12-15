import Foundation
import RefineCore

enum StylePreviewStatus: Equatable {
    case idle
    case streaming
    case completed(truncated: Bool)
    case failed(String)
    case cancelled
}

@MainActor
@Observable
final class StyleLibraryModel {
    private(set) var catalog: ResolvedStyleCatalog
    private(set) var isLoading = false
    private(set) var statusMessage: String?
    private(set) var statusIsError = false

    // Editor sheet state
    var isEditorPresented = false
    private(set) var editingStyleID: String?
    var formName = ""
    var formSummary = ""
    var formInstruction = ""
    var formTargetLocale = ""
    private(set) var formError: String?
    private(set) var isSaving = false

    // Q1 live streaming test preview state
    var previewDraft = "请帮我跟进一下 PROJ-123 的接口改动，今天下班前能不能发个 PR？"
    private(set) var previewOutput = ""
    private(set) var previewStatus: StylePreviewStatus = .idle
    private(set) var previewNeedsModelSetup = false

    let quotaPolicy: StyleQuotaPolicy
    private let repository: any PolishStyleRepository
    private let fastCredentialsProvider: @Sendable () -> LLMCredentials?
    var onCatalogChanged: @MainActor (ResolvedStyleCatalog) -> Void = { _ in }

    private var previewTask: Task<Void, Never>?
    private var previewToken: UUID?

    init(
        repository: any PolishStyleRepository,
        quotaPolicy: StyleQuotaPolicy = .localDefault,
        fastCredentialsProvider: @escaping @Sendable () -> LLMCredentials? = { nil }
    ) {
        self.repository = repository
        self.quotaPolicy = quotaPolicy
        self.fastCredentialsProvider = fastCredentialsProvider
        self.catalog = StyleOrderResolver.resolve(
            customStyles: [],
            orderEntries: [],
            policy: quotaPolicy
        )
    }

    var isEditingExisting: Bool {
        editingStyleID != nil
    }

    var canCreateCustomStyle: Bool {
        catalog.canCreateCustomStyle
    }

    var isOverQuota: Bool {
        catalog.isOverQuota
    }

    var activeCustomCount: Int {
        catalog.activeCustomCount
    }

    func reload() {
        isLoading = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let custom = try await repository.fetchActiveCustomStyles()
                let orders = try await repository.fetchOrderEntries()
                let resolved = StyleOrderResolver.resolve(
                    customStyles: custom,
                    orderEntries: orders,
                    policy: quotaPolicy
                )
                self.catalog = resolved
                self.isLoading = false
                self.onCatalogChanged(resolved)
            } catch {
                self.isLoading = false
                self.statusMessage = userMessage(for: error)
                self.statusIsError = true
            }
        }
    }

    func reloadSyncForStartup() async {
        do {
            let custom = try await repository.fetchActiveCustomStyles()
            let orders = try await repository.fetchOrderEntries()
            let resolved = StyleOrderResolver.resolve(
                customStyles: custom,
                orderEntries: orders,
                policy: quotaPolicy
            )
            catalog = resolved
            onCatalogChanged(resolved)
        } catch {
            statusMessage = userMessage(for: error)
            statusIsError = true
        }
    }

    func startCreate() {
        statusMessage = nil
        statusIsError = false
        guard canCreateCustomStyle else {
            statusMessage = "自定义风格已达上限（\(activeCustomCount)/\(quotaPolicy.maxCustomStyles)），请删除不常用风格后再新建。"
            statusIsError = true
            return
        }
        editingStyleID = nil
        formName = ""
        formSummary = ""
        formInstruction = ""
        formTargetLocale = ""
        formError = nil
        resetPreview()
        isEditorPresented = true
    }

    func startEdit(_ style: PolishStyle) {
        guard !style.isBuiltin else { return }
        statusMessage = nil
        statusIsError = false
        editingStyleID = style.id
        formName = style.name
        formSummary = style.summary ?? ""
        formInstruction = style.instruction
        formTargetLocale = style.targetLocale ?? ""
        formError = nil
        resetPreview()
        isEditorPresented = true
    }

    func applyStarterPreset(_ preset: StyleStarterPreset) {
        formName = preset.name
        formSummary = preset.summary
        formInstruction = preset.instruction
        formTargetLocale = preset.targetLocale ?? ""
        formError = nil
    }

    func dismissEditor() {
        stopLivePreview()
        isEditorPresented = false
        formError = nil
    }

    func saveEditor() {
        guard !isSaving else { return }
        formError = nil

        let now = Timestamp.string()
        let draftStyle: PolishStyle
        if let editingStyleID, let existing = catalog.customStyles.first(where: { $0.id == editingStyleID }) {
            draftStyle = PolishStyle(
                id: existing.id,
                source: .custom,
                name: formName,
                summary: formSummary,
                instruction: formInstruction,
                targetLocale: formTargetLocale,
                advancedConfigJSON: existing.advancedConfigJSON,
                createdAt: existing.createdAt,
                updatedAt: now,
                deletedAt: nil
            )
        } else {
            draftStyle = PolishStyle.newCustom(
                name: formName,
                summary: formSummary,
                instruction: formInstruction,
                targetLocale: formTargetLocale,
                now: now
            )
        }

        let validated: PolishStyle
        do {
            validated = try StyleValidator.validateCustom(draftStyle)
        } catch let error as StyleValidationError {
            formError = error.localizedDescription
            return
        } catch {
            formError = userMessage(for: error)
            return
        }

        isSaving = true
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await repository.upsertCustomStyle(validated, quotaPolicy: quotaPolicy)
                let custom = try await repository.fetchActiveCustomStyles()
                let orders = try await repository.fetchOrderEntries()
                let resolved = StyleOrderResolver.resolve(
                    customStyles: custom,
                    orderEntries: orders,
                    policy: quotaPolicy
                )
                self.catalog = resolved
                self.isSaving = false
                self.stopLivePreview()
                self.isEditorPresented = false
                self.statusMessage = self.editingStyleID == nil ? "已创建自定义风格「\(validated.name)」。" : "已保存风格「\(validated.name)」。"
                self.statusIsError = false
                PolishResultCache.shared.invalidateAll()
                self.onCatalogChanged(resolved)
            } catch let error as StyleValidationError {
                self.isSaving = false
                self.formError = error.localizedDescription
            } catch {
                self.isSaving = false
                self.formError = userMessage(for: error)
            }
        }
    }

    func deleteCustomStyle(id: String) {
        guard !PolishStyleID.isBuiltin(id) else { return }
        let removedName = catalog.style(for: id)?.name ?? "自定义风格"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.softDeleteCustomStyle(id: id, at: Timestamp.string())
                let custom = try await repository.fetchActiveCustomStyles()
                let orders = try await repository.fetchOrderEntries()
                let resolved = StyleOrderResolver.resolve(
                    customStyles: custom,
                    orderEntries: orders,
                    policy: quotaPolicy
                )
                self.catalog = resolved
                self.statusMessage = "已删除风格「\(removedName)」。"
                self.statusIsError = false
                PolishResultCache.shared.invalidateAll()
                self.onCatalogChanged(resolved)
            } catch {
                self.statusMessage = userMessage(for: error)
                self.statusIsError = true
            }
        }
    }

    func moveStyleUp(id: String) {
        guard let index = catalog.orderedStyles.firstIndex(where: { $0.id == id }), index > 0 else { return }
        moveStyle(id: id, toIndex: index - 1)
    }

    func moveStyleDown(id: String) {
        let styles = catalog.orderedStyles
        guard let index = styles.firstIndex(where: { $0.id == id }), index + 1 < styles.count else { return }
        moveStyle(id: id, toIndex: index + 1)
    }

    func moveStyle(draggedID: String, toTargetID targetID: String) {
        guard draggedID != targetID,
              let fromIndex = catalog.orderedStyles.firstIndex(where: { $0.id == draggedID }),
              let toIndex = catalog.orderedStyles.firstIndex(where: { $0.id == targetID })
        else { return }
        var reordered = catalog.orderedStyles
        let moved = reordered.remove(at: fromIndex)
        reordered.insert(moved, at: toIndex)
        commitOrder(reordered)
    }

    func moveStyle(id: String, toIndex destinationIndex: Int) {
        var reordered = catalog.orderedStyles
        guard let currentIndex = reordered.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, min(reordered.count - 1, destinationIndex))
        guard currentIndex != clamped else { return }
        let moved = reordered.remove(at: currentIndex)
        reordered.insert(moved, at: clamped)
        commitOrder(reordered)
    }

    private func commitOrder(_ reordered: [PolishStyle]) {
        let orderedIDs = reordered.map(\.id)
        let syntheticEntries = orderedIDs.enumerated().map { index, id in
            StyleOrderEntry(styleID: id, sortRank: Double((index + 1) * 1000))
        }
        let optimistic = StyleOrderResolver.resolve(
            customStyles: catalog.customStyles,
            orderEntries: syntheticEntries,
            policy: quotaPolicy
        )
        catalog = optimistic
        onCatalogChanged(optimistic)

        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.saveOrder(orderedIDs, at: Timestamp.string())
            } catch {
                self.statusMessage = userMessage(for: error)
                self.statusIsError = true
                self.reload()
            }
        }
    }

    // MARK: - Live Preview (Q1)

    func runLivePreview() {
        stopLivePreview(markCancelled: false)
        previewNeedsModelSetup = false

        let trimmedDraft = previewDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDraft.isEmpty else {
            previewStatus = .failed("请先输入一段示例草稿后再试写。")
            return
        }
        let trimmedInstruction = formInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInstruction.isEmpty else {
            previewStatus = .failed("请先填写风格指令后再试写。")
            return
        }

        let candidateName = formName.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateLocale = formTargetLocale.trimmingCharacters(in: .whitespacesAndNewlines)
        let previewStyle = PolishStyle.newCustom(
            name: candidateName.isEmpty ? "试写预览" : candidateName,
            summary: nil,
            instruction: trimmedInstruction,
            targetLocale: candidateLocale.isEmpty ? nil : candidateLocale
        )

        guard let ready = fastCredentialsProvider() else {
            previewNeedsModelSetup = true
            previewStatus = .failed("还没有可用的大模型配置，请先在「常规与模型」完成配置。")
            return
        }

        let token = UUID()
        previewToken = token
        previewOutput = ""
        previewStatus = .streaming

        let request = PolishRequest(
            sourceText: previewDraft,
            style: previewStyle,
            targetLocale: nil,
            credentials: ready
        )
        let client = AnthropicClient.make(wireProtocol: ready.wireProtocol)

        previewTask = Task { [weak self] in
            do {
                var accumulated = ""
                var wasTruncated = false
                for try await chunk in client.stream(request) {
                    try Task.checkCancellation()
                    guard let self, self.previewToken == token else { return }
                    switch chunk {
                    case .delta(let piece):
                        accumulated += piece
                        self.previewOutput = accumulated
                    case .usage:
                        break
                    case .finished(let truncated):
                        wasTruncated = truncated
                    }
                }
                guard let self, self.previewToken == token else { return }
                self.previewTask = nil
                if accumulated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.previewStatus = .failed("模型未返回有效正文。")
                } else {
                    self.previewStatus = .completed(truncated: wasTruncated)
                }
            } catch is CancellationError {
                guard let self, self.previewToken == token else { return }
                self.previewTask = nil
                self.previewStatus = .cancelled
            } catch {
                guard let self, self.previewToken == token else { return }
                self.previewTask = nil
                if PolishFailure.isCancellation(error) {
                    self.previewStatus = .cancelled
                } else {
                    let failure = PolishFailure.classify(error: error)
                    self.previewStatus = .failed(failureMessage(failure))
                }
            }
        }
    }

    func stopLivePreview(markCancelled: Bool = true) {
        previewTask?.cancel()
        previewTask = nil
        previewToken = nil
        if markCancelled && previewStatus == .streaming {
            previewStatus = .cancelled
        }
    }

    private func resetPreview() {
        stopLivePreview(markCancelled: false)
        previewOutput = ""
        previewStatus = .idle
        previewNeedsModelSetup = false
    }
}
