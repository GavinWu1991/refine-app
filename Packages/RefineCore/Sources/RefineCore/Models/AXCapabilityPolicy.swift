import Foundation

/// Support state for an accessibility attribute or wake mechanism on a running process or control role.
public enum AXSupportState: String, Sendable, Equatable, Codable {
    case unknown
    case supported
    case unsupported
}

/// Composite key preventing PID-reuse collisions across restarted or replaced processes.
public struct AXProcessKey: Sendable, Equatable, Hashable {
    public var pid: Int32
    /// Process launch time rounded to whole milliseconds (or `nil` if unavailable).
    public var launchTimeStamp: TimeInterval?
    public var bundleIdentifier: String?

    public init(
        pid: Int32,
        launchTimeStamp: TimeInterval? = nil,
        bundleIdentifier: String? = nil
    ) {
        self.pid = pid
        self.launchTimeStamp = launchTimeStamp
        self.bundleIdentifier = bundleIdentifier
    }

    /// Returns `true` when both keys refer to the same live process instance.
    public func matches(_ other: AXProcessKey) -> Bool {
        guard pid == other.pid else { return false }
        if let lhs = launchTimeStamp, let rhs = other.launchTimeStamp {
            return abs(lhs - rhs) < 0.5
        }
        if let lhsBundle = bundleIdentifier, let rhsBundle = other.bundleIdentifier {
            return lhsBundle == rhsBundle
        }
        return launchTimeStamp == nil && other.launchTimeStamp == nil
    }
}

/// Per-role capability observations inside a single running process.
public struct AXRoleCapabilities: Sendable, Equatable {
    public var selectedText: AXSupportState
    public var selectedTextRange: AXSupportState
    public var stringForRange: AXSupportState
    public var boundsForRange: AXSupportState
    public var textMarkerRange: AXSupportState
    public var consecutiveEmptyDirectReads: Int

    public init(
        selectedText: AXSupportState = .unknown,
        selectedTextRange: AXSupportState = .unknown,
        stringForRange: AXSupportState = .unknown,
        boundsForRange: AXSupportState = .unknown,
        textMarkerRange: AXSupportState = .unknown,
        consecutiveEmptyDirectReads: Int = 0
    ) {
        self.selectedText = selectedText
        self.selectedTextRange = selectedTextRange
        self.stringForRange = stringForRange
        self.boundsForRange = boundsForRange
        self.textMarkerRange = textMarkerRange
        self.consecutiveEmptyDirectReads = max(0, consecutiveEmptyDirectReads)
    }

    /// Whether repeated empty direct AX reads suggest converging promptly to clipboard fallback.
    public func shouldPreferFastClipboardFallback(threshold: Int = 2) -> Bool {
        consecutiveEmptyDirectReads >= max(1, threshold)
    }

    public mutating func recordDirectRead(hadText: Bool) {
        if hadText {
            consecutiveEmptyDirectReads = 0
            selectedText = .supported
        } else {
            consecutiveEmptyDirectReads = min(consecutiveEmptyDirectReads + 1, 10)
        }
    }
}

/// Process-level accessibility capability profile.
public struct AXProcessCapabilities: Sendable, Equatable {
    public var key: AXProcessKey
    public var manualAccessibility: AXSupportState
    public var wakeAttempted: Bool
    public var byRole: [String: AXRoleCapabilities]

    public init(
        key: AXProcessKey,
        manualAccessibility: AXSupportState = .unknown,
        wakeAttempted: Bool = false,
        byRole: [String: AXRoleCapabilities] = [:]
    ) {
        self.key = key
        self.manualAccessibility = manualAccessibility
        self.wakeAttempted = wakeAttempted
        self.byRole = byRole
    }

    /// Whether `wakeIfNeeded` should skip manual accessibility subtree traversal for this process.
    public var shouldSkipManualWake: Bool {
        wakeAttempted || manualAccessibility == .unsupported
    }

    public func capabilities(forRole role: String?) -> AXRoleCapabilities {
        guard let normalized = Self.normalizeRole(role) else {
            return AXRoleCapabilities()
        }
        return byRole[normalized] ?? AXRoleCapabilities()
    }

    public mutating func updateRole(_ role: String?, _ transform: (inout AXRoleCapabilities) -> Void) {
        guard let normalized = Self.normalizeRole(role) else { return }
        var current = byRole[normalized] ?? AXRoleCapabilities()
        transform(&current)
        byRole[normalized] = current
    }

    public mutating func recordManualWakeResult(supported: Bool) {
        wakeAttempted = true
        manualAccessibility = supported ? .supported : .unsupported
    }

    public static func normalizeRole(_ role: String?) -> String? {
        guard let trimmed = role?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}

/// Pure, Foundation-only policy helper managing bounded in-memory process capability entries.
public enum AXCapabilityPolicy {
    public static let defaultMaxTrackedProcesses = 64

    /// Returns whether a cached entry for `existing` should be replaced because the process changed.
    public static func shouldReset(existing: AXProcessCapabilities?, for incoming: AXProcessKey) -> Bool {
        guard let existing else { return true }
        return !existing.key.matches(incoming)
    }

    /// Determines whether bounds probing should run based on cached role capabilities.
    public static func shouldAttemptBoundsForRange(roleCapabilities: AXRoleCapabilities) -> Bool {
        roleCapabilities.boundsForRange != .unsupported && roleCapabilities.selectedTextRange != .unsupported
    }

    /// Determines whether text marker bounds probing should run based on cached role capabilities.
    public static func shouldAttemptTextMarkerBounds(roleCapabilities: AXRoleCapabilities) -> Bool {
        roleCapabilities.textMarkerRange != .unsupported
    }

    /// Determines whether surrounding range string reads should run based on cached role capabilities.
    public static func shouldAttemptStringForRange(roleCapabilities: AXRoleCapabilities) -> Bool {
        roleCapabilities.stringForRange != .unsupported
    }
}
