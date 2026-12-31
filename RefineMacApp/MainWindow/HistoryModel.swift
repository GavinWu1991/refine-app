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
    case reviewPractice
    case usage
    case hidden

    var id: String { rawValue }

    var group: HistorySectionGroup {
        switch self {
        case .timeline, .archive, .weakness, .translationVault, .reviewPractice:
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
        case .reviewPractice: "复盘与练习"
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
        case .reviewPractice: "rectangle.and.pencil.and.ellipsis"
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
        case .reviewPractice: "5"
        case .usage: "6"
        case .hidden: "7"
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
                case .reviewPractice:
                    reloadReviewPractice()
                case .usage:
                    usageDashboard.reload()
                case .hidden:
                    reloadHidden()
                }
            }
        }
    }

    // Timeline state
    static let timelinePageSize = 50
    private(set) var records: [PolishRecord] = []
    private(set) var hasMoreTimeline = false
    private(set) var isLoadingMoreTimeline = false
    private var timelineCursor: PolishRecordPageCursor?
    private var loadMoreTask: Task<Void, Never>?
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
    let diagnosisRepository: (any ReadWriteDiagnosisRepository)?
    let reviewCardsRepo: (any ReviewCardRepository)?
    let familiarityOverridesRepo: (any FamiliarityOverrideRepository)?
    let speechSynthesizer: (any OfflineSpeechSynthesizing)?
    let candidatePreferences: CandidatePreferenceStore?
    let reviewAssistClient: ReviewAssistClient?
    let loadReviewAssistCredentials: @Sendable () -> LLMCredentials?
    let redactionPreferencesProvider: @MainActor () -> RedactionPreferences
    let customRulesProvider: @MainActor () -> CompiledCustomRules
    var onReviewStateChanged: (@MainActor () -> Void)?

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

    // Review & practice state
    private(set) var reviewPhase: HistoryPhase = .idle
    private(set) var diagnosis: ReadWriteDiagnosis = .empty
    private(set) var diagnosisInputs: ReadWriteDiagnosisInputs = ReadWriteDiagnosisInputs()
    private(set) var reviewQueue: ReviewQueueSnapshot = .empty
    private(set) var reviewDueCount: Int = 0
    private(set) var weeklyNote: WeeklyDiagnosisNote?
    private(set) var weeklyNoteAt: String?
    private(set) var weeklyNoteError: String?
    private(set) var isGeneratingWeeklyNote = false
    var practiceSession: ReviewPracticeSession?
    var selectedReviewCardID: String?
    private(set) var selectedReviewLogs: [ReviewLog] = []
    private(set) var removedReviewCards: [ReviewCard] = []
    var reviewNotice: String?
    var allActiveReviewCards: [ReviewCard] = []
    var sevenDayForecast: [DailyReviewForecast] = []
    var dailyHabitSnapshot: DailyHabitSnapshot?
    var familiarityOverridesByID: [String: FamiliarityLevel] = [:]
    var activeLeechCard: ReviewCard?
    var activeLeechStatus: LeechStatus?
    var calibrationMessage: String?
    var clozeRevealLevel: ClozeRevealLevel = .level0IntentOnly
    var clozeRevealedLetters: Int = 0
    var speechNotice: String?
    private var reviewTask: Task<Void, Never>?
    private var weeklyNoteTask: Task<Void, Never>?
    private var practiceAssistTask: Task<Void, Never>?
    private var dueCountTask: Task<Void, Never>?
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
        diagnosisRepository: (any ReadWriteDiagnosisRepository)? = nil,
        reviewCards: (any ReviewCardRepository)? = nil,
        familiarityOverrides: (any FamiliarityOverrideRepository)? = nil,
        speechSynthesizer: (any OfflineSpeechSynthesizing)? = nil,
        customPrices: (any CustomModelPriceRepository)? = nil,
        remotePricingProvider: @escaping @MainActor () -> RemotePricingCatalog? = { nil },
        candidatePreferences: CandidatePreferenceStore? = nil,
        reviewAssistClient: ReviewAssistClient? = nil,
        loadReviewAssistCredentials: @escaping @Sendable () -> LLMCredentials? = { nil },
        redactionPreferencesProvider: @escaping @MainActor () -> RedactionPreferences = { .default },
        customRulesProvider: @escaping @MainActor () -> CompiledCustomRules = { .empty },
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
        self.diagnosisRepository = diagnosisRepository
        self.reviewCardsRepo = reviewCards
        self.familiarityOverridesRepo = familiarityOverrides
        self.speechSynthesizer = speechSynthesizer
        self.candidatePreferences = candidatePreferences
        self.reviewAssistClient = reviewAssistClient
        self.loadReviewAssistCredentials = loadReviewAssistCredentials
        self.redactionPreferencesProvider = redactionPreferencesProvider
        self.customRulesProvider = customRulesProvider
        self.usageDashboard = UsageDashboardModel(
            repository: usageEvents,
            customPricesRepository: customPrices,
            remotePricingProvider: remotePricingProvider,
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
        if section == .reviewPractice || reviewPhase == .loaded {
            reloadReviewPractice()
        } else {
            refreshReviewDueCount()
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
        case .reviewPractice:
            reloadReviewPractice()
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

    /// Releases heavy in-memory list/archive/dashboard caches when the History window closes.
    /// Keeps lightweight filter/section preferences and does not interrupt detached Slow Loop tasks.
    func releaseHeavyCaches() {
        loadTask?.cancel()
        loadTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        facetsTask?.cancel()
        facetsTask = nil
        pointsTask?.cancel()
        pointsTask = nil
        archiveTask?.cancel()
        archiveTask = nil
        weaknessTask?.cancel()
        weaknessTask = nil
        hiddenTask?.cancel()
        hiddenTask = nil
        hiddenDetailTask?.cancel()
        hiddenDetailTask = nil
        translationVaultTask?.cancel()
        translationVaultTask = nil
        translationUsageTask?.cancel()
        translationUsageTask = nil
        reviewTask?.cancel()
        reviewTask = nil
        records.removeAll()
        points.removeAll()
        selectedRecordUsageEvents.removeAll()
        pinnedRecord = nil
        timelineCursor = nil
        hasMoreTimeline = false
        isLoadingMoreTimeline = false
        archive = .empty
        archivePhase = .idle
        weaknessArchive = .empty
        weaknessEntries.removeAll()
        weaknessPhase = .idle
        hiddenRecords.removeAll()
        hiddenPoints.removeAll()
        hiddenParentRecords.removeAll()
        hiddenRecordPoints.removeAll()
        hiddenPhase = .idle
        translationHistoryItems.removeAll()
        savedExpressionItems.removeAll()
        hiddenTranslationRecords.removeAll()
        hiddenSavedExpressions.removeAll()
        lookupCountsByNormalizedQuery.removeAll()
        selectedTranslationUsageEvents.removeAll()
        vaultPhase = .idle
        diagnosis = .empty
        reviewQueue = .empty
        selectedReviewLogs.removeAll()
        removedReviewCards.removeAll()
        reviewPhase = .idle
        phase = .idle
        usageDashboard.releaseHeavyCaches()
    }

    func reloadTimeline(debounced: Bool = false) {
        loadTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMoreTimeline = false
        let currentFilter = searchFilter
        if phase != .loaded {
            phase = .loading
        }
        let needsPrepare = !hasLoadedOnce
        let pageSize = Self.timelinePageSize
        loadTask = Task { [weak self, repository, prepareBeforeFirstLoad] in
            do {
                if debounced {
                    try await Task.sleep(nanoseconds: 180_000_000)
                }
                if needsPrepare {
                    await prepareBeforeFirstLoad()
                }
                guard !Task.isCancelled else { return }
                let page = try await repository.searchPage(
                    filter: currentFilter,
                    now: Date(),
                    calendar: .current,
                    after: nil,
                    limit: pageSize
                )
                guard !Task.isCancelled, let self else { return }
                let loadedRecords = page.items
                let isFirstLoad = !self.hasLoadedOnce
                let clearedFilters = self.lastLoadedFilter.hasActiveFilters && !currentFilter.hasActiveFilters
                self.hasLoadedOnce = true
                self.lastLoadedFilter = currentFilter
                self.records = loadedRecords
                self.timelineCursor = page.nextCursor
                self.hasMoreTimeline = page.hasMore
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

    func loadMoreTimeline() {
        guard hasMoreTimeline, !isLoadingMoreTimeline, let cursor = timelineCursor else { return }
        let currentFilter = lastLoadedFilter
        let pageSize = Self.timelinePageSize
        isLoadingMoreTimeline = true
        loadMoreTask = Task { [weak self, repository] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isLoadingMoreTimeline = false
                }
            }
            do {
                let page = try await repository.searchPage(
                    filter: currentFilter,
                    now: Date(),
                    calendar: .current,
                    after: cursor,
                    limit: pageSize
                )
                guard !Task.isCancelled, let self else { return }
                guard self.lastLoadedFilter == currentFilter else { return }
                let existingIDs = Set(self.records.map(\.id))
                let uniqueNew = page.items.filter { !existingIDs.contains($0.id) }
                self.records.append(contentsOf: uniqueNew)
                self.timelineCursor = page.nextCursor
                self.hasMoreTimeline = page.hasMore
            } catch {
                // Non-fatal: keep already-loaded rows visible.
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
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
                self.refreshReviewAfterSourceChange()
            } catch is CancellationError {
                return
            } catch {
                self?.actionError = "没能隐藏这条语料素材，请稍后重试。"
            }
        }
    }

    var reviewPreferences: CandidatePreferences {
        candidatePreferences?.preferences ?? .default
    }

    var showsReviewDueBadge: Bool {
        reviewPreferences.showReviewDueBadge
    }

    var reviewBadgeText: String? {
        guard showsReviewDueBadge, reviewDueCount > 0 else { return nil }
        return "待温习 \(reviewDueCount)"
    }

    func reloadReviewPractice() {
        reviewTask?.cancel()
        reviewPhase = .loading
        reviewNotice = nil
        let diagnosisRepository = diagnosisRepository
        let reviewCardsRepo = reviewCardsRepo
        let prefs = reviewPreferences
        reviewTask = Task { [weak self] in
            do {
                let inputs: ReadWriteDiagnosisInputs
                if let diagnosisRepository {
                    inputs = try await diagnosisRepository.fetchReadWriteDiagnosisInputs()
                } else {
                    inputs = ReadWriteDiagnosisInputs()
                }
                let now = Date()
                let built = ReadWriteDiagnosis.build(from: inputs, now: now)
                let dueCount: Int
                let dueCards: [ReviewCard]
                let allActive: [ReviewCard]
                let recentLogs: [ReviewLog]
                if let reviewCardsRepo {
                    dueCount = try await reviewCardsRepo.dueCount(now: Timestamp.string(for: now))
                    dueCards = try await reviewCardsRepo.dueCards(
                        now: Timestamp.string(for: now),
                        limit: prefs.reviewDailyCap * 2
                    )
                    allActive = try await reviewCardsRepo.allActiveCards()
                    let thirtyDaysAgo = Timestamp.string(for: now.addingTimeInterval(-30 * 86_400))
                    recentLogs = try await reviewCardsRepo.recentLogs(since: thirtyDaysAgo)
                } else {
                    dueCount = 0
                    dueCards = []
                    allActive = []
                    recentLogs = []
                }
                let loadedOverrides = (try? await self?.familiarityOverridesRepo?.allOverrides(targetKind: "saved_expression")) ?? [:]
                guard !Task.isCancelled, let self else { return }
                self.diagnosisInputs = inputs
                self.diagnosis = built
                self.reviewDueCount = dueCount
                self.allActiveReviewCards = allActive
                self.familiarityOverridesByID = loadedOverrides
                self.reviewQueue = ReviewQueueBuilder.snapshot(
                    dueCards: dueCards,
                    dueCount: dueCount,
                    dailyCap: prefs.reviewDailyCap,
                    halvedOnDay: prefs.srsDailyCapHalvedOnDay,
                    now: now
                )
                let vacationDate = prefs.srsVacationUntil.flatMap { Self.parseDayString($0) }
                self.sevenDayForecast = ReviewLoadForecaster.forecastNext7Days(
                    cards: allActive,
                    from: now,
                    vacationUntil: vacationDate
                )
                self.dailyHabitSnapshot = DailyHabitTracker.snapshot(
                    logs: recentLogs,
                    cards: allActive,
                    floorTarget: prefs.dailyHabitFloorCards,
                    now: now
                )
                self.weeklyNote = Self.decodeWeeklyNote(prefs.weeklyDiagnosisNote)
                self.weeklyNoteAt = prefs.weeklyDiagnosisNoteAt
                self.reviewPhase = .loaded
                self.onReviewStateChanged?()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.reviewPhase = .failed("没能读取复盘数据，请稍后重试。")
            }
        }
    }

    func refreshReviewDueCount() {
        dueCountTask?.cancel()
        let reviewCardsRepo = reviewCardsRepo
        dueCountTask = Task { [weak self] in
            do {
                let count = try await reviewCardsRepo?.dueCount(now: Timestamp.string()) ?? 0
                guard !Task.isCancelled, let self else { return }
                self.reviewDueCount = count
                self.onReviewStateChanged?()
            } catch {
                return
            }
        }
    }

    func refreshReviewAfterSourceChange() {
        if section == .reviewPractice || reviewPhase == .loaded {
            reloadReviewPractice()
        } else {
            refreshReviewDueCount()
        }
    }

    func applyReviewPreferenceChange() {
        reloadReviewPractice()
        refreshReviewDueCount()
    }

    func generateWeeklyDiagnosisNote() {
        guard !isGeneratingWeeklyNote else { return }
        weeklyNoteError = nil
        guard let reviewAssistClient else {
            weeklyNoteError = "当前还不能生成小结，本地三类洞见仍可查看。"
            return
        }
        guard let credentials = loadReviewAssistCredentials() else {
            weeklyNoteError = "还没有可用的模型凭据。本地三类洞见仍可查看。"
            return
        }
        isGeneratingWeeklyNote = true
        let diagnosis = diagnosis
        let prefs = redactionPreferencesProvider()
        let rules = customRulesProvider()
        weeklyNoteTask?.cancel()
        weeklyNoteTask = Task { [weak self] in
            do {
                let note = try await reviewAssistClient.summarizeDiagnosis(
                    diagnosis,
                    credentials: credentials,
                    redactionPreferences: prefs,
                    customRules: rules
                )
                guard !Task.isCancelled, let self else { return }
                self.weeklyNote = note
                self.weeklyNoteAt = Timestamp.string()
                self.candidatePreferences?.update { stored in
                    stored.weeklyDiagnosisNote = Self.encodeWeeklyNote(note)
                    stored.weeklyDiagnosisNoteAt = self.weeklyNoteAt
                }
                self.isGeneratingWeeklyNote = false
            } catch is CancellationError {
                guard let self else { return }
                self.isGeneratingWeeklyNote = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isGeneratingWeeklyNote = false
                self.weeklyNoteError = "这次小结没有生成成功。本地三类洞见仍可查看。"
            }
        }
    }

    func jumpToBlindSpot(_ spot: StubbornBlindSpot) {
        if let recordID = spot.polishRecordIDs.first {
            openSourceRecord(id: recordID)
            return
        }
        section = .translationVault
        translationVaultTab = .history
        if let match = diagnosisInputs.translationRecords.first(where: {
            QueryNormalizer.normalize($0.normalizedQuery) == spot.normalizedQuery
        }) {
            selectedTranslationRecordID = match.id
        }
    }

    func jumpToUnusedExpression(_ expression: SavedExpression) {
        section = .translationVault
        translationVaultTab = .corpus
        selectedSavedExpressionID = expression.id
        reloadTranslationVault()
    }

    func jumpToPortrait(_ portrait: AppScenePortrait) {
        if !portrait.writingInsufficient, let category = portrait.topErrorCategories.first {
            section = .weakness
            selectedWeaknessCategory = category
            showUnclassifiedWeakness = false
            reloadWeakness()
            return
        }
        section = .translationVault
        translationVaultTab = .history
        reloadTranslationVault()
    }

    func startPracticeFromBlindSpot(_ spot: StubbornBlindSpot) {
        if let pointID = spot.knowledgePointIDs.first,
           let entry = diagnosisInputs.knowledgeEntries.first(where: { $0.point.id == pointID }) {
            startOneOffPractice(item: MicroPracticeFactory.makeSpotFix(from: entry), sourceKind: .knowledgePoint, sourceID: pointID)
            return
        }
        if let expression = diagnosisInputs.savedExpressions.first(where: {
            QueryNormalizer.normalize($0.expressionText).contains(spot.normalizedQuery)
                || spot.normalizedQuery.contains(QueryNormalizer.normalize($0.expressionText))
        }) {
            startPracticeFromExpression(expression)
            return
        }
        reviewNotice = "这条盲区还没有可出题的工作原句。"
    }

    func startPracticeFromExpression(_ expression: SavedExpression) {
        startOneOffPractice(
            item: MicroPracticeFactory.make(from: expression),
            sourceKind: .savedExpression,
            sourceID: expression.id
        )
    }

    func startPracticeFromWeakness(_ entry: KnowledgeArchiveEntry) {
        startOneOffPractice(
            item: MicroPracticeFactory.makeSpotFix(from: entry),
            sourceKind: .knowledgePoint,
            sourceID: entry.point.id
        )
    }

    func startPracticeFromPolishRecord(_ record: PolishRecord) {
        let entry = KnowledgeArchiveEntry(
            point: KnowledgePoint(
                id: record.id,
                polishRecordID: record.id,
                kind: "phrasing",
                title: "润色对照",
                sourceSpan: record.sourceText,
                preferredText: record.polishedText ?? record.sourceText,
                rationale: nil,
                confidence: nil,
                schemaVersion: "2",
                extractorProvider: nil,
                extractorModel: nil,
                createdAt: record.createdAt,
                updatedAt: record.updatedAt,
                deletedAt: record.deletedAt
            ),
            sourceText: record.sourceText,
            polishedText: record.polishedText ?? "",
            sourceAppBundleID: record.sourceAppBundleID,
            sourceAppName: record.sourceAppName,
            recordCreatedAt: record.createdAt,
            adoptedAt: record.adoptedAt
        )
        startOneOffPractice(
            item: MicroPracticeFactory.makeSpotFix(from: entry),
            sourceKind: .polishRecord,
            sourceID: record.id
        )
    }

    func startReviewCard(_ card: ReviewCard) {
        selectedReviewCardID = card.id
        startOneOffPractice(
            item: MicroPracticeFactory.make(from: card),
            sourceKind: card.sourceKind,
            sourceID: card.sourceID,
            cardID: card.id
        )
        loadReviewLogs(cardID: card.id)
    }

    func submitPracticeAnswer() {
        guard var session = practiceSession else { return }
        session.revealed = true
        practiceSession = session
    }

    func leavePracticeSession() {
        practiceAssistTask?.cancel()
        practiceSession = nil
    }

    func requestPracticeDistractors() {
        guard var session = practiceSession, session.item.cardType == .cloze, session.item.status == .ready else { return }
        guard let reviewAssistClient, let credentials = loadReviewAssistCredentials() else {
            session.assistError = "还没有可用的模型凭据。原题仍可作答。"
            practiceSession = session
            return
        }
        session.isRequestingAssist = true
        session.assistError = nil
        practiceSession = session
        let item = session.item
        let prefs = redactionPreferencesProvider()
        let rules = customRulesProvider()
        practiceAssistTask?.cancel()
        practiceAssistTask = Task { [weak self] in
            do {
                let distractors = try await reviewAssistClient.makeDistractors(
                    item: item,
                    credentials: credentials,
                    redactionPreferences: prefs,
                    customRules: rules
                )
                guard !Task.isCancelled, let self, var current = self.practiceSession else { return }
                current.distractors = distractors
                current.isRequestingAssist = false
                self.practiceSession = current
            } catch is CancellationError {
                guard let self, var current = self.practiceSession else { return }
                current.isRequestingAssist = false
                self.practiceSession = current
            } catch {
                guard !Task.isCancelled, let self, var current = self.practiceSession else { return }
                current.isRequestingAssist = false
                current.assistError = "干扰项没有生成成功。原题仍可输入作答。"
                self.practiceSession = current
            }
        }
    }

    func requestPracticeComment() {
        guard var session = practiceSession, session.revealed else { return }
        guard let reviewAssistClient, let credentials = loadReviewAssistCredentials() else {
            session.assistError = "还没有可用的模型凭据。参考答案仍可查看。"
            practiceSession = session
            return
        }
        session.isRequestingAssist = true
        session.assistError = nil
        practiceSession = session
        let item = session.item
        let userText = session.userAnswer
        let prefs = redactionPreferencesProvider()
        let rules = customRulesProvider()
        practiceAssistTask?.cancel()
        practiceAssistTask = Task { [weak self] in
            do {
                let comment = try await reviewAssistClient.commentOnSentence(
                    prompt: item.promptText,
                    answer: item.answerText,
                    userText: userText,
                    credentials: credentials,
                    redactionPreferences: prefs,
                    customRules: rules
                )
                guard !Task.isCancelled, let self, var current = self.practiceSession else { return }
                current.comment = comment
                current.isRequestingAssist = false
                self.practiceSession = current
            } catch is CancellationError {
                guard let self, var current = self.practiceSession else { return }
                current.isRequestingAssist = false
                self.practiceSession = current
            } catch {
                guard !Task.isCancelled, let self, var current = self.practiceSession else { return }
                current.isRequestingAssist = false
                current.assistError = "点评没有生成成功。参考答案仍可查看。"
                self.practiceSession = current
            }
        }
    }

    func enqueueBlindSpot(_ spot: StubbornBlindSpot) {
        if let pointID = spot.knowledgePointIDs.first,
           let entry = diagnosisInputs.knowledgeEntries.first(where: { $0.point.id == pointID }) {
            enqueueWeakness(entry)
            return
        }
        reviewNotice = "这条盲区还没有可加入计划的写作样本。"
    }

    func enqueueExpression(_ expression: SavedExpression) {
        let item = MicroPracticeFactory.make(from: expression)
        enqueue(
            sourceKind: .savedExpression,
            sourceID: expression.id,
            item: item,
            sourceAppName: expression.sourceAppName,
            sourceCreatedAt: expression.createdAt
        )
    }

    func enqueueWeakness(_ entry: KnowledgeArchiveEntry) {
        enqueue(
            sourceKind: .knowledgePoint,
            sourceID: entry.point.id,
            item: MicroPracticeFactory.makeSpotFix(from: entry),
            sourceAppName: entry.sourceAppName,
            sourceCreatedAt: entry.occurredAt
        )
    }

    func enqueuePolishRecord(_ record: PolishRecord) {
        startPracticeFromPolishRecord(record)
        guard let session = practiceSession else { return }
        enqueue(
            sourceKind: .polishRecord,
            sourceID: record.id,
            item: session.item,
            sourceAppName: record.sourceAppName,
            sourceCreatedAt: record.createdAt
        )
        practiceSession = nil
    }

    func removeReviewCard(id: String) {
        guard let reviewCardsRepo else { return }
        mutationTask?.cancel()
        mutationTask = Task { [weak self] in
            do {
                _ = try await reviewCardsRepo.removeFromPlan(cardID: id, at: Timestamp.string())
                guard !Task.isCancelled, let self else { return }
                if self.selectedReviewCardID == id {
                    self.loadReviewLogs(cardID: id)
                }
                self.reviewNotice = "已移出温习计划，作答历史仍可查看。"
                self.reloadReviewPractice()
            } catch {
                self?.actionError = "没能移出这张温习卡，请稍后重试。"
            }
        }
    }

    func rejoinReviewCard(_ card: ReviewCard) {
        enqueue(
            sourceKind: card.sourceKind,
            sourceID: card.sourceID,
            item: MicroPracticeFactory.make(from: card),
            sourceAppName: card.promptPayload.sourceAppName,
            sourceCreatedAt: card.promptPayload.sourceCreatedAt
        )
    }

    func submitReviewRating(_ rating: ReviewRating) {
        guard let session = practiceSession, let cardID = session.cardID, session.revealed else { return }
        guard let reviewCardsRepo else { return }
        let duration = max(0, Int(Date().timeIntervalSince(session.startedAt) * 1000))
        let mode = reviewPreferences.reviewRatingMode
        mutationTask?.cancel()
        mutationTask = Task { [weak self] in
            do {
                guard let card = try await reviewCardsRepo.card(id: cardID), card.deletedAt == nil else {
                    self?.actionError = "这张温习卡已不在计划中。"
                    return
                }
                let prefs = self?.reviewPreferences ?? .default
                let result = try ReviewScheduler.apply(
                    card: card,
                    rating: rating,
                    reviewedAt: Date(),
                    durationMs: duration,
                    ratingMode: mode,
                    requestRetention: prefs.srsTargetRetention.retentionValue,
                    weights: prefs.srsCalibratedWeights
                )
                try await reviewCardsRepo.commitReview(result)
                let cardLogs = (try? await reviewCardsRepo.logs(cardID: card.id)) ?? [result.log]
                let leechStatus = LeechDetector.evaluate(card: result.card, recentLogs: cardLogs)
                guard !Task.isCancelled, let self else { return }
                self.practiceSession = nil
                self.clozeRevealLevel = .level0IntentOnly
                self.clozeRevealedLetters = 0
                if leechStatus.isLeech {
                    self.activeLeechCard = result.card
                    self.activeLeechStatus = leechStatus
                    self.reviewNotice = "检测到顽固卡（累计遗忘 \(leechStatus.cumulativeLapses) 次），建议换个角度重塑或暂停。"
                } else {
                    self.reviewNotice = "已记下这次评价，下次温习时间已更新。"
                }
                self.reloadReviewPractice()
            } catch ReviewSchedulerError.ratingNotAllowed {
                self?.actionError = "当前评价方式不接受这一档。"
            } catch {
                self?.actionError = "没能保存这次评价，请稍后重试。"
            }
        }
    }

    func loadReviewLogs(cardID: String) {
        guard let reviewCardsRepo else { return }
        Task { [weak self] in
            do {
                let logs = try await reviewCardsRepo.logs(cardID: cardID)
                let card = try await reviewCardsRepo.card(id: cardID)
                guard let self else { return }
                self.selectedReviewLogs = logs
                if let card, card.deletedAt != nil {
                    self.removedReviewCards = [card]
                }
            } catch {
                return
            }
        }
    }

    func isSourceEnrolled(kind: ReviewSourceKind, id: String) async -> Bool {
        guard let reviewCardsRepo else { return false }
        return (try? await reviewCardsRepo.activeCard(sourceKind: kind, sourceID: id)) != nil
    }

    private func startOneOffPractice(
        item: MicroPracticeItem,
        sourceKind: ReviewSourceKind?,
        sourceID: String?,
        cardID: String? = nil
    ) {
        section = .reviewPractice
        if case .idle = reviewPhase {
            reloadReviewPractice()
        }
        practiceSession = ReviewPracticeSession(
            item: item,
            sourceKind: sourceKind,
            sourceID: sourceID,
            cardID: cardID,
            startedAt: Date()
        )
        if item.status == .unavailable {
            reviewNotice = item.unavailableReason
        }
    }

    private func enqueue(
        sourceKind: ReviewSourceKind,
        sourceID: String,
        item: MicroPracticeItem,
        sourceAppName: String?,
        sourceCreatedAt: String?
    ) {
        guard item.status == .ready else {
            reviewNotice = item.unavailableReason ?? "这条内容暂时无法加入温习计划。"
            return
        }
        guard let reviewCardsRepo else { return }
        let payload = MicroPracticeFactory.payload(
            from: item,
            sourceAppName: sourceAppName,
            sourceCreatedAt: sourceCreatedAt
        )
        mutationTask?.cancel()
        mutationTask = Task { [weak self] in
            do {
                let result = try await reviewCardsRepo.enqueue(
                    sourceKind: sourceKind,
                    sourceID: sourceID,
                    cardType: item.cardType,
                    payload: payload,
                    at: Timestamp.string()
                )
                guard !Task.isCancelled, let self else { return }
                self.reviewNotice = result.alreadyEnrolled ? "这条内容已在温习计划中。" : "已加入温习计划。"
                self.reloadReviewPractice()
            } catch ReviewCardRepositoryError.sourceUnavailable {
                self?.reviewNotice = "来源记录当前不可用，无法加入温习计划。"
            } catch {
                self?.actionError = "没能加入温习计划，请稍后重试。"
            }
        }
    }

    private static func encodeWeeklyNote(_ note: WeeklyDiagnosisNote) -> String? {
        guard let data = try? JSONEncoder().encode(note) else { return note.summaryZh }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeWeeklyNote(_ raw: String?) -> WeeklyDiagnosisNote? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let data = raw.data(using: .utf8),
           let note = try? JSONDecoder().decode(WeeklyDiagnosisNote.self, from: data) {
            return note
        }
        return WeeklyDiagnosisNote(summaryZh: raw, focusItems: [])
    }
}

struct ReviewPracticeSession: Equatable {
    var item: MicroPracticeItem
    var sourceKind: ReviewSourceKind?
    var sourceID: String?
    var cardID: String?
    var userAnswer: String = ""
    var revealed: Bool = false
    var startedAt: Date
    var distractors: [String] = []
    var comment: String?
    var assistError: String?
    var isRequestingAssist: Bool = false
}
