import AppKit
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
    private(set) var setupComplete = false
    private(set) var activeModelSummary: String?
    private var settingsWindow: SettingsWindowController?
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
            let keyModel = KeySetupModel(store: keys, preferences: preferences)
            keyModel.onCredentialsChanged = { [weak self] in
                self?.refreshSetupState()
            }
            self.keys = keyModel
            refreshSetupState()
            panel = PanelController(
                model: PolishPanelModel(
                    records: records,
                    credentials: credentials,
                    providers: LiveProviderSnapshot(keys: keys, preferences: preferences),
                    replacer: TextReplacementService(),
                    copyText: { text in
                        PasteboardClipboard().copy(text)
                    },
                    onAdopted: { [weak self] record, adoptedCredentials in
                        self?.history?.reload()
                        learning.start(record: record, credentials: adoptedCredentials)
                    }
                ),
                onOpenSettings: { [weak self] in self?.openSettings() }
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

    /// Brings up the Settings window (where LLM providers, endpoints, models, and API keys live).
    func openSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(bootstrap: self)
        }
        settingsWindow?.show()
    }

    func refreshSetupState() {
        let preferences = UserDefaultsProviderPreferences()
        let store = KeychainService()
        let snapshot = LiveProviderSnapshot(keys: store, preferences: preferences)
        let active = ProviderSelection.choose(
            preferred: snapshot.preferredProvider(),
            states: snapshot.providerStates()
        )
        setupComplete = active != nil
        if let active {
            let model = preferences.model(for: active).trimmingCharacters(in: .whitespacesAndNewlines)
            activeModelSummary = model.isEmpty ? active.displayName : "\(active.displayName) · \(model)"
        } else {
            activeModelSummary = nil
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
