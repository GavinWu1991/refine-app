import Foundation

public struct CandidatePreferences: Sendable, Equatable, Codable {
    public var defaultTone: TonePreset
    public var diffMode: DiffDisplayMode
    public var returnCopies: Bool
    public var rememberPerApp: Bool
    public var toneByBundleID: [String: TonePreset]

    public static let `default` = CandidatePreferences()

    public init(
        defaultTone: TonePreset = .technical,
        diffMode: DiffDisplayMode = .full,
        returnCopies: Bool = true,
        rememberPerApp: Bool = false,
        toneByBundleID: [String: TonePreset] = [:]
    ) {
        self.defaultTone = defaultTone
        self.diffMode = diffMode
        self.returnCopies = returnCopies
        self.rememberPerApp = rememberPerApp
        self.toneByBundleID = toneByBundleID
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
        guard rememberPerApp,
              let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return self
        }
        var copy = self
        copy.toneByBundleID[trimmed] = tone
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case defaultTone
        case diffMode
        case returnCopies
        case rememberPerApp
        case toneByBundleID
    }

    public init(from decoder: Decoder) throws {
        let defaults = CandidatePreferences.default
        let container = try? decoder.container(keyedBy: CodingKeys.self)

        if let rawTone = try? container?.decodeIfPresent(String.self, forKey: .defaultTone),
           let parsedTone = TonePreset(rawValue: rawTone) {
            self.defaultTone = parsedTone
        } else {
            self.defaultTone = defaults.defaultTone
        }

        if let rawDiff = try? container?.decodeIfPresent(String.self, forKey: .diffMode),
           let parsedDiff = DiffDisplayMode(rawValue: rawDiff) {
            self.diffMode = parsedDiff
        } else {
            self.diffMode = defaults.diffMode
        }

        self.returnCopies = (try? container?.decodeIfPresent(Bool.self, forKey: .returnCopies)) ?? defaults.returnCopies
        self.rememberPerApp = (try? container?.decodeIfPresent(Bool.self, forKey: .rememberPerApp)) ?? defaults.rememberPerApp

        if let rawMap = try? container?.decodeIfPresent([String: String].self, forKey: .toneByBundleID) {
            var cleaned: [String: TonePreset] = [:]
            for (bundleID, rawValue) in rawMap {
                let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let tone = TonePreset(rawValue: rawValue) else {
                    continue
                }
                cleaned[trimmed] = tone
            }
            self.toneByBundleID = cleaned
        } else {
            self.toneByBundleID = defaults.toneByBundleID
        }
    }
}
