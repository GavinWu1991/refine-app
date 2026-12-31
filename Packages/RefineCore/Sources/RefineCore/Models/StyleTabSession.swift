import Foundation

public enum StyleTabStatus: Sendable, Equatable {
    case idle
    case streaming
    case completed
    case failed(PolishFailure)
    case empty
    case cancelled
    case skipped
}

public struct StyleSessionEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case started
        case delta(String)
        case usage(LLMTokenUsage)
        case finished(truncated: Bool)
        case failed(PolishFailure)
    }

    public var sessionID: UUID
    public var styleID: String
    public var attempt: Int
    public var kind: Kind
    public var isCacheHit: Bool

    public init(sessionID: UUID, styleID: String, attempt: Int, kind: Kind, isCacheHit: Bool = false) {
        self.sessionID = sessionID
        self.styleID = styleID
        self.attempt = attempt
        self.kind = kind
        self.isCacheHit = isCacheHit
    }
}

public struct StyleTabSession: Sendable, Equatable, Identifiable {
    public var id: String { style.id }
    public let style: PolishStyle
    public private(set) var attempt: Int
    public private(set) var status: StyleTabStatus
    public private(set) var text: String
    public private(set) var truncated: Bool
    public var diff: WordDiff?
    public var missingSpans: [ProtectedSpan]
    public private(set) var skipReason: PolishSkipReason?

    public init(style: PolishStyle) {
        self.style = style
        self.attempt = 1
        self.status = .idle
        self.text = ""
        self.truncated = false
        self.diff = nil
        self.missingSpans = []
        self.skipReason = nil
    }

    public var isAdoptable: Bool {
        status == .completed
    }

    public var isRetryable: Bool {
        switch status {
        case .failed, .empty: true
        default: false
        }
    }

    @discardableResult
    public mutating func apply(_ event: StyleSessionEvent) -> Bool {
        guard event.styleID == style.id,
              event.attempt == attempt,
              status != .cancelled,
              status != .skipped
        else {
            return false
        }
        switch event.kind {
        case .started:
            if status == .idle {
                status = .streaming
            }
        case .delta(let piece):
            status = .streaming
            text += piece
        case .usage:
            break
        case .finished(let wasTruncated):
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = .empty
                diff = nil
                missingSpans = []
            } else {
                status = .completed
                truncated = wasTruncated
            }
        case .failed(let failure):
            status = .failed(failure)
            diff = nil
            missingSpans = []
        }
        return true
    }

    public mutating func beginAttempt(nextAttempt: Int? = nil) {
        self.attempt = nextAttempt ?? (attempt + 1)
        status = .streaming
        text = ""
        truncated = false
        diff = nil
        missingSpans = []
        skipReason = nil
    }

    public mutating func markSkipped(_ reason: PolishSkipReason) {
        status = .skipped
        skipReason = reason
        text = ""
        truncated = false
        diff = nil
        missingSpans = []
    }

    public mutating func markCancelled() {
        switch status {
        case .idle:
            break
        case .streaming:
            attempt += 1
            status = .cancelled
            text = ""
            truncated = false
            diff = nil
            missingSpans = []
            skipReason = nil
        case .completed, .failed, .empty, .cancelled, .skipped:
            break
        }
    }

    public mutating func resetToIdle() {
        attempt += 1
        status = .idle
        text = ""
        truncated = false
        diff = nil
        missingSpans = []
        skipReason = nil
    }

    mutating func replaceCompletedText(_ repaired: String) {
        guard status == .completed else { return }
        text = repaired
    }
}

public struct StyleTabSwitchDecision: Sendable, Equatable {
    public var cancelStyleIDs: [String]
    public var startStyleID: String?

    public init(cancelStyleIDs: [String] = [], startStyleID: String? = nil) {
        self.cancelStyleIDs = cancelStyleIDs
        self.startStyleID = startStyleID
    }
}

public struct StyleSessionCoordinatorState: Sendable, Equatable {
    public private(set) var sessionID: UUID?
    public private(set) var origin: PolishSessionOrigin
    public private(set) var isExpanded: Bool
    public private(set) var catalog: ResolvedStyleCatalog
    public private(set) var selectedStyleID: String
    public private(set) var tabsByStyleID: [String: StyleTabSession]
    public private(set) var frozenSourceText: String
    public private(set) var hasTriggeredDraftPolish: Bool
    public private(set) var sessionPinnedStyleID: String?

    public init(
        origin: PolishSessionOrigin = .selection,
        isExpanded: Bool = false,
        catalog: ResolvedStyleCatalog = .defaultCatalog,
        selectedStyleID: String = PolishStyleID.technical,
        frozenSourceText: String = ""
    ) {
        self.sessionID = nil
        self.origin = origin
        self.isExpanded = isExpanded
        self.catalog = catalog
        self.selectedStyleID = selectedStyleID
        self.frozenSourceText = frozenSourceText
        self.hasTriggeredDraftPolish = false
        self.sessionPinnedStyleID = nil
        self.tabsByStyleID = Dictionary(
            uniqueKeysWithValues: catalog.orderedStyles.map { ($0.id, StyleTabSession(style: $0)) }
        )
    }

    public var visibleStyles: [PolishStyle] {
        if isExpanded {
            return catalog.orderedStyles
        }
        guard let pinned = sessionPinnedStyleID,
              let style = catalog.style(for: pinned),
              !catalog.quickStyles.contains(where: { $0.id == pinned })
        else {
            return catalog.quickStyles
        }
        return [style] + catalog.quickStyles
    }

    public var selectedTab: StyleTabSession {
        if let existing = tabsByStyleID[selectedStyleID] {
            return existing
        }
        let fallbackStyle = catalog.orderedStyles.first ?? PolishStyle.builtInTechnical
        return StyleTabSession(style: fallbackStyle)
    }

    public mutating func configure(
        origin: PolishSessionOrigin,
        isExpanded: Bool,
        catalog: ResolvedStyleCatalog,
        preferredStyleID: String,
        sourceText: String
    ) {
        self.sessionID = nil
        self.origin = origin
        self.isExpanded = isExpanded
        self.catalog = catalog
        self.frozenSourceText = sourceText
        self.hasTriggeredDraftPolish = false
        self.tabsByStyleID = Dictionary(
            uniqueKeysWithValues: catalog.orderedStyles.map { ($0.id, StyleTabSession(style: $0)) }
        )
        self.sessionPinnedStyleID = nil
        let inOrdered = catalog.orderedStyles.contains { $0.id == preferredStyleID }
        let inQuick = catalog.quickStyles.contains { $0.id == preferredStyleID }
        if !isExpanded, inOrdered, !inQuick {
            self.sessionPinnedStyleID = preferredStyleID
            self.selectedStyleID = preferredStyleID
        } else if (isExpanded ? catalog.orderedStyles : catalog.quickStyles).contains(where: { $0.id == preferredStyleID }) {
            self.selectedStyleID = preferredStyleID
        } else {
            let allowed = isExpanded ? catalog.orderedStyles : catalog.quickStyles
            self.selectedStyleID = allowed.first?.id ?? catalog.orderedStyles.first?.id ?? PolishStyleID.technical
        }
    }

    public mutating func startSelectionSession(sessionID: UUID, sourceText: String) -> String {
        self.sessionID = sessionID
        self.origin = .selection
        self.frozenSourceText = sourceText
        self.hasTriggeredDraftPolish = true
        for style in catalog.orderedStyles {
            tabsByStyleID[style.id] = StyleTabSession(style: style)
        }
        if !visibleStyles.contains(where: { $0.id == selectedStyleID }) {
            selectedStyleID = catalog.quickStyles.first?.id ?? catalog.orderedStyles.first?.id ?? PolishStyleID.technical
        }
        tabsByStyleID[selectedStyleID]?.beginAttempt(nextAttempt: 1)
        return selectedStyleID
    }

    /// Expands to full Tab view. Never triggers any additional requests for inactive tabs.
    @discardableResult
    public mutating func expand() -> StyleTabSwitchDecision {
        isExpanded = true
        return StyleTabSwitchDecision()
    }

    /// Collapses back to compact Top-3 view. If the current style is outside Top 3, cancels any active stream
    /// on that tab and falls back to the first quick candidate slot without firing ghost UI state.
    public mutating func collapse(preferredQuickID: String? = nil) -> StyleTabSwitchDecision {
        isExpanded = false
        let quickIDs = catalog.quickStyleIDs
        guard !quickIDs.contains(selectedStyleID), selectedStyleID != sessionPinnedStyleID else {
            return StyleTabSwitchDecision()
        }
        let targetID: String
        if let preferredQuickID, quickIDs.contains(preferredQuickID) {
            targetID = preferredQuickID
        } else {
            targetID = quickIDs.first ?? PolishStyleID.technical
        }
        return selectStyle(targetID)
    }

    public mutating func selectStyle(_ targetID: String) -> StyleTabSwitchDecision {
        let allowed = visibleStyles
        guard allowed.contains(where: { $0.id == targetID }) else {
            return StyleTabSwitchDecision()
        }

        var cancelled: [String] = []
        if targetID != selectedStyleID {
            for (id, var tab) in tabsByStyleID where id != targetID && tab.status == .streaming {
                tab.markCancelled()
                tabsByStyleID[id] = tab
                cancelled.append(id)
            }
        }

        selectedStyleID = targetID

        guard sessionID != nil else {
            return StyleTabSwitchDecision(cancelStyleIDs: cancelled, startStyleID: nil)
        }
        if origin == .draft && !hasTriggeredDraftPolish {
            return StyleTabSwitchDecision(cancelStyleIDs: cancelled, startStyleID: nil)
        }

        guard var targetTab = tabsByStyleID[targetID] else {
            return StyleTabSwitchDecision(cancelStyleIDs: cancelled, startStyleID: nil)
        }

        switch targetTab.status {
        case .idle, .cancelled:
            targetTab.beginAttempt()
            tabsByStyleID[targetID] = targetTab
            return StyleTabSwitchDecision(cancelStyleIDs: cancelled, startStyleID: targetID)
        case .streaming, .completed, .failed, .empty, .skipped:
            return StyleTabSwitchDecision(cancelStyleIDs: cancelled, startStyleID: nil)
        }
    }

    public mutating func markSkipped(styleID: String, reason: PolishSkipReason) {
        tabsByStyleID[styleID]?.markSkipped(reason)
    }

    public mutating func forceRestart(_ styleID: String) -> String? {
        guard var tab = tabsByStyleID[styleID] else { return nil }
        tab.beginAttempt()
        tabsByStyleID[styleID] = tab
        return styleID
    }

    public mutating func retry(_ styleID: String) -> String? {
        guard sessionID != nil,
              var tab = tabsByStyleID[styleID],
              tab.isRetryable
        else { return nil }
        tab.beginAttempt()
        tabsByStyleID[styleID] = tab
        return styleID
    }

    public mutating func triggerDraftPolish(sessionID: UUID, sourceText: String) -> String {
        if sourceText != frozenSourceText || self.sessionID == nil {
            self.sessionID = sessionID
            self.frozenSourceText = sourceText
            for style in catalog.orderedStyles {
                tabsByStyleID[style.id] = StyleTabSession(style: style)
            }
        }
        origin = .draft
        hasTriggeredDraftPolish = true
        var tab = tabsByStyleID[selectedStyleID] ?? StyleTabSession(style: catalog.style(for: selectedStyleID) ?? PolishStyle.builtInTechnical)
        tab.beginAttempt()
        tabsByStyleID[selectedStyleID] = tab
        return selectedStyleID
    }

    /// Draft source text changed: cancel all streaming requests, clear all cached tabs to `.idle`,
    /// and require explicit `⌘↩` trigger before lazy loading again.
    @discardableResult
    public mutating func draftSourceTextDidChange(_ newText: String) -> [String] {
        guard origin == .draft, newText != frozenSourceText else {
            return []
        }
        var cancelled: [String] = []
        for (id, var tab) in tabsByStyleID {
            if tab.status == .streaming {
                cancelled.append(id)
            }
            tab.resetToIdle()
            tabsByStyleID[id] = tab
        }
        frozenSourceText = newText
        hasTriggeredDraftPolish = false
        return cancelled
    }

    @discardableResult
    public mutating func cancelAll() -> [String] {
        var cancelled: [String] = []
        for (id, var tab) in tabsByStyleID {
            if tab.status == .streaming {
                tab.markCancelled()
                tabsByStyleID[id] = tab
                cancelled.append(id)
            }
        }
        sessionID = nil
        hasTriggeredDraftPolish = false
        return cancelled
    }

    @discardableResult
    public mutating func apply(_ event: StyleSessionEvent) -> Bool {
        guard event.sessionID == sessionID,
              var tab = tabsByStyleID[event.styleID]
        else {
            return false
        }
        let applied = tab.apply(event)
        if applied {
            tabsByStyleID[event.styleID] = tab
        }
        return applied
    }

    public mutating func updateAnalysis(
        sessionID sid: UUID?,
        styleID: String,
        attempt: Int,
        polished: String,
        repairedPolished: String? = nil,
        diff: WordDiff,
        missing: [ProtectedSpan]
    ) {
        guard sid == sessionID,
              var tab = tabsByStyleID[styleID],
              tab.status == .completed,
              tab.attempt == attempt,
              tab.text == polished
        else {
            return
        }
        if let repairedPolished, repairedPolished != tab.text {
            tab.replaceCompletedText(repairedPolished)
        }
        tab.diff = diff
        tab.missingSpans = missing
        tabsByStyleID[styleID] = tab
    }

    public func shortcutStyleID(at index: Int) -> String? {
        let visible = visibleStyles
        guard visible.indices.contains(index) else { return nil }
        return visible[index].id
    }

    public func nextStyleID(backward: Bool = false) -> String? {
        let visible = visibleStyles
        guard !visible.isEmpty else { return nil }
        guard let currentIndex = visible.firstIndex(where: { $0.id == selectedStyleID }) else {
            return visible.first?.id
        }
        let nextIndex = (currentIndex + (backward ? visible.count - 1 : 1)) % visible.count
        return visible[nextIndex].id
    }
}

/// Picks the system prompt for one tab. Grammar correction never uses the rewrite composer or a voice profile.
public enum TabPromptComposer {
    public static func compose(
        style: PolishStyle,
        source: String,
        targetLocaleOverride: String? = nil,
        voiceProfileSummary: String? = nil,
        intensity: RewriteIntensity = .balanced,
        protectedTerms: [String] = [],
        allowsSkip: Bool = false,
        richTextMode: Bool = false
    ) -> ComposedPolishPrompt {
        if style.id == PolishStyleID.syntaxFix {
            let system = richTextMode ? "\(SyntaxFixPrompts.system)\n\n\(FastLoopPrompts.richTextRule)" : SyntaxFixPrompts.system
            let userMessage = """
            Target language: keep
            Draft:
            \(source)
            """
            return ComposedPolishPrompt(systemPrompt: system, userMessage: userMessage)
        }
        return StylePromptComposer.compose(
            style: style,
            source: source,
            targetLocaleOverride: targetLocaleOverride,
            voiceProfileSummary: voiceProfileSummary,
            intensity: intensity,
            protectedTerms: protectedTerms,
            allowsSkip: allowsSkip,
            richTextMode: richTextMode
        )
    }
}
