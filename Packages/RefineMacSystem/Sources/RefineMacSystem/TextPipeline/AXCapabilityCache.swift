import Foundation
import RefineCore

/// Thread-safe, bounded cache of per-process and per-role accessibility capability observations.
/// Never retains `AXUIElement` strong references.
public final class AXCapabilityCache: @unchecked Sendable {
    public static let shared = AXCapabilityCache()

    private let lock = NSLock()
    private let maxEntries: Int
    private var entries: [Int32: AXProcessCapabilities] = [:]
    private var insertionOrder: [Int32] = []

    public init(maxEntries: Int = AXCapabilityPolicy.defaultMaxTrackedProcesses) {
        self.maxEntries = max(1, maxEntries)
    }

    public func profile(for key: AXProcessKey) -> AXProcessCapabilities {
        lock.lock()
        defer { lock.unlock() }
        if let existing = entries[key.pid], !AXCapabilityPolicy.shouldReset(existing: existing, for: key) {
            return existing
        }
        let fresh = AXProcessCapabilities(key: key)
        storeUnlocked(fresh)
        return fresh
    }

    public func update(for key: AXProcessKey, _ transform: (inout AXProcessCapabilities) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var current: AXProcessCapabilities
        if let existing = entries[key.pid], !AXCapabilityPolicy.shouldReset(existing: existing, for: key) {
            current = existing
        } else {
            current = AXProcessCapabilities(key: key)
        }
        transform(&current)
        storeUnlocked(current)
    }

    public func reset(pid: Int32) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeValue(forKey: pid)
        insertionOrder.removeAll { $0 == pid }
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        insertionOrder.removeAll()
    }

    private func storeUnlocked(_ value: AXProcessCapabilities) {
        let pid = value.key.pid
        if entries[pid] == nil {
            insertionOrder.append(pid)
            if insertionOrder.count > maxEntries {
                let evicted = insertionOrder.removeFirst()
                entries.removeValue(forKey: evicted)
            }
        }
        entries[pid] = value
    }
}
