import Foundation
import RefineCore

enum HistoryPhase: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

enum HistorySectionGroup: String, CaseIterable, Identifiable, Equatable {
    case contentAndReview
    case statsAndManage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contentAndReview: "内容与复盘"
        case .statsAndManage: "统计与管理"
        }
    }

    var sections: [HistorySection] {
        HistorySection.allCases.filter { $0.group == self }
    }
}

enum HistorySection: String, CaseIterable, Identifiable {
    case timeline
    case archive
    case weakness
    case translationVault
    case usage
    case hidden

    var id: String { rawValue }

    var group: HistorySectionGroup {
        switch self {
        case .timeline, .archive, .weakness, .translationVault:
            return .contentAndReview
        case .usage, .hidden:
            return .statsAndManage
        }
    }

    var title: String {
        switch self {
        case .timeline: "时间轴"
        case .archive: "英语提升档案"
        case .weakness: "薄弱点档案"
        case .translationVault: "语料与翻译"
        case .usage: "用量统计"
        case .hidden: "已隐藏"
        }
    }

    var icon: String {
        switch self {
        case .timeline: "clock"
        case .archive: "books.vertical"
        case .weakness: "exclamationmark.bubble"
        case .translationVault: "character.book.closed"
        case .usage: "chart.bar"
        case .hidden: "eye.slash"
        }
    }

    var shortcutDigit: String {
        switch self {
        case .timeline: "1"
        case .archive: "2"
        case .weakness: "3"
        case .translationVault: "4"
        case .usage: "5"
        case .hidden: "6"
        }
    }
}

enum TranslationVaultTab: String, CaseIterable, Hashable, Identifiable {
    case corpus
    case history

    var id: String { rawValue }
    var title: String {
        switch self {
        case .corpus: "个人语料素材本"
        case .history: "翻译历史"
        }
    }
}

enum CorpusCategoryFilter: String, CaseIterable, Hashable, Identifiable {
    case all
    case vocabAndCollocation
    case sentencesAndHighlights

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .vocabAndCollocation: "生词与搭配"
        case .sentencesAndHighlights: "好句与亮点"
        }
    }
}

enum CorpusSortOrder: String, CaseIterable, Hashable, Identifiable {
    case recent
    case frequency

    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "最近收藏"
        case .frequency: "查词频次"
        }
    }
}

enum HiddenSelection: Hashable {
    case record(String)
    case point(String)
    case translationRecord(String)
    case savedExpression(String)
}

enum PendingHideAction: Identifiable, Equatable {
    case record(String)
    case point(String)
    case translationRecord(String)
    case savedExpression(String)

    var id: String {
        switch self {
        case .record(let id): "record:\(id)"
        case .point(let id): "point:\(id)"
        case .translationRecord(let id): "translation:\(id)"
        case .savedExpression(let id): "expression:\(id)"
        }
    }

    var title: String {
        switch self {
        case .record: "隐藏这条记录？"
        case .point: "隐藏这条知识点？"
        case .translationRecord: "隐藏这条翻译记录？"
        case .savedExpression: "隐藏这条语料素材？"
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .record: "隐藏记录"
        case .point: "隐藏知识点"
        case .translationRecord: "隐藏翻译记录"
        case .savedExpression: "隐藏素材"
        }
    }

    var message: String {
        switch self {
        case .record:
            "隐藏后将从时间轴、搜索和英语提升档案中移出，之后可以随时在「已隐藏」里恢复。"
        case .point:
            "隐藏后将从历史详情和英语提升档案中移出，原记录保持不变，之后可以随时在「已隐藏」里恢复。"
        case .translationRecord:
            "隐藏后将从翻译历史、搜索与高频盲区统计中移出，之后可以随时在「已隐藏」里恢复。"
        case .savedExpression:
            "隐藏后将从个人语料素材本、搜索与导出中移出，之后可以随时在「已隐藏」里恢复。"
        }
    }
}

@MainActor
@Observable
final class HistoryModel {
    var section: HistorySection = .timeline {
        didSet {
            if section != oldValue {
                copiedTag = nil
                actionError = nil
                switch section {
                case .timeline:
                    if case .idle = phase { reloadTimeline() }
                case .archive:
                    reloadArchive()
                case .weakness:
                    reloadWeakness()
                case .translationVault:
                    reloadTranslationVault()
                case .usage:
                    usageDashboard.reload()
                case .hidden:
                    reloadHidden()
                }
            }
        }
    }

    // Timeline state
    private(set) var records: [PolishRecord] = []
    private(set) var points: [KnowledgePoint] = []
    private(set) var selectedRecordUsageEvents: [LLMUsageEvent] = []
    private(set) var phase: HistoryPhase = .idle
    private(set) var pinnedRecord: PolishRecord?
    private(set) var filterFacets: HistoryFilterFacets = .empty
    var isAdvancedFilterExpanded = false
    var searchFilter = HistorySearchFilter() {
        didSet {
            if searchFilter != oldValue {
                pinnedRecord = nil
                let queryOnlyChanged =
                    searchFilter.query != oldValue.query
                    && searchFilter.scope == oldValue.scope
                    && searchFilter.dateRange == oldValue.dateRange
                    && searchFilter.sourceAppBundleID == oldValue.sourceAppBundleID
                    && searchFilter.styleFilter == oldValue.styleFilter
                    && searchFilter.extractionState == oldValue.extractionState
                    && searchFilter.knowledgeKind == oldValue.knowledgeKind
                reloadTimeline(debounced: queryOnlyChanged)
            }
        }
    }
    var query: String {
        get { searchFilter.query }
        set {
            if searchFilter.query != newValue {
                searchFilter.query = newValue
            }
        }
    }
    var selectedID: String? {
        didSet {
            if selectedID != oldValue {
                copiedTag = nil
                if let selectedID, records.contains(where: { $0.id == selectedID }) {
                    pinnedRecord = nil
                } else if selectedID == nil {
                    pinnedRecord = nil
                }
                showAllTeachingCards = false
                highlightedTeachingPointID = nil
                refreshPointsForSelection()
            }
        }
    }

    // Archive state
    private(set) var archive: KnowledgeArchive = .empty
    private(set) var archivePhase: HistoryPhase = .idle
    var categoryFilter: String? {
        didSet {
            if categoryFilter != oldValue {
                reconcileArchiveSelection()
            }
        }
    }
    var selectedClusterID: KnowledgeClusterID? {
        didSet {
            if selectedClusterID != oldValue {
                copiedTag = nil
                showAllArchiveSources = false
            }
        }
    }
    var showAllArchiveSources = false
    private(set) var highlightedPointID: String?
    private(set) var archiveMissingNotice: String?

    // Weakness archive state
    private(set) var weaknessArchive: WeaknessArchive = .empty
    private(set) var weaknessEntries: [KnowledgeArchiveEntry] = []
    private(set) var weaknessPhase: HistoryPhase = .idle
    var selectedWeaknessCategory: ErrorCategory?
    var selectedWeaknessClusterKey: String?
    var expandedWeaknessClusterKeys: Set<String> = []
    var showUnclassifiedWeakness = false

    // History-detail micro-teaching state
    var showAllTeachingCards = false
    var highlightedTeachingPointID: String?

    // Hidden state
    private(set) var hiddenRecords: [PolishRecord] = []
    private(set) var hiddenPoints: [KnowledgePoint] = []
    private(set) var hiddenParentRecords: [String: PolishRecord] = [:]
    private(set) var hiddenRecordPoints: [KnowledgePoint] = []
    private(set) var hiddenPhase: HistoryPhase = .idle
    var selectedHidden: HiddenSelection? {
        didSet {
            if selectedHidden != oldValue {
                copiedTag = nil
                refreshHiddenDetail()
            }
        }
    }

    // Shared UI state
    private(set) var copiedTag: String?
    private(set) var retryingIDs: Set<String> = []
    private(set) var reextractingIDs: Set<String> = []
    private(set) var consolidatingRecordIDs: Set<String> = []
    private(set) var isConsolidatingArchive = false
    private(set) var archiveConsolidationProgress: ConsolidationProgress?
    private(set) var archiveConsolidationNotice: String?
    var isFullArchiveConsolidationConfirmPresented = false
    private(set) var actionError: String?
    var pendingHide: PendingHideAction?

    let usageDashboard: UsageDashboardModel

    private let repository: any PolishRecordRepository
    private let knowledge: any KnowledgePointRepository
    private let concepts: (any KnowledgeConceptRepository)?
    private let consolidator: ConsolidateKnowledgeArchive?
    private let usageEvents: (any UsageEventRepository)?
    private let translationRecordsRepo: (any TranslationRecordRepository)?
    private let savedExpressionsRepo: (any SavedExpressionRepository)?

    // Translation & Corpus Vault state
    var translationVaultTab: TranslationVaultTab = .corpus
    var corpusCategoryFilter: CorpusCategoryFilter = .all
    var corpusSortOrder: CorpusSortOrder = .recent
    var vaultSearchQuery: String = "" {
        didSet {
            if vaultSearchQuery != oldValue {
                reloadTranslationVault(debounced: true)
            }
        }
    }
    var onlyHighFrequencyBlindSpots: Bool = false
    private(set) var vaultPhase: HistoryPhase = .idle
    private(set) var translationHistoryItems: [TranslationRecord] = []
    private(set) var savedExpressionItems: [SavedExpression] = []
    private(set) var hiddenTranslationRecords: [TranslationRecord] = []
    private(set) var hiddenSavedExpressions: [SavedExpression] = []
    private(set) var lookupCountsByNormalizedQuery: [String: Int] = [:]
    private(set) var selectedTranslationUsageEvents: [LLMUsageEvent] = []
    var selectedTranslationRecordID: String? {
        didSet {
            if selectedTranslationRecordID != oldValue {
                refreshUsageForSelectedTranslationRecord()
            }
        }
    }
    var selectedSavedExpressionID: String?
    var vaultNotice: String?
    private var translationVaultTask: Task<Void, Never>?
    private var translationUsageTask: Task<Void, Never>?
    private let prepareBeforeFirstLoad: @Sendable () async -> Void
    private let onRetryExtraction: @MainActor (PolishRecord, @escaping @MainActor @Sendable () -> Void) -> Void
    private let onReextractBilingual: @MainActor (PolishRecord, @escaping @MainActor @Sendable (ExtractionFailure?) -> Void) -> Void

    private var loadTask: Task<Void, Never>?
    private var facetsTask: Task<Void, Never>?
    private var pointsTask: Task<Void, Never>?
    private var usageTask: Task<Void, Never>?
    private var archiveTask: Task<Void, Never>?
    private var weaknessTask: Task<Void, Never>?
    private var hiddenTask: Task<Void, Never>?
    private var hiddenDetailTask: Task<Void, Never>?
    private var openRecordTask: Task<Void, Never>?
    private var mutationTask: Task<Void, Never>?
    private var consolidationTask: Task<Void, Never>?
    private var singleConsolidationTasks: [String: Task<Void, Never>] = [:]

    private var hasLoadedOnce = false
    private var lastLoadedFilter = HistorySearchFilter()

    init(
        repository: any PolishRecordRepository,
        knowledge: any KnowledgePointRepository,
        concepts: (any KnowledgeConceptRepository)? = nil,
        consolidator: ConsolidateKnowledgeArchive? = nil,
        usageEvents: (any UsageEventRepository)? = nil,
        translationRecords: (any TranslationRecordRepository)? = nil,
        savedExpressions: (any SavedExpressionRepository)? = nil,
        styleNamesProvider: @escaping @MainActor () -> [String: String] = { [:] },
        prepareBeforeFirstLoad: @escaping @Sendable () async -> Void = {},
        onRetryExtraction: @escaping @MainActor (PolishRecord, @escaping @MainActor @Sendable () -> Void) -> Void = { _, done in done() },
        onReextractBilingual: @escaping @MainActor (PolishRecord, @escaping @MainActor @Sendable (ExtractionFailure?) -> Void) -> Void = { _, done in done(nil) }
    ) {
        self.repository = repository
        self.knowledge = knowledge
        self.concepts = concepts
        self.consolidator = consolidator
        self.usageEvents = usageEvents
        self.translationRecordsRepo = translationRecords
        self.savedExpressionsRepo = savedExpressions
        self.usageDashboard = UsageDashboardModel(
            repository: usageEvents,
            styleNamesProvider: styleNamesProvider
        )
        self.prepareBeforeFirstLoad = prepareBeforeFirstLoad
        self.onRetryExtraction = onRetryExtraction
        self.onReextractBilingual = onReextractBilingual
    }

    var timelineSections: [TimelineDateSection] {
        TimelineDateGrouper.group(records)
    }

    var selected: PolishRecord? {
        if let found = records.first(where: { $0.id == selectedID }) {
            return found
        }
        if let pinned = pinnedRecord, pinned.id == selectedID {
            return pinned
        }
        return nil
    }

    var filteredClusters: [KnowledgeCluster] {
        archive.filtered(by: categoryFilter)
    }

    var selectedCluster: KnowledgeCluster? {
        guard let selectedClusterID else { return nil }
        return filteredClusters.first { $0.id == selectedClusterID }
    }

    func selectTimelineRecord(_ id: String) {
        pinnedRecord = nil
        selectedID = id
    }

    func selectCluster(_ id: KnowledgeClusterID) {
        highlightedPointID = nil
        archiveMissingNotice = nil
        selectedClusterID = id
    }

    func isRetrying(recordID: String) -> Bool {
        retryingIDs.contains(recordID)
    }

    func isReextractingBilingual(recordID: String) -> Bool {
        reextractingIDs.contains(recordID)
    }

    func markCopied(_ tag: String) {
        copiedTag = tag
    }

    func dismissActionError() {
        actionError = nil
    }

    func resetAdvancedFilters() {
        searchFilter.resetAdvancedFilters()
    }

    func resetAllFilters() {
        searchFilter.resetAll()
    }

    func onAppear() {
        if case .idle = phase {
            reloadTimeline()
            reloadFilterFacets()
        }
    }

    func retryExtraction(for record: PolishRecord) {
        guard record.extractionState == ExtractionState.failed,
              !retryingIDs.contains(record.id)
        else { return }
        retryingIDs.insert(record.id)
        onRetryExtraction(record) { [weak self] in
            self?.retryingIDs.remove(record.id)
        }
    }

    func reextractBilingual(for record: PolishRecord) {
        guard record.extractionState == ExtractionState.succeeded,
              !reextractingIDs.contains(record.id)
        else { return }
        reextractingIDs.insert(record.id)
        actionError = nil
        onReextractBilingual(record) { [weak self] failure in
            guard let self else { return }
            self.reextractingIDs.remove(record.id)
            if let failure {
                self.actionError = "重新提炼双语失败（原有英文知识点已保留）：\(HistoryPresentation.extractionFailureMessage(failure.rawValue))"
            } else {
                self.refreshPointsForSelection()
                self.reloadWeakness()
            }
        }
    }

    /// Reloads local data for timeline and archive (and hidden if active).
    /// Triggered by toolbar refresh or background extraction completion; never triggers LLM calls.
    func reload() {
        reloadTimeline()
        reloadFilterFacets()
        if section == .archive || archivePhase == .loaded {
            reloadArchive()
        }
        if section == .weakness || weaknessPhase == .loaded {
            reloadWeakness()
        }
        if section == .usage || usageDashboard.phase == .loaded {
            usageDashboard.reload()
        }
        if section == .hidden || hiddenPhase == .loaded {
            reloadHidden()
        }
    }

    func reloadCurrentSection() {
        actionError = nil
        switch section {
        case .timeline:
            reloadTimeline()
            reloadFilterFacets()
        case .archive:
            reloadArchive()
        case .weakness:
            reloadWeakness()
        case .translationVault:
            reloadTranslationVault()
        case .usage:
            usageDashboard.reload()
        case .hidden:
            reloadHidden()
        }
    }

    func reloadFilterFacets() {
        facetsTask?.cancel()
        facetsTask = Task { [weak self, repository] in
            do {
                let facets = try await repository.availableFilterFacets()
                guard !Task.isCancelled, let self else { return }
                self.filterFacets = facets
            } catch {
                // Non-fatal: keep previous facets if query fails
            }
        }
    }

    func reloadTimeline(debounced: Bool = false) {
        loadTask?.cancel()
        let currentFilter = searchFilter
        if phase != .loaded {
            phase = .loading
        }
        let needsPrepare = !hasLoadedOnce
        loadTask = Task { [weak self, repository, prepareBeforeFirstLoad] in
            do {
                if debounced {
                    try await Task.sleep(nanoseconds: 180_000_000)
                }
                if needsPrepare {
                    await prepareBeforeFirstLoad()
                }
                guard !Task.isCancelled else { return }
                let loadedRecords = try await repository.search(
                    filter: currentFilter,
                    now: Date(),
                    calendar: .current,
                    limit: 1000
                )
                guard !Task.isCancelled, let self else { return }
                let isFirstLoad = !self.hasLoadedOnce
                let clearedFilters = self.lastLoadedFilter.hasActiveFilters && !currentFilter.hasActiveFilters
                self.hasLoadedOnce = true
                self.lastLoadedFilter = currentFilter
                self.records = loadedRecords
                if let current = self.selectedID {
                    if loadedRecords.contains(where: { $0.id == current }) {
                        self.pinnedRecord = nil
                    } else if self.pinnedRecord?.id == current {
                        // Keep pinned record from archive jump if it is still visible in DB
                        if let refreshed = try? await repository.record(id: current) {
                            self.pinnedRecord = refreshed
                        } else {
                            self.pinnedRecord = nil
                            self.selectedID = nil
                        }
                    } else {
                        self.selectedID = nil
                    }
                } else if (isFirstLoad || clearedFilters) && !currentFilter.hasActiveFilters {
                    self.selectedID = loadedRecords.first?.id
                }
                self.phase = .loaded
                self.refreshPointsForSelection()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(userMessage(for: error))
            }
        }
    }

    func reloadArchive(locating point: KnowledgePoint? = nil) {
        archiveTask?.cancel()
        if archivePhase != .loaded {
            archivePhase = .loading
        }
        let needsPrepare = !hasLoadedOnce
        archiveTask = Task { [weak self, knowledge, concepts, prepareBeforeFirstLoad] in
            do {
                if needsPrepare {
                    await prepareBeforeFirstLoad()
                }
                guard !Task.isCancelled else { return }
                let archivePoints = try await knowledge.archivePoints()
                let activeConcepts = (try? await concepts?.allActiveConcepts()) ?? []
                guard !Task.isCancelled, let self else { return }
                let built = KnowledgeArchive.build(from: archivePoints, concepts: activeConcepts)
                self.archive = built
                self.archivePhase = .loaded

                if let targetPoint = point {
                    if let match = built.cluster(containing: targetPoint) {
                        if let currentFilter = self.categoryFilter, currentFilter != match.kind {
                            self.categoryFilter = nil
                        }
                        self.selectedClusterID = match.id
                        self.highlightedPointID = targetPoint.id
                        self.archiveMissingNotice = nil
                    } else {
                        self.selectedClusterID = nil
                        self.highlightedPointID = nil
                        self.archiveMissingNotice = "这条知识点已经不在当前汇总里。"
                    }
                } else {
                    self.archiveMissingNotice = nil
                    self.reconcileArchiveSelection()
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.archivePhase = .failed(userMessage(for: error))
            }
        }
    }

    func reloadWeakness() {
        weaknessTask?.cancel()
        if weaknessPhase != .loaded {
            weaknessPhase = .loading
        }
        let needsPrepare = !hasLoadedOnce
        weaknessTask = Task { [weak self, knowledge, prepareBeforeFirstLoad] in
            do {
                if needsPrepare {
                    await prepareBeforeFirstLoad()
                }
                guard !Task.isCancelled else { return }
                let entries = try await knowledge.fetchKnowledgeArchiveEntries()
                guard !Task.isCancelled, let self else { return }
                self.weaknessEntries = entries
                self.weaknessArchive = WeaknessArchive.build(from: entries, now: Date())
                self.weaknessPhase = .loaded
                self.reconcileWeaknessSelection()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.weaknessPhase = .failed(userMessage(for: error))
            }
        }
    }

    func selectWeaknessCategory(_ category: ErrorCategory?) {
        selectedWeaknessCategory = category
        showUnclassifiedWeakness = false
        selectedWeaknessClusterKey = weaknessArchive.clusters(for: category ?? .preposition).first?.clusterKey
        if category == nil {
            selectedWeaknessClusterKey = nil
        }
    }

    func selectUnclassifiedWeakness() {
        selectedWeaknessCategory = nil
        showUnclassifiedWeakness = true
        selectedWeaknessClusterKey = nil
    }

    func toggleWeaknessClusterExpansion(_ clusterKey: String) {
        if expandedWeaknessClusterKeys.contains(clusterKey) {
            expandedWeaknessClusterKeys.remove(clusterKey)
        } else {
            expandedWeaknessClusterKeys.insert(clusterKey)
        }
    }

    func openWeaknessCluster(category: ErrorCategory, clusterKey: String) {
        section = .weakness
        selectedWeaknessCategory = category
        showUnclassifiedWeakness = false
        selectedWeaknessClusterKey = clusterKey
        reloadWeakness()
    }

    var rankedTeachingPoints: [KnowledgePoint] {
        points.sorted { lhs, rhs in
            let left = lhs.confidence ?? 0
            let right = rhs.confidence ?? 0
            if left != right { return left > right }
            return lhs.id < rhs.id
        }
    }

    var visibleTeachingPoints: [KnowledgePoint] {
        if showAllTeachingCards || rankedTeachingPoints.count <= 3 {
            return rankedTeachingPoints
        }
        return Array(rankedTeachingPoints.prefix(3))
    }

    func teachingAnnotations(for record: PolishRecord) -> [DiffAnnotation] {
        let polished = record.polishedText ?? ""
        let diff = WordDiffEngine.diff(original: record.sourceText, polished: polished)
        return DiffAnnotationMatcher.match(
            original: record.sourceText,
            polished: polished,
            diff: diff,
            points: points
        )
    }

    func recurrenceCount(for point: KnowledgePoint) -> Int {
        weaknessArchive.recurrenceCount(for: point)
    }

    private func reconcileWeaknessSelection() {
        if showUnclassifiedWeakness { return }
        if let category = selectedWeaknessCategory {
            let clusters = weaknessArchive.clusters(for: category)
            if let current = selectedWeaknessClusterKey, clusters.contains(where: { $0.clusterKey == current }) {
                return
            }
            selectedWeaknessClusterKey = clusters.first?.clusterKey
            return
        }
        if let first = weaknessArchive.overview.first(where: { $0.hitCount > 0 }) {
            selectedWeaknessCategory = first.category
            selectedWeaknessClusterKey = weaknessArchive.clusters(for: first.category).first?.clusterKey
        }
    }

    func reloadHidden() {
        hiddenTask?.cancel()
        if hiddenPhase != .loaded {
            hiddenPhase = .loading
        }
        hiddenTask = Task { [weak self, repository, knowledge] in
            do {
                let recList = try await repository.userHiddenRecords()
                let ptList = try await knowledge.userHiddenPoints()
                let transHidden = (try? await self?.translationRecordsRepo?.hidden(limit: 200)) ?? []
                let exprHidden = (try? await self?.savedExpressionsRepo?.hidden(limit: 200)) ?? []
                guard !Task.isCancelled else { return }

                var parents: [String: PolishRecord] = [:]
                for rec in recList {
                    parents[rec.id] = rec
                }
                let missingParentIDs = Set(ptList.compactMap(\.polishRecordID)).subtracting(parents.keys)
                for pid in missingParentIDs {
                    guard !Task.isCancelled else { return }
                    if let visibleParent = try? await repository.record(id: pid) {
                        parents[pid] = visibleParent
                    }
                }

                guard !Task.isCancelled, let self else { return }
                self.hiddenRecords = recList
                self.hiddenPoints = ptList
                self.hiddenTranslationRecords = transHidden
                self.hiddenSavedExpressions = exprHidden
                self.hiddenParentRecords = parents
                self.hiddenPhase = .loaded
                self.reconcileHiddenSelection()
                self.refreshHiddenDetail()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.hiddenPhase = .failed(userMessage(for: error))
            }
        }
    }

    // MARK: - Cross Navigation (US2)

    func openSourceRecord(id: String) {
        openRecordTask?.cancel()
        actionError = nil
        section = .timeline
        if records.contains(where: { $0.id == id }) {
            pinnedRecord = nil
            selectedID = id
            return
        }
        selectedID = id
        openRecordTask = Task { [weak self, repository] in
            do {
                let loaded = try await repository.record(id: id)
                guard !Task.isCancelled, let self else { return }
                if let loaded {
                    self.pinnedRecord = loaded
                    self.selectedID = loaded.id
                    self.refreshPointsForSelection()
                } else {
                    self.pinnedRecord = nil
                    self.selectedID = nil
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.actionError = "没能读取该条历史记录，请重试。"
            }
        }
    }

    func viewInArchive(point: KnowledgePoint) {
        actionError = nil
        if section != .archive {
            // Set section without triggering a duplicate default reload; we immediately call reloadArchive(locating:).
            section = .archive
        }
        reloadArchive(locating: point)
    }

    // MARK: - Hide & Restore (US3)

    func requestHideRecord(id: String) {
        pendingHide = .record(id)
    }

    func requestHidePoint(id: String) {
        pendingHide = .point(id)
    }

    func requestHideTranslationRecord(id: String) {
        pendingHide = .translationRecord(id)
    }

    func requestHideSavedExpression(id: String) {
        pendingHide = .savedExpression(id)
    }

    func confirmPendingHide() {
        guard let action = pendingHide else { return }
        pendingHide = nil
        switch action {
        case .record(let id):
            performHideRecord(id: id)
        case .point(let id):
            performHidePoint(id: id)
        case .translationRecord(let id):
            performHideTranslationRecord(id: id)
        case .savedExpression(let id):
            performHideSavedExpression(id: id)
        }
    }

    func cancelPendingHide() {
        pendingHide = nil
    }

    func restoreRecord(id: String) {
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self, repository] in
            do {
                _ = try await repository.restoreRecord(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedHidden == .record(id) {
                    self.selectedHidden = nil
                }
                self.reloadTimeline()
                self.reloadArchive()
                self.reloadWeakness()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.actionError = "没能恢复这条记录，请稍后重试。"
            }
        }
    }

    func restorePoint(id: String) {
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self, knowledge] in
            do {
                _ = try await knowledge.restorePoint(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedHidden == .point(id) {
                    self.selectedHidden = nil
                }
                self.refreshPointsForSelection()
                self.reloadArchive()
                self.reloadWeakness()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.actionError = "没能恢复这条知识点，请稍后重试。"
            }
        }
    }

    func isParentRecordHidden(for point: KnowledgePoint) -> Bool {
        guard let pid = point.polishRecordID else { return false }
        return hiddenRecords.contains(where: { $0.id == pid })
    }

    func parentRecordPreview(for point: KnowledgePoint) -> PolishRecord? {
        guard let pid = point.polishRecordID else { return nil }
        return hiddenParentRecords[pid]
    }

    // MARK: - Private Helpers

    private func performHideRecord(id: String) {
        mutationTask?.cancel()
        actionError = nil

        // Determine next timeline selection per contract: next item in current search results, else nil.
        let nextSelectedID: String?
        if selectedID == id {
            if let idx = records.firstIndex(where: { $0.id == id }), idx + 1 < records.count {
                nextSelectedID = records[idx + 1].id
            } else {
                nextSelectedID = nil
            }
        } else {
            nextSelectedID = selectedID
        }

        mutationTask = Task { [weak self, repository] in
            do {
                _ = try await repository.hideRecord(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.pinnedRecord?.id == id {
                    self.pinnedRecord = nil
                }
                self.selectedID = nextSelectedID
                self.reloadTimeline()
                self.reloadArchive()
                self.reloadWeakness()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.actionError = "没能隐藏这条记录，请稍后重试。"
            }
        }
    }

    private func performHidePoint(id: String) {
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self, knowledge] in
            do {
                _ = try await knowledge.hidePoint(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.highlightedPointID == id {
                    self.highlightedPointID = nil
                }
                self.refreshPointsForSelection()
                self.reloadArchive()
                self.reloadWeakness()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.actionError = "没能隐藏这条知识点，请稍后重试。"
            }
        }
    }

    private func reconcileArchiveSelection() {
        let visible = filteredClusters
        if let current = selectedClusterID, visible.contains(where: { $0.id == current }) {
            return
        }
        selectedClusterID = visible.first?.id
        highlightedPointID = nil
    }

    private func reconcileHiddenSelection() {
        if let current = selectedHidden {
            switch current {
            case .record(let id) where hiddenRecords.contains(where: { $0.id == id }):
                return
            case .point(let id) where hiddenPoints.contains(where: { $0.id == id }):
                return
            case .translationRecord(let id) where hiddenTranslationRecords.contains(where: { $0.id == id }):
                return
            case .savedExpression(let id) where hiddenSavedExpressions.contains(where: { $0.id == id }):
                return
            default:
                break
            }
        }
        if let firstRecord = hiddenRecords.first {
            selectedHidden = .record(firstRecord.id)
        } else if let firstPoint = hiddenPoints.first {
            selectedHidden = .point(firstPoint.id)
        } else if let firstTrans = hiddenTranslationRecords.first {
            selectedHidden = .translationRecord(firstTrans.id)
        } else if let firstExpr = hiddenSavedExpressions.first {
            selectedHidden = .savedExpression(firstExpr.id)
        } else {
            selectedHidden = nil
        }
    }

    private func refreshPointsForSelection() {
        pointsTask?.cancel()
        usageTask?.cancel()
        guard let record = selected else {
            points = []
            selectedRecordUsageEvents = []
            return
        }
        let recordID = record.id
        if let usageEvents {
            usageTask = Task { [weak self, usageEvents] in
                do {
                    let loadedUsage = try await usageEvents.fetchByPolishRecordID(recordID)
                    guard !Task.isCancelled, let self, self.selectedID == recordID else { return }
                    self.selectedRecordUsageEvents = loadedUsage
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, let self, self.selectedID == recordID else { return }
                    self.selectedRecordUsageEvents = []
                }
            }
        } else {
            selectedRecordUsageEvents = []
        }

        guard record.extractionState == ExtractionState.succeeded else {
            points = []
            return
        }
        pointsTask = Task { [weak self, knowledge] in
            do {
                let loaded = try await knowledge.points(recordID: recordID)
                guard !Task.isCancelled,
                      let self,
                      self.selectedID == recordID,
                      self.selected?.extractionState == ExtractionState.succeeded
                else { return }
                self.points = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.selectedID == recordID else { return }
                self.points = []
            }
        }
    }

    private func refreshHiddenDetail() {
        hiddenDetailTask?.cancel()
        guard case .record(let recordID) = selectedHidden else {
            hiddenRecordPoints = []
            return
        }
        hiddenDetailTask = Task { [weak self, knowledge] in
            do {
                let loaded = try await knowledge.points(recordID: recordID)
                guard !Task.isCancelled,
                      let self,
                      self.selectedHidden == .record(recordID)
                else { return }
                self.hiddenRecordPoints = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.selectedHidden == .record(recordID) else { return }
                self.hiddenRecordPoints = []
            }
        }
    }

    // MARK: - Archive Consolidation & Manual Curation

    func consolidateArchive(scope: ConsolidationScope) {
        guard let consolidator, !isConsolidatingArchive else { return }
        consolidationTask?.cancel()
        isConsolidatingArchive = true
        archiveConsolidationProgress = nil
        archiveConsolidationNotice = nil

        let progressSink: @Sendable (ConsolidationProgress) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.archiveConsolidationProgress = progress
            }
        }

        consolidationTask = Task { [weak self, consolidator] in
            let result = await consolidator.execute(scope: scope, onProgress: progressSink)
            guard let self else { return }
            self.isConsolidatingArchive = false
            self.archiveConsolidationProgress = nil
            switch result {
            case .success(let summary):
                if summary.processedCount == 0 {
                    self.archiveConsolidationNotice = "当前没有需要重新整理的既有知识点。"
                } else if summary.mode == .localFallback {
                    self.archiveConsolidationNotice = "已完成本地规则重整：处理 \(summary.processedCount) 条记录，归纳 \(summary.mergedCount) 条归属（未启用模型语义归并）。"
                } else {
                    self.archiveConsolidationNotice = "整理完成：处理 \(summary.processedCount) 条记录，归并 \(summary.mergedCount) 条，新增 \(summary.createdConceptCount) 个概念。"
                }
                self.reloadArchive()
            case .failure(let error):
                if error is CancellationError || PolishFailure.isCancellation(error) {
                    self.archiveConsolidationNotice = "已取消整理，已完成批次安全保留。"
                    self.reloadArchive()
                } else {
                    self.archiveConsolidationNotice = "整理未能完成（\(userMessage(for: error))），已有记录保持不变。"
                }
            }
        }
    }

    func cancelArchiveConsolidation() {
        consolidationTask?.cancel()
        consolidationTask = nil
    }

    func dismissArchiveConsolidationNotice() {
        archiveConsolidationNotice = nil
    }

    func consolidateSingleRecord(recordID: String) {
        guard let consolidator, !consolidatingRecordIDs.contains(recordID) else { return }
        consolidatingRecordIDs.insert(recordID)
        archiveConsolidationNotice = nil
        singleConsolidationTasks[recordID]?.cancel()

        singleConsolidationTasks[recordID] = Task { [weak self, consolidator] in
            let result = await consolidator.execute(scope: .single(id: recordID))
            guard let self else { return }
            self.consolidatingRecordIDs.remove(recordID)
            self.singleConsolidationTasks[recordID] = nil
            switch result {
            case .success(let summary):
                if let targetTitle = summary.assignedClusterTitle, !targetTitle.isEmpty {
                    self.archiveConsolidationNotice = "已重新整理该条记录并归入「\(targetTitle)」。"
                } else {
                    self.archiveConsolidationNotice = summary.mode == .localFallback
                        ? "已完成该条记录的本地规则重新整理。"
                        : "已完成该条记录的重新整理。"
                }
                self.reload()
                self.reloadArchive()
            case .failure(let error):
                if error is CancellationError || PolishFailure.isCancellation(error) {
                    self.archiveConsolidationNotice = "已取消该条记录的重新整理，原有归属保持不变。"
                } else {
                    self.archiveConsolidationNotice = "单条记录重新整理失败，原有知识点保持不变。"
                }
            }
        }
    }

    func cancelSingleRecordConsolidation(recordID: String) {
        singleConsolidationTasks[recordID]?.cancel()
        singleConsolidationTasks[recordID] = nil
        consolidatingRecordIDs.remove(recordID)
    }

    func mergeCluster(sourceConceptID: String, into targetConceptID: String) {
        guard let concepts else { return }
        Task { [weak self, concepts] in
            do {
                let ok = try await concepts.mergeConcepts(
                    sourceConceptID: sourceConceptID,
                    into: targetConceptID,
                    at: Timestamp.string()
                )
                guard let self else { return }
                if ok {
                    self.archiveConsolidationNotice = "已合并知识点概念（手动锁定保护生效）。"
                    self.reloadArchive()
                }
            } catch {
                self?.actionError = userMessage(for: error)
            }
        }
    }

    func detachPoint(_ point: KnowledgePoint) {
        guard let concepts else { return }
        let now = Timestamp.string()
        let canonical = KnowledgeNormalizer.canonicalKey(sourceSpan: point.sourceSpan, preferredText: point.preferredText)
        let newConcept = KnowledgeConcept(
            id: UUID().uuidString.lowercased(),
            kind: point.kind,
            canonicalKey: canonical.isEmpty ? point.preferredText.lowercased() : canonical,
            title: point.title,
            titleZh: point.titleZh,
            canonicalExpression: point.preferredText,
            canonicalExpressionZh: point.preferredZh,
            ruleSummary: point.rationale,
            ruleSummaryZh: point.rationaleZh,
            source: "user_edited",
            isPinned: false,
            createdAt: now,
            updatedAt: now
        )
        Task { [weak self, concepts] in
            do {
                let ok = try await concepts.detachPointToNewConcept(
                    pointID: point.id,
                    newConcept: newConcept,
                    at: now
                )
                guard let self else { return }
                if ok {
                    self.archiveConsolidationNotice = "已将该例句移出并独立成簇。"
                    self.reloadArchive(locating: point)
                }
            } catch {
                self?.actionError = userMessage(for: error)
            }
        }
    }

    func togglePinConcept(cluster: KnowledgeCluster) {
        guard let concepts, let conceptID = cluster.conceptID else { return }
        Task { [weak self, concepts] in
            do {
                let ok = try await concepts.updateConceptMetadata(
                    conceptID: conceptID,
                    title: cluster.displayTitle ?? cluster.displayPreferred,
                    titleZh: cluster.displayTitleZh,
                    ruleSummary: cluster.rationale,
                    ruleSummaryZh: cluster.rationaleZh,
                    isPinned: !cluster.isPinned,
                    at: Timestamp.string()
                )
                if ok {
                    self?.reloadArchive()
                }
            } catch {
                self?.actionError = userMessage(for: error)
            }
        }
    }

    // MARK: - Translation History & Corpus Vault (029)

    var filteredSavedExpressions: [SavedExpression] {
        var list = savedExpressionItems.filter { item in
            switch corpusCategoryFilter {
            case .all:
                return true
            case .vocabAndCollocation:
                return item.kind.isVocabularyOrCollocation
            case .sentencesAndHighlights:
                return !item.kind.isVocabularyOrCollocation
            }
        }
        if onlyHighFrequencyBlindSpots {
            list = list.filter { lookupCount(for: $0) >= QueryNormalizer.blindSpotThreshold }
        }
        switch corpusSortOrder {
        case .recent:
            list.sort { $0.updatedAt > $1.updatedAt }
        case .frequency:
            list.sort {
                let lhs = lookupCount(for: $0)
                let rhs = lookupCount(for: $1)
                if lhs != rhs { return lhs > rhs }
                return $0.updatedAt > $1.updatedAt
            }
        }
        return list
    }

    var filteredTranslationHistory: [TranslationRecord] {
        guard onlyHighFrequencyBlindSpots else { return translationHistoryItems }
        return translationHistoryItems.filter { record in
            QueryNormalizer.isEligibleForBlindSpot(text: record.queryText, inputKind: record.inputMode)
                && (lookupCountsByNormalizedQuery[record.normalizedQuery] ?? 0) >= QueryNormalizer.blindSpotThreshold
        }
    }

    var selectedSavedExpression: SavedExpression? {
        guard let selectedSavedExpressionID else { return nil }
        return filteredSavedExpressions.first { $0.id == selectedSavedExpressionID }
    }

    var selectedTranslationRecord: TranslationRecord? {
        guard let selectedTranslationRecordID else { return nil }
        return filteredTranslationHistory.first { $0.id == selectedTranslationRecordID }
    }

    func lookupCount(for expression: SavedExpression) -> Int {
        max(expression.lookupCountSnapshot, lookupCountsByNormalizedQuery[expression.normalizedText] ?? 1)
    }

    func lookupCount(for record: TranslationRecord) -> Int {
        guard QueryNormalizer.isEligibleForBlindSpot(text: record.queryText, inputKind: record.inputMode) else {
            return 1
        }
        return max(1, lookupCountsByNormalizedQuery[record.normalizedQuery] ?? 1)
    }

    func refreshUsageForSelectedTranslationRecord() {
        translationUsageTask?.cancel()
        guard let recordID = selectedTranslationRecordID, let usageEvents else {
            selectedTranslationUsageEvents = []
            return
        }
        translationUsageTask = Task { [weak self, usageEvents] in
            do {
                let loaded = try await usageEvents.fetchByPolishRecordID(recordID)
                guard !Task.isCancelled, let self, self.selectedTranslationRecordID == recordID else { return }
                self.selectedTranslationUsageEvents = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.selectedTranslationRecordID == recordID else { return }
                self.selectedTranslationUsageEvents = []
            }
        }
    }

    func reloadTranslationVault(debounced: Bool = false) {
        translationVaultTask?.cancel()
        vaultNotice = nil
        if vaultPhase != .loaded {
            vaultPhase = .loading
        }
        let searchQuery = vaultSearchQuery
        translationVaultTask = Task { [weak self, translationRecordsRepo, savedExpressionsRepo] in
            if debounced {
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard !Task.isCancelled else { return }
            }
            do {
                let recordsList = try await translationRecordsRepo?.search(searchQuery, limit: 200) ?? []
                let expressionsList = try await savedExpressionsRepo?.search(searchQuery, kindFilter: nil, limit: 300) ?? []
                let allQueries = recordsList.map(\.normalizedQuery) + expressionsList.map(\.normalizedText)
                let counts = try await translationRecordsRepo?.lookupCounts(forNormalizedQueries: allQueries) ?? [:]
                guard !Task.isCancelled, let self else { return }
                self.translationHistoryItems = recordsList
                self.savedExpressionItems = expressionsList
                self.lookupCountsByNormalizedQuery = counts
                self.vaultPhase = .loaded

                if self.selectedSavedExpressionID == nil
                    || !self.filteredSavedExpressions.contains(where: { $0.id == self.selectedSavedExpressionID }) {
                    self.selectedSavedExpressionID = self.filteredSavedExpressions.first?.id
                }
                if self.selectedTranslationRecordID == nil
                    || !self.filteredTranslationHistory.contains(where: { $0.id == self.selectedTranslationRecordID }) {
                    self.selectedTranslationRecordID = self.filteredTranslationHistory.first?.id
                }
                self.refreshUsageForSelectedTranslationRecord()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.vaultPhase = .failed(userMessage(for: error))
            }
        }
    }

    func saveFromTranslationRecord(_ record: TranslationRecord) {
        guard let savedExpressionsRepo else { return }
        let kind: SavedExpressionKind = record.inputMode == .wordOrPhrase ? .vocabulary : .sentence
        let now = Timestamp.string()
        let expr = SavedExpression(
            translationRecordID: record.id,
            kind: kind,
            expressionText: record.queryText,
            normalizedText: record.normalizedQuery.isEmpty
                ? QueryNormalizer.normalize(record.queryText)
                : record.normalizedQuery,
            meaningOrTranslation: record.translatedText,
            examples: record.structuredItems.compactMap(\.example),
            sourceContext: record.queryText,
            sourceAppBundleID: record.sourceAppBundleID,
            sourceAppName: record.sourceAppName,
            lookupCountSnapshot: lookupCount(for: record),
            createdAt: now,
            updatedAt: now
        )
        Task { [weak self] in
            do {
                _ = try await savedExpressionsRepo.saveOrUpdate(expr)
                await MainActor.run {
                    self?.vaultNotice = "已存入个人语料素材本"
                    self?.reloadTranslationVault()
                }
            } catch {
                await MainActor.run {
                    self?.actionError = userMessage(for: error)
                }
            }
        }
    }

    func restoreTranslationRecord(id: String) {
        guard let translationRecordsRepo else { return }
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self] in
            do {
                try await translationRecordsRepo.restore(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedHidden == .translationRecord(id) {
                    self.selectedHidden = nil
                }
                self.reloadTranslationVault()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                self?.actionError = "没能恢复这条翻译记录，请稍后重试。"
            }
        }
    }

    func restoreSavedExpression(id: String) {
        guard let savedExpressionsRepo else { return }
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self] in
            do {
                try await savedExpressionsRepo.restore(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedHidden == .savedExpression(id) {
                    self.selectedHidden = nil
                }
                self.reloadTranslationVault()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                self?.actionError = "没能恢复这条语料素材，请稍后重试。"
            }
        }
    }

    func prepareVaultExport(format: CorpusVaultExportFormat) -> String? {
        let active = filteredSavedExpressions
        guard !active.isEmpty else {
            vaultNotice = "暂无可导出的素材内容"
            return nil
        }
        switch format {
        case .markdown:
            return CorpusVaultExporter.markdown(from: active)
        case .csv:
            return CorpusVaultExporter.csv(from: active)
        }
    }

    private func performHideTranslationRecord(id: String) {
        guard let translationRecordsRepo else { return }
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self] in
            do {
                try await translationRecordsRepo.softDelete(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedTranslationRecordID == id {
                    self.selectedTranslationRecordID = nil
                }
                self.reloadTranslationVault()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                self?.actionError = "没能隐藏这条翻译记录，请稍后重试。"
            }
        }
    }

    private func performHideSavedExpression(id: String) {
        guard let savedExpressionsRepo else { return }
        mutationTask?.cancel()
        actionError = nil
        mutationTask = Task { [weak self] in
            do {
                try await savedExpressionsRepo.softDelete(id: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedSavedExpressionID == id {
                    self.selectedSavedExpressionID = nil
                }
                self.reloadTranslationVault()
                self.reloadHidden()
            } catch is CancellationError {
                return
            } catch {
                self?.actionError = "没能隐藏这条语料素材，请稍后重试。"
            }
        }
    }
}
