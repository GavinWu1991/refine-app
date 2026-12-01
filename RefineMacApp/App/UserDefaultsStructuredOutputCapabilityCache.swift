import Foundation
import RefineCore

/// Persists non-sensitive Slow Loop structured output capabilities keyed by normalized `(baseURL, model)`.
final class UserDefaultsStructuredOutputCapabilityCache: StructuredOutputCapabilityCaching, @unchecked Sendable {
    private static let storageKey = "refine.slowLoop.structuredOutputCapabilityCache.v1"

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let ttl: TimeInterval

    init(
        defaults: UserDefaults = .standard,
        ttl: TimeInterval = StructuredOutputCapabilityPolicy.defaultTTL
    ) {
        self.defaults = defaults
        self.ttl = ttl
    }

    func entry(for key: StructuredOutputCapabilityKey, now: Date) -> StructuredOutputCapabilityEntry? {
        lock.lock()
        defer { lock.unlock() }
        var map = loadEntriesLocked()
        guard let existing = map[key.storageKey] else { return nil }
        if existing.isExpired(at: now) {
            map.removeValue(forKey: key.storageKey)
            saveEntriesLocked(map)
            return nil
        }
        return existing
    }

    func record(
        _ capability: LearnedStructuredOutputCapability,
        for key: StructuredOutputCapabilityKey,
        now: Date
    ) {
        lock.lock()
        defer { lock.unlock() }
        var map = loadEntriesLocked()
        map = map.filter { !$0.value.isExpired(at: now) }
        map[key.storageKey] = StructuredOutputCapabilityEntry(
            key: key,
            capability: capability,
            recordedAt: now,
            expiresAt: now.addingTimeInterval(ttl)
        )
        saveEntriesLocked(map)
    }

    func remove(for key: StructuredOutputCapabilityKey) {
        lock.lock()
        defer { lock.unlock() }
        var map = loadEntriesLocked()
        guard map.removeValue(forKey: key.storageKey) != nil else { return }
        saveEntriesLocked(map)
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: Self.storageKey)
    }

    func entry(for baseURL: URL, model: String, now: Date = Date()) -> StructuredOutputCapabilityEntry? {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return entry(for: StructuredOutputCapabilityKey(baseURL: baseURL, model: trimmed), now: now)
    }

    func remove(baseURL: URL, model: String) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        remove(for: StructuredOutputCapabilityKey(baseURL: baseURL, model: trimmed))
    }

    private func loadEntriesLocked() -> [String: StructuredOutputCapabilityEntry] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: StructuredOutputCapabilityEntry].self, from: data)) ?? [:]
    }

    private func saveEntriesLocked(_ entries: [String: StructuredOutputCapabilityEntry]) {
        if entries.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
