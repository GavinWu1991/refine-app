import Foundation
import RefineCore
import RefineMacSystem
import RefineStorage

@MainActor
@Observable
final class AppBootstrap {
    private(set) var history: HistoryModel?
    private(set) var keys: KeySetupModel?
    private(set) var panel: PanelController?
    private(set) var launchError: String?
    private var didStart = false

    func start() {
        guard !didStart else { return }
        didStart = true
        do {
            let database = try DatabaseManager.live()
            let records = GRDBPolishRecordRepository(pool: database.pool)
            let knowledge = GRDBKnowledgePointRepository(pool: database.pool)
            let keys = KeychainService()
            let preferences = UserDefaultsProviderPreferences()
            let credentials = LiveCredentials(keys: keys, preferences: preferences)
            let extractor = ExtractKnowledge(records: records, knowledge: knowledge)
            let learning = LearningCoordinator(extract: extractor)
            let staleCutoff = Timestamp.string(for: Date().addingTimeInterval(-600))
            Task {
                try? await records.failStaleExtractions(olderThan: staleCutoff, at: Timestamp.string())
                await NoOpSyncEngine().start()
            }
            history = HistoryModel(repository: records)
            self.keys = KeySetupModel(store: keys, preferences: preferences)
            panel = PanelController(
                model: PolishPanelModel(
                    records: records,
                    credentials: credentials,
                    replacer: TextReplacementService(),
                    copyText: { text in
                        PasteboardClipboard().copy(text)
                    },
                    onAdopted: { record, adoptedCredentials in
                        learning.start(record: record, credentials: adoptedCredentials)
                    }
                )
            )
            let panel = panel
            HotkeyManager.onPolish {
                Task { @MainActor in
                    await panel?.recapture()
                }
            }
        } catch {
            launchError = userMessage(for: error)
        }
    }
}

@MainActor
final class LearningCoordinator {
    private let extract: ExtractKnowledge

    init(extract: ExtractKnowledge) {
        self.extract = extract
    }

    func start(record: PolishRecord, credentials: LLMCredentials) {
        let extract = extract
        Task {
            await extract.execute(record: record, credentials: credentials)
        }
    }
}
