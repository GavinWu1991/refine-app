import Foundation

public struct OpeningStyleChoice: Sendable, Equatable {
    public var styleID: String
    public var showsRecommendation: Bool
    public var sceneDisplayName: String?

    public init(styleID: String, showsRecommendation: Bool, sceneDisplayName: String?) {
        self.styleID = styleID
        self.showsRecommendation = showsRecommendation
        self.sceneDisplayName = sceneDisplayName
    }
}

public struct CandidatePreferences: Sendable, Equatable, Codable {
    public var defaultTone: TonePreset
    public var defaultStyleID: String
    public var diffMode: DiffDisplayMode
    public var returnCopies: Bool
    public var rememberPerApp: Bool
    public var pinSyntaxFixFirst: Bool
    public var enableAutoSceneDetection: Bool
    public var enableSkipDetection: Bool
    public var sceneToneOverrides: [String: TonePreset]
    public var toneByBundleID: [String: TonePreset]
    public var styleIDByBundleID: [String: String]
    public var enableHabitRecommendation: Bool
    public var habitsByApp: [String: AppStyleHabit]
    public var autoSaveTranslationHistory: Bool
    public var reviewDailyCap: Int
    public var reviewRatingMode: ReviewRatingMode
    public var showReviewDueBadge: Bool
    public var weeklyDiagnosisNote: String?
    public var weeklyDiagnosisNoteAt: String?
    public var compactKeycapHintShownCount: Int
    public var compactKeycapHintDismissed: Bool
    public var reviewBadgePausedUntilISO: String?
    public var historySecondarySidebarWidth: Double
    public var isHistorySecondarySidebarCollapsed: Bool

    public static let `default` = CandidatePreferences()

    public static func clampedReviewDailyCap(_ value: Int) -> Int {
        min(10, max(5, value))
    }

    public static func clampedKeycapHintShownCount(_ value: Int) -> Int {
        min(5, max(0, value))
    }

    public static func clampedHistorySecondarySidebarWidth(_ value: Double) -> Double {
        guard value.isFinite else { return 320 }
        return min(420, max(240, value))
    }

    public init(
        defaultTone: TonePreset = .technical,
        defaultStyleID: String? = nil,
        diffMode: DiffDisplayMode = .full,
        returnCopies: Bool = true,
        rememberPerApp: Bool = false,
        pinSyntaxFixFirst: Bool = false,
        enableAutoSceneDetection: Bool = true,
        enableSkipDetection: Bool = true,
        sceneToneOverrides: [String: TonePreset] = [:],
        toneByBundleID: [String: TonePreset] = [:],
        styleIDByBundleID: [String: String]? = nil,
        enableHabitRecommendation: Bool = true,
        habitsByApp: [String: AppStyleHabit] = [:],
        autoSaveTranslationHistory: Bool = true,
        reviewDailyCap: Int = 8,
        reviewRatingMode: ReviewRatingMode = .four,
        showReviewDueBadge: Bool = false,
        weeklyDiagnosisNote: String? = nil,
        weeklyDiagnosisNoteAt: String? = nil,
        compactKeycapHintShownCount: Int = 0,
        compactKeycapHintDismissed: Bool = false,
        reviewBadgePausedUntilISO: String? = nil,
        historySecondarySidebarWidth: Double = 320,
        isHistorySecondarySidebarCollapsed: Bool = false
    ) {
        self.defaultTone = defaultTone
        self.defaultStyleID = defaultStyleID ?? PolishStyleID.styleID(for: defaultTone)
        self.diffMode = diffMode
        self.returnCopies = returnCopies
        self.rememberPerApp = rememberPerApp
        self.pinSyntaxFixFirst = pinSyntaxFixFirst
        self.enableAutoSceneDetection = enableAutoSceneDetection
        self.enableSkipDetection = enableSkipDetection
        self.sceneToneOverrides = sceneToneOverrides
        self.toneByBundleID = toneByBundleID
        if let styleIDByBundleID {
            self.styleIDByBundleID = styleIDByBundleID
        } else {
            self.styleIDByBundleID = toneByBundleID.mapValues { PolishStyleID.styleID(for: $0) }
        }
        self.enableHabitRecommendation = enableHabitRecommendation
        self.habitsByApp = habitsByApp
        self.autoSaveTranslationHistory = autoSaveTranslationHistory
        self.reviewDailyCap = Self.clampedReviewDailyCap(reviewDailyCap)
        self.reviewRatingMode = reviewRatingMode
        self.showReviewDueBadge = showReviewDueBadge
        self.weeklyDiagnosisNote = weeklyDiagnosisNote
        self.weeklyDiagnosisNoteAt = weeklyDiagnosisNoteAt
        self.compactKeycapHintShownCount = Self.clampedKeycapHintShownCount(compactKeycapHintShownCount)
        self.compactKeycapHintDismissed = compactKeycapHintDismissed
        self.reviewBadgePausedUntilISO = reviewBadgePausedUntilISO
        self.historySecondarySidebarWidth = Self.clampedHistorySecondarySidebarWidth(historySecondarySidebarWidth)
        self.isHistorySecondarySidebarCollapsed = isHistorySecondarySidebarCollapsed
    }

    public func tone(for bundleID: String?) -> TonePreset {
        guard rememberPerApp,
              let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let remembered = toneByBundleID[trimmed]
        else {
            return defaultTone
        }
        return remembered
    }

    public func remembering(_ tone: TonePreset, in bundleID: String?) -> CandidatePreferences {
        rememberingStyle(PolishStyleID.styleID(for: tone), in: bundleID)
    }

    public func rememberingStyle(_ styleID: String, in bundleID: String?) -> CandidatePreferences {
        guard rememberPerApp,
              let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return self
        }
        var copy = self
        copy.styleIDByBundleID[trimmed] = styleID
        if let builtinTone = PolishStyleID.builtinTone(for: styleID) {
            copy.toneByBundleID[trimmed] = builtinTone
        }
        return copy
    }

    public func resolvedQuickStyleID(for bundleID: String?, quickCandidateIDs: [String]) -> String {
        let validSet = Set(quickCandidateIDs)
        if rememberPerApp,
           let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty,
           let remembered = styleIDByBundleID[trimmed],
           validSet.contains(remembered) {
            return remembered
        }
        if validSet.contains(defaultStyleID) {
            return defaultStyleID
        }
        return quickCandidateIDs.first ?? PolishStyleID.technical
    }

    public func openingStyle(
        bundleID: String?,
        quickCandidateIDs: [String],
        now: Date = Date()
    ) -> OpeningStyleChoice {
        let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = (trimmed?.isEmpty == false) ? trimmed : nil
        let scene = SceneToneCatalog.match(bundleID: bundle)
        let quick = Set(quickCandidateIDs)
        let habit = bundle.flatMap { habitsByApp[$0] }
        let habitDisplayName: String? = {
            guard let habit else { return nil }
            let trimmedName = habit.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedName.isEmpty ? nil : trimmedName
        }()

        if let habit,
           let pinned = StyleHabitEvaluator.resolvedPinnedStyleID(habit.pinnedStyleID, quickCandidateIDs: quick) {
            return OpeningStyleChoice(
                styleID: pinned,
                showsRecommendation: false,
                sceneDisplayName: habitDisplayName ?? scene?.displayName
            )
        }

        if let scene, let override = sceneToneOverrides[scene.id] {
            return OpeningStyleChoice(
                styleID: PolishStyleID.styleID(for: override),
                showsRecommendation: false,
                sceneDisplayName: scene.displayName
            )
        }

        if rememberPerApp, let bundle, let remembered = styleIDByBundleID[bundle] {
            let quick = Set(quickCandidateIDs)
            if PolishStyleID.isBuiltin(remembered) || quick.contains(remembered) {
                return OpeningStyleChoice(
                    styleID: remembered,
                    showsRecommendation: false,
                    sceneDisplayName: scene?.displayName
                )
            }
        }

        if enableHabitRecommendation,
           let habit,
           let learned = StyleHabitEvaluator.learnedStyleID(
               from: habit.samples,
               now: now,
               quickCandidateIDs: quick
           ) {
            return OpeningStyleChoice(
                styleID: learned,
                showsRecommendation: true,
                sceneDisplayName: habitDisplayName ?? scene?.displayName
            )
        }

        if enableAutoSceneDetection, let scene {
            return OpeningStyleChoice(
                styleID: PolishStyleID.styleID(for: scene.recommendedTone),
                showsRecommendation: true,
                sceneDisplayName: scene.displayName
            )
        }

        return OpeningStyleChoice(
            styleID: resolvedQuickStyleID(for: nil, quickCandidateIDs: quickCandidateIDs),
            showsRecommendation: false,
            sceneDisplayName: nil
        )
    }

    public func recordingHabitAdopt(
        styleID: String,
        in bundleID: String?,
        displayName: String?,
        adoptedAt: Date = Date(),
        quickCandidateIDs: [String]
    ) -> CandidatePreferences {
        guard styleID != PolishStyleID.syntaxFix else { return self }
        guard let bundle = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty else {
            return self
        }
        let trimmedStyle = styleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedStyle.isEmpty else { return self }

        var copy = self
        var habit = copy.habitsByApp[bundle] ?? AppStyleHabit()
        if let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            habit.displayName = name
        }
        habit.samples.append(HabitSample(adoptedAt: adoptedAt.timeIntervalSince1970, styleID: trimmedStyle))
        habit.samples = StyleHabitEvaluator.cappedSamples(
            habit.samples,
            now: adoptedAt,
            quickCandidateIDs: Set(quickCandidateIDs)
        )
        copy.habitsByApp[bundle] = habit
        return copy
    }

    public func pinningHabit(in bundleID: String?, to styleID: String) -> CandidatePreferences {
        guard let bundle = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty else {
            return self
        }
        let trimmedStyle = styleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedStyle.isEmpty else { return self }
        var copy = self
        var habit = copy.habitsByApp[bundle] ?? AppStyleHabit()
        habit.pinnedStyleID = trimmedStyle
        copy.habitsByApp[bundle] = habit
        return copy
    }

    public func dismissingHabit(for bundleID: String?) -> CandidatePreferences {
        guard let bundle = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty else {
            return self
        }
        var copy = self
        copy.habitsByApp.removeValue(forKey: bundle)
        return copy
    }

    public func habitPreferenceRows(
        now: Date = Date(),
        quickCandidateIDs: [String]
    ) -> [HabitPreferenceRow] {
        let quick = Set(quickCandidateIDs)
        var rows: [HabitPreferenceRow] = []
        let sortedBundles = habitsByApp.keys.sorted()
        for bundleID in sortedBundles {
            guard let habit = habitsByApp[bundleID] else { continue }
            let pinned = StyleHabitEvaluator.resolvedPinnedStyleID(habit.pinnedStyleID, quickCandidateIDs: quick)
            let learned = StyleHabitEvaluator.learnedStyleID(
                from: habit.samples,
                now: now,
                quickCandidateIDs: quick
            )
            let styleID: String?
            let isPinned: Bool
            if let pinned {
                styleID = pinned
                isPinned = true
            } else if let learned {
                styleID = learned
                isPinned = false
            } else {
                continue
            }
            guard let styleID else { continue }
            let displayName = {
                let trimmed = habit.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? "这个应用" : trimmed
            }()
            let basis = StyleHabitEvaluator.basisText(
                for: styleID,
                samples: habit.samples,
                now: now,
                quickCandidateIDs: quick,
                isPinned: isPinned
            )
            rows.append(
                HabitPreferenceRow(
                    bundleID: bundleID,
                    displayName: displayName,
                    styleID: styleID,
                    isPinned: isPinned,
                    basis: basis
                )
            )
        }
        return rows
    }

    private enum CodingKeys: String, CodingKey {
        case defaultTone
        case defaultStyleID
        case diffMode
        case returnCopies
        case rememberPerApp
        case pinSyntaxFixFirst
        case enableAutoSceneDetection
        case enableSkipDetection
        case sceneToneOverrides
        case toneByBundleID
        case styleIDByBundleID
        case enableHabitRecommendation
        case habitsByApp
        case autoSaveTranslationHistory
        case reviewDailyCap
        case reviewRatingMode
        case showReviewDueBadge
        case weeklyDiagnosisNote
        case weeklyDiagnosisNoteAt
        case compactKeycapHintShownCount
        case compactKeycapHintDismissed
        case reviewBadgePausedUntilISO
        case historySecondarySidebarWidth
        case isHistorySecondarySidebarCollapsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(defaultTone.rawValue, forKey: .defaultTone)
        try container.encode(defaultStyleID, forKey: .defaultStyleID)
        try container.encode(diffMode.rawValue, forKey: .diffMode)
        try container.encode(returnCopies, forKey: .returnCopies)
        try container.encode(rememberPerApp, forKey: .rememberPerApp)
        try container.encode(pinSyntaxFixFirst, forKey: .pinSyntaxFixFirst)
        try container.encode(enableAutoSceneDetection, forKey: .enableAutoSceneDetection)
        try container.encode(enableSkipDetection, forKey: .enableSkipDetection)
        try container.encode(sceneToneOverrides.mapValues(\.rawValue), forKey: .sceneToneOverrides)
        try container.encode(toneByBundleID.mapValues(\.rawValue), forKey: .toneByBundleID)
        try container.encode(styleIDByBundleID, forKey: .styleIDByBundleID)
        try container.encode(enableHabitRecommendation, forKey: .enableHabitRecommendation)
        try container.encode(habitsByApp, forKey: .habitsByApp)
        try container.encode(autoSaveTranslationHistory, forKey: .autoSaveTranslationHistory)
        try container.encode(reviewDailyCap, forKey: .reviewDailyCap)
        try container.encode(reviewRatingMode.rawValue, forKey: .reviewRatingMode)
        try container.encode(showReviewDueBadge, forKey: .showReviewDueBadge)
        try container.encodeIfPresent(weeklyDiagnosisNote, forKey: .weeklyDiagnosisNote)
        try container.encodeIfPresent(weeklyDiagnosisNoteAt, forKey: .weeklyDiagnosisNoteAt)
        try container.encode(compactKeycapHintShownCount, forKey: .compactKeycapHintShownCount)
        try container.encode(compactKeycapHintDismissed, forKey: .compactKeycapHintDismissed)
        try container.encodeIfPresent(reviewBadgePausedUntilISO, forKey: .reviewBadgePausedUntilISO)
        try container.encode(historySecondarySidebarWidth, forKey: .historySecondarySidebarWidth)
        try container.encode(isHistorySecondarySidebarCollapsed, forKey: .isHistorySecondarySidebarCollapsed)
    }

    public init(from decoder: Decoder) throws {
        let defaults = CandidatePreferences.default
        let container = try? decoder.container(keyedBy: CodingKeys.self)

        let parsedLegacyTone: TonePreset
        if let rawTone = try? container?.decodeIfPresent(String.self, forKey: .defaultTone),
           let parsed = TonePreset(rawValue: rawTone) {
            parsedLegacyTone = parsed
        } else {
            parsedLegacyTone = defaults.defaultTone
        }
        self.defaultTone = parsedLegacyTone

        if let rawStyleID = try? container?.decodeIfPresent(String.self, forKey: .defaultStyleID),
           !rawStyleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.defaultStyleID = rawStyleID
            if let builtin = PolishStyleID.builtinTone(for: rawStyleID) {
                self.defaultTone = builtin
            }
        } else {
            self.defaultStyleID = PolishStyleID.styleID(for: parsedLegacyTone)
        }

        if let rawDiff = try? container?.decodeIfPresent(String.self, forKey: .diffMode),
           let parsedDiff = DiffDisplayMode(rawValue: rawDiff) {
            self.diffMode = parsedDiff
        } else {
            self.diffMode = defaults.diffMode
        }

        self.returnCopies = (try? container?.decodeIfPresent(Bool.self, forKey: .returnCopies)) ?? defaults.returnCopies
        self.rememberPerApp = (try? container?.decodeIfPresent(Bool.self, forKey: .rememberPerApp)) ?? defaults.rememberPerApp
        self.pinSyntaxFixFirst = (try? container?.decodeIfPresent(Bool.self, forKey: .pinSyntaxFixFirst)) ?? false
        self.enableAutoSceneDetection = (try? container?.decodeIfPresent(Bool.self, forKey: .enableAutoSceneDetection)) ?? true
        self.enableSkipDetection = (try? container?.decodeIfPresent(Bool.self, forKey: .enableSkipDetection)) ?? true
        self.autoSaveTranslationHistory = (try? container?.decodeIfPresent(Bool.self, forKey: .autoSaveTranslationHistory)) ?? true
        let decodedCap = (try? container?.decodeIfPresent(Int.self, forKey: .reviewDailyCap)) ?? 8
        self.reviewDailyCap = Self.clampedReviewDailyCap(decodedCap)
        if let rawMode = try? container?.decodeIfPresent(String.self, forKey: .reviewRatingMode),
           let mode = ReviewRatingMode(rawValue: rawMode) {
            self.reviewRatingMode = mode
        } else {
            self.reviewRatingMode = .four
        }
        self.showReviewDueBadge = (try? container?.decodeIfPresent(Bool.self, forKey: .showReviewDueBadge)) ?? false
        self.weeklyDiagnosisNote = try? container?.decodeIfPresent(String.self, forKey: .weeklyDiagnosisNote)
        self.weeklyDiagnosisNoteAt = try? container?.decodeIfPresent(String.self, forKey: .weeklyDiagnosisNoteAt)
        let decodedHintCount = (try? container?.decodeIfPresent(Int.self, forKey: .compactKeycapHintShownCount)) ?? 0
        self.compactKeycapHintShownCount = Self.clampedKeycapHintShownCount(decodedHintCount)
        self.compactKeycapHintDismissed =
            (try? container?.decodeIfPresent(Bool.self, forKey: .compactKeycapHintDismissed)) ?? false
        if let rawPaused = try? container?.decodeIfPresent(String.self, forKey: .reviewBadgePausedUntilISO) {
            let trimmed = rawPaused.trimmingCharacters(in: .whitespacesAndNewlines)
            self.reviewBadgePausedUntilISO = trimmed.isEmpty ? nil : trimmed
        } else {
            self.reviewBadgePausedUntilISO = nil
        }
        let decodedWidth = (try? container?.decodeIfPresent(Double.self, forKey: .historySecondarySidebarWidth)) ?? 320
        self.historySecondarySidebarWidth = Self.clampedHistorySecondarySidebarWidth(decodedWidth)
        self.isHistorySecondarySidebarCollapsed =
            (try? container?.decodeIfPresent(Bool.self, forKey: .isHistorySecondarySidebarCollapsed)) ?? false
        var cleanedOverrides: [String: TonePreset] = [:]
        if let rawOverrides = try? container?.decodeIfPresent([String: String].self, forKey: .sceneToneOverrides) {
            for (appID, rawTone) in rawOverrides {
                let trimmedID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedID.isEmpty,
                      SceneToneCatalog.apps.contains(where: { $0.id == trimmedID }),
                      let tone = TonePreset(rawValue: rawTone)
                else { continue }
                cleanedOverrides[trimmedID] = tone
            }
        }
        self.sceneToneOverrides = cleanedOverrides

        var cleanedLegacy: [String: TonePreset] = [:]
        if let rawMap = try? container?.decodeIfPresent([String: String].self, forKey: .toneByBundleID) {
            for (bundleID, rawValue) in rawMap {
                let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let tone = TonePreset(rawValue: rawValue) else {
                    continue
                }
                cleanedLegacy[trimmed] = tone
            }
        }
        self.toneByBundleID = cleanedLegacy

        if let rawStyleMap = try? container?.decodeIfPresent([String: String].self, forKey: .styleIDByBundleID) {
            var cleanedStyles: [String: String] = [:]
            for (bundleID, rawValue) in rawStyleMap {
                let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedStyle = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedBundle.isEmpty, !trimmedStyle.isEmpty else {
                    continue
                }
                cleanedStyles[trimmedBundle] = trimmedStyle
                if let builtin = PolishStyleID.builtinTone(for: trimmedStyle) {
                    self.toneByBundleID[trimmedBundle] = builtin
                }
            }
            self.styleIDByBundleID = cleanedStyles
        } else {
            self.styleIDByBundleID = cleanedLegacy.mapValues { PolishStyleID.styleID(for: $0) }
        }

        self.enableHabitRecommendation =
            (try? container?.decodeIfPresent(Bool.self, forKey: .enableHabitRecommendation)) ?? true

        var cleanedHabits: [String: AppStyleHabit] = [:]
        if let rawHabits = try? container?.decodeIfPresent([String: AppStyleHabit].self, forKey: .habitsByApp) {
            for (bundleID, habit) in rawHabits {
                let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedBundle.isEmpty else { continue }
                var cleanedSamples: [HabitSample] = []
                for sample in habit.samples {
                    let trimmedStyle = sample.styleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedStyle.isEmpty, sample.adoptedAt.isFinite else { continue }
                    cleanedSamples.append(HabitSample(adoptedAt: sample.adoptedAt, styleID: trimmedStyle))
                }
                let trimmedDisplay = habit.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedPin = habit.pinnedStyleID?.trimmingCharacters(in: .whitespacesAndNewlines)
                cleanedHabits[trimmedBundle] = AppStyleHabit(
                    displayName: trimmedDisplay,
                    pinnedStyleID: (trimmedPin?.isEmpty == false) ? trimmedPin : nil,
                    samples: cleanedSamples
                )
            }
        }
        self.habitsByApp = cleanedHabits
    }
}
