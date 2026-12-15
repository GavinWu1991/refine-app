import Foundation

/// Full isolation key for in-memory session polish caching.
public struct PolishCacheKey: Hashable, Sendable {
    public let sourceText: String
    public let styleID: String
    public let styleInstruction: String
    public let styleUpdatedAt: String
    public let targetLocale: String
    public let voiceProfileSummary: String
    public let providerID: String
    public let normalizedBaseURL: String
    public let model: String
    public let promptVersion: String
    public let allowsSkip: Bool
    public let accelerationMode: PolishAccelerationMode

    public init(request: PolishRequest, promptVersion: String = FastLoopPrompts.version) {
        self.sourceText = request.sourceText
        self.styleID = request.style.id
        self.styleInstruction = request.style.instruction
        self.styleUpdatedAt = request.style.updatedAt
        self.targetLocale = request.targetLocale?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.voiceProfileSummary = request.voiceProfileSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.providerID = request.credentials.provider.rawValue
        self.normalizedBaseURL = EndpointCapabilityKey.normalizeBaseURL(request.credentials.baseURL)
        self.model = request.credentials.model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.promptVersion = promptVersion
        self.allowsSkip = request.allowsSkip
        self.accelerationMode = request.accelerationMode
    }
}

public struct PolishCacheEntry: Sendable, Equatable {
    public let text: String
    public let createdAt: Date
    public var lastAccessedAt: Date

    public init(text: String, createdAt: Date, lastAccessedAt: Date) {
        self.text = text
        self.createdAt = createdAt
        self.lastAccessedAt = lastAccessedAt
    }
}

/// Strictly in-memory LRU + TTL cache for same-session polish/syntax-fix results.
/// Never persisted to disk, SQLite, or logs.
public final class PolishResultCache: @unchecked Sendable {
    public static let shared = PolishResultCache()

    public let capacity: Int
    public let ttl: TimeInterval

    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var entries: [PolishCacheKey: PolishCacheEntry] = [:]

    public init(
        capacity: Int = 32,
        ttl: TimeInterval = 600,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.capacity = max(1, capacity)
        self.ttl = max(1, ttl)
        self.now = now
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public func get(_ key: PolishCacheKey) -> PolishCacheEntry? {
        lock.lock()
        defer { lock.unlock() }
        let currentTime = now()
        guard var entry = entries[key] else { return nil }
        if currentTime.timeIntervalSince(entry.createdAt) >= ttl {
            entries.removeValue(forKey: key)
            return nil
        }
        entry.lastAccessedAt = currentTime
        entries[key] = entry
        return entry
    }

    public func set(_ text: String, for key: PolishCacheKey) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let currentTime = now()
        purgeExpiredLocked(at: currentTime)
        entries[key] = PolishCacheEntry(text: text, createdAt: currentTime, lastAccessedAt: currentTime)
        while entries.count > capacity {
            if let lruKey = entries.min(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })?.key {
                entries.removeValue(forKey: lruKey)
            } else {
                break
            }
        }
    }

    public func invalidateAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }

    private func purgeExpiredLocked(at currentTime: Date) {
        entries = entries.filter { _, entry in
            currentTime.timeIntervalSince(entry.createdAt) < ttl
        }
    }
}
