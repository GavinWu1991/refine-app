import AppKit
import Foundation
import RefineCore
import UniformTypeIdentifiers

enum CustomRuleFilter: Equatable, Hashable {
    case all
    case literal
    case regex
    case tag(CustomRedactionTag)
    case disabled

    var title: String {
        switch self {
        case .all: return "全部"
        case .literal: return "精确词"
        case .regex: return "正则"
        case .tag(let tag): return tag.displayName
        case .disabled: return "已停用"
        }
    }
}

@MainActor
@Observable
final class CustomRedactionLibraryModel {
    private let repository: any CustomRedactionRuleRepository
    private let privacyPreferences: PrivacyPreferenceStore

    private(set) var rules: [CustomRedactionRule] = []
    private(set) var compiledRules: CompiledCustomRules = .empty
    private(set) var loadError: String?

    var searchQuery = ""
    var activeFilter: CustomRuleFilter = .all
    var temporarilyRevealedRuleID: String?
    var highlightedRuleID: String?

    /// Soft-deleted rule available for single-session undo.
    private(set) var undoDeletedRule: CustomRedactionRule?
    private(set) var statusBanner: (message: String, isError: Bool)?

    /// Import preview awaiting user confirmation (incremental merge, never overwrites).
    var pendingImportPreview: RedactionImportPreview?
    var isExportSheetPresented = false
    var exportExcludeSecrets = true

    /// Sheet / editor presentation state driven from either Settings or Candidate Panel quick actions.
    var isLibrarySheetPresented = false
    var isEditorPresented = false
    var isBulkAddPresented = false
    var isSandboxExpanded = false
    var bulkText = ""
    var bulkTag: CustomRedactionTag = .project
    var bulkCaseInsensitive = true
    var bulkWholeWord = true
    var bulkRedactInHistory = false
    var editingRuleID: String?
    var editorDraft = CustomRedactionRuleDraft()
    var confirmedShortWordWarning = false
    let sandboxModel = OfflineRedactionSandboxModel()

    init(
        repository: any CustomRedactionRuleRepository,
        privacyPreferences: PrivacyPreferenceStore
    ) {
        self.repository = repository
        self.privacyPreferences = privacyPreferences
    }

    var isMaskModeEnabled: Bool {
        get { privacyPreferences.preferences.maskCustomLibraryByDefault }
        set {
            privacyPreferences.update { $0.maskCustomLibraryByDefault = newValue }
            if newValue {
                temporarilyRevealedRuleID = nil
            }
        }
    }

    var enabledCount: Int {
        rules.filter(\.isEnabled).count
    }

    var totalCount: Int {
        rules.count
    }

    var hasSecretRules: Bool {
        rules.contains { $0.semanticTag == .secret }
    }

    var tagCounts: [(tag: CustomRedactionTag, count: Int)] {
        CustomRedactionTag.allCases.compactMap { tag in
            let count = rules.filter { $0.semanticTag == tag }.count
            return count > 0 ? (tag, count) : nil
        }
    }

    var filteredRules: [CustomRedactionRule] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return rules.filter { rule in
            switch activeFilter {
            case .all:
                break
            case .literal:
                guard rule.matchMode == .literal else { return false }
            case .regex:
                guard rule.matchMode == .regex else { return false }
            case .tag(let tag):
                guard rule.semanticTag == tag else { return false }
            case .disabled:
                guard !rule.isEnabled else { return false }
            }

            guard !query.isEmpty else { return true }
            if rule.pattern.lowercased().contains(query) { return true }
            if rule.semanticTag.displayName.lowercased().contains(query) { return true }
            if let note = rule.note, note.lowercased().contains(query) { return true }
            return false
        }
    }

    var currentValidation: RedactionRuleValidationResult {
        RedactionRuleValidator.validate(
            draft: editorDraft,
            existingRules: rules,
            editingRuleID: editingRuleID
        )
    }

    func isRuleInvalid(_ rule: CustomRedactionRule) -> Bool {
        compiledRules.invalidRuleIDs.contains(rule.id)
    }

    func reload() {
        Task { [weak self] in
            await self?.loadFromStorage()
        }
    }

    func loadFromStorage() async {
        do {
            let loaded = try await repository.listActive()
            rules = loaded
            compiledRules = CompiledCustomRules.compile(loaded)
            loadError = nil
        } catch {
            loadError = userMessage(for: error)
        }
    }

    func openLibrary(prefillPattern: String? = nil) {
        isLibrarySheetPresented = true
        reload()
        if let prefillPattern {
            let trimmed = prefillPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                startAddNew(prefillPattern: trimmed)
            }
        }
    }

    func startAddNew(prefillPattern: String = "", tag: CustomRedactionTag = .term, note: String = "") {
        editingRuleID = nil
        editorDraft = CustomRedactionRuleDraft(
            pattern: prefillPattern,
            matchMode: .literal,
            caseInsensitive: true,
            wholeWord: !CustomRedactionRule.containsCJK(prefillPattern),
            semanticTag: tag,
            redactInHistory: tag == .secret,
            isEnabled: true,
            note: note
        )
        confirmedShortWordWarning = false
        isEditorPresented = true
    }

    func startEdit(_ rule: CustomRedactionRule) {
        editingRuleID = rule.id
        editorDraft = CustomRedactionRuleDraft(rule: rule)
        confirmedShortWordWarning = false
        isEditorPresented = true
    }

    func saveEditorDraft() {
        let validation = currentValidation
        guard validation.canSave else { return }
        if validation.warnings.contains(where: { $0.kind == .shortOrStopword }) && !confirmedShortWordWarning {
            return
        }

        let now = Timestamp.string()
        let trimmedPattern = editorDraft.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule: CustomRedactionRule
        if let editingID = editingRuleID, let existing = rules.first(where: { $0.id == editingID }) {
            rule = CustomRedactionRule(
                id: existing.id,
                pattern: trimmedPattern,
                matchMode: editorDraft.matchMode,
                caseInsensitive: editorDraft.caseInsensitive,
                wholeWord: editorDraft.matchMode == .literal ? editorDraft.wholeWord : false,
                semanticTag: editorDraft.semanticTag,
                redactInHistory: editorDraft.redactInHistory || editorDraft.semanticTag == .secret,
                isEnabled: editorDraft.isEnabled,
                note: editorDraft.note,
                createdAt: existing.createdAt,
                updatedAt: now
            )
        } else {
            rule = CustomRedactionRule(
                pattern: trimmedPattern,
                matchMode: editorDraft.matchMode,
                caseInsensitive: editorDraft.caseInsensitive,
                wholeWord: editorDraft.matchMode == .literal ? editorDraft.wholeWord : false,
                semanticTag: editorDraft.semanticTag,
                redactInHistory: editorDraft.redactInHistory || editorDraft.semanticTag == .secret,
                isEnabled: editorDraft.isEnabled,
                note: editorDraft.note,
                createdAt: now,
                updatedAt: now
            )
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.upsert(rule)
                isEditorPresented = false
                editingRuleID = nil
                statusBanner = nil
                await loadFromStorage()
            } catch {
                statusBanner = (userMessage(for: error), true)
            }
        }
    }

    func toggleEnabled(_ rule: CustomRedactionRule) {
        var updated = rule
        updated.isEnabled.toggle()
        updated.updatedAt = Timestamp.string()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.upsert(updated)
                await loadFromStorage()
            } catch {
                statusBanner = (userMessage(for: error), true)
            }
        }
    }

    func softDelete(_ rule: CustomRedactionRule) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.softDelete(id: rule.id, at: Timestamp.string())
                undoDeletedRule = rule
                if temporarilyRevealedRuleID == rule.id {
                    temporarilyRevealedRuleID = nil
                }
                await loadFromStorage()
            } catch {
                statusBanner = (userMessage(for: error), true)
            }
        }
    }

    func undoLastDelete() {
        guard let deleted = undoDeletedRule else { return }
        undoDeletedRule = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.restoreDeleted(id: deleted.id, at: Timestamp.string())
                await loadFromStorage()
            } catch {
                statusBanner = (userMessage(for: error), true)
            }
        }
    }

    func dismissUndoBanner() {
        undoDeletedRule = nil
    }

    func commitImportPreview(_ preview: RedactionImportPreview) {
        guard !preview.toInsert.isEmpty else {
            pendingImportPreview = nil
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.insertBatch(preview.toInsert)
                pendingImportPreview = nil
                isBulkAddPresented = false
                statusBanner = ("已新增 \(preview.toInsert.count) 条脱敏词条。", false)
                await loadFromStorage()
            } catch {
                statusBanner = (userMessage(for: error), true)
            }
        }
    }

    func chooseFileToImport() {
        let panel = NSOpenPanel()
        panel.title = "导入自定义脱敏词库"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json, .plainText, .commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let preview = try RedactionImportExport.parseImportData(
                data,
                fileExtension: url.pathExtension,
                existingRules: rules
            )
            pendingImportPreview = preview
            statusBanner = nil
        } catch {
            statusBanner = ("导入失败：无法解析所选文件。", true)
        }
    }

    func exportToFile(asJSON: Bool) {
        let panel = NSSavePanel()
        panel.title = asJSON ? "导出自定义脱敏词库 (JSON)" : "导出自定义脱敏词库 (纯文本)"
        panel.nameFieldStringValue = asJSON ? "refine-redaction-rules.json" : "refine-redaction-rules.txt"
        panel.allowedContentTypes = [asJSON ? .json : .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if asJSON {
                let data = try RedactionImportExport.exportJSON(rules, excludeSecrets: exportExcludeSecrets)
                try data.write(to: url, options: .atomic)
            } else {
                let text = RedactionImportExport.exportPlainText(rules, excludeSecrets: exportExcludeSecrets)
                try Data(text.utf8).write(to: url, options: .atomic)
            }
            isExportSheetPresented = false
            statusBanner = ("词库已导出至本地文件。", false)
        } catch {
            statusBanner = ("导出失败：\(error.localizedDescription)", true)
        }
    }
}
