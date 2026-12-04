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

    public static let `default` = CandidatePreferences()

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
        styleIDByBundleID: [String: String]? = nil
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

    public func openingStyle(bundleID: String?, quickCandidateIDs: [String]) -> OpeningStyleChoice {
        let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = (trimmed?.isEmpty == false) ? trimmed : nil
        let scene = SceneToneCatalog.match(bundleID: bundle)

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
    }
}
