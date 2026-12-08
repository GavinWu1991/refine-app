import Foundation

public struct HabitSample: Sendable, Equatable, Codable {
    public var adoptedAt: Double
    public var styleID: String

    public init(adoptedAt: Double, styleID: String) {
        self.adoptedAt = adoptedAt
        self.styleID = styleID
    }
}

public struct AppStyleHabit: Sendable, Equatable, Codable {
    public var displayName: String
    public var pinnedStyleID: String?
    public var samples: [HabitSample]

    public init(displayName: String = "", pinnedStyleID: String? = nil, samples: [HabitSample] = []) {
        self.displayName = displayName
        self.pinnedStyleID = pinnedStyleID
        self.samples = samples
    }
}

public enum StyleHabitPolicy {
    public static let windowSeconds: TimeInterval = 14 * 24 * 60 * 60
    public static let minimumAdopts = 4
    public static let minimumLeadingSharePercent = 60
    public static let minimumLeadOverSecond = 2
    public static let maxSamplesPerApp = 40
}

public struct HabitPreferenceRow: Sendable, Equatable, Identifiable {
    public var id: String { bundleID }
    public let bundleID: String
    public let displayName: String
    public let styleID: String
    public let isPinned: Bool
    public let basis: String

    public init(bundleID: String, displayName: String, styleID: String, isPinned: Bool, basis: String) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.styleID = styleID
        self.isPinned = isPinned
        self.basis = basis
    }
}

public enum StyleHabitEvaluator {
    public static func isValidStyleID(_ styleID: String, quickCandidateIDs: Set<String>) -> Bool {
        let trimmed = styleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return PolishStyleID.isBuiltin(trimmed) || quickCandidateIDs.contains(trimmed)
    }

    public static func prunedSamples(
        _ samples: [HabitSample],
        now: Date,
        quickCandidateIDs: Set<String>
    ) -> [HabitSample] {
        let cutoff = now.timeIntervalSince1970 - StyleHabitPolicy.windowSeconds
        return samples.filter { sample in
            guard sample.adoptedAt.isFinite, sample.adoptedAt >= cutoff else { return false }
            return isValidStyleID(sample.styleID, quickCandidateIDs: quickCandidateIDs)
        }
    }

    public static func countsByStyleID(
        from samples: [HabitSample]
    ) -> [String: Int] {
        var counts: [String: Int] = [:]
        for sample in samples {
            let trimmed = sample.styleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            counts[trimmed, default: 0] += 1
        }
        return counts
    }

    public static func learnedStyleID(
        from samples: [HabitSample],
        now: Date,
        quickCandidateIDs: Set<String>
    ) -> String? {
        let pruned = prunedSamples(samples, now: now, quickCandidateIDs: quickCandidateIDs)
        let total = pruned.count
        guard total >= StyleHabitPolicy.minimumAdopts else { return nil }
        let counts = countsByStyleID(from: pruned)
        let sorted = counts.sorted { lhs, rhs in
            if lhs.value == rhs.value {
                return lhs.key < rhs.key
            }
            return lhs.value > rhs.value
        }
        guard let leading = sorted.first else { return nil }
        let second = sorted.count > 1 ? sorted[1].value : 0
        guard leading.value * 100 >= total * StyleHabitPolicy.minimumLeadingSharePercent else { return nil }
        guard leading.value >= second + StyleHabitPolicy.minimumLeadOverSecond else { return nil }
        return leading.key
    }

    public static func resolvedPinnedStyleID(
        _ pinnedStyleID: String?,
        quickCandidateIDs: Set<String>
    ) -> String? {
        guard let pinnedStyleID else { return nil }
        let trimmed = pinnedStyleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidStyleID(trimmed, quickCandidateIDs: quickCandidateIDs) else { return nil }
        return trimmed
    }

    public static func cappedSamples(
        _ samples: [HabitSample],
        now: Date,
        quickCandidateIDs: Set<String>
    ) -> [HabitSample] {
        let pruned = prunedSamples(samples, now: now, quickCandidateIDs: quickCandidateIDs)
        let sorted = pruned.sorted { lhs, rhs in
            if lhs.adoptedAt == rhs.adoptedAt {
                return lhs.styleID < rhs.styleID
            }
            return lhs.adoptedAt < rhs.adoptedAt
        }
        return Array(sorted.suffix(StyleHabitPolicy.maxSamplesPerApp))
    }

    public static func basisText(
        for styleID: String,
        samples: [HabitSample],
        now: Date,
        quickCandidateIDs: Set<String>,
        isPinned: Bool
    ) -> String {
        if isPinned, learnedStyleID(from: samples, now: now, quickCandidateIDs: quickCandidateIDs) == nil {
            return "已固定"
        }
        let pruned = prunedSamples(samples, now: now, quickCandidateIDs: quickCandidateIDs)
        let total = pruned.count
        let count = countsByStyleID(from: pruned)[styleID] ?? 0
        return "最近 14 天 \(total) 次里有 \(count) 次"
    }
}