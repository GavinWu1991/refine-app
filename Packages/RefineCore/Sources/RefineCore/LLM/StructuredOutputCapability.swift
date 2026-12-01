import Foundation

public enum LearnedStructuredOutputCapability: String, Sendable, Codable, Equatable {
    case strictJsonSchema = "strict_json_schema"
    case jsonObjectOnly = "json_object_only"
}

public struct StructuredOutputCapabilityKey: Sendable, Codable, Hashable {
    public let normalizedBaseURL: String
    public let model: String

    public var storageKey: String {
        "\(normalizedBaseURL)#\(model)"
    }

    public init(baseURL: URL, model: String) {
        self.normalizedBaseURL = Self.normalizeBaseURL(baseURL)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(normalizedBaseURL: String, model: String) {
        self.normalizedBaseURL = normalizedBaseURL
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeBaseURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let lowerScheme = components.scheme?.lowercased()
        components.scheme = lowerScheme
        components.host = components.host?.lowercased()
        if (lowerScheme == "http" && components.port == 80)
            || (lowerScheme == "https" && components.port == 443) {
            components.port = nil
        }
        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.string
            ?? url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

public struct StructuredOutputCapabilityEntry: Sendable, Codable, Equatable {
    public var key: StructuredOutputCapabilityKey
    public var capability: LearnedStructuredOutputCapability
    public var recordedAt: Date
    public var expiresAt: Date

    public init(
        key: StructuredOutputCapabilityKey,
        capability: LearnedStructuredOutputCapability,
        recordedAt: Date,
        expiresAt: Date
    ) {
        self.key = key
        self.capability = capability
        self.recordedAt = recordedAt
        self.expiresAt = expiresAt
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        now >= expiresAt
    }
}

public enum StructuredOutputCapabilityPolicy {
    public static let defaultTTL: TimeInterval = 30 * 24 * 60 * 60
}

public protocol StructuredOutputCapabilityCaching: Sendable {
    func entry(for key: StructuredOutputCapabilityKey, now: Date) -> StructuredOutputCapabilityEntry?
    func record(_ capability: LearnedStructuredOutputCapability, for key: StructuredOutputCapabilityKey, now: Date)
    func remove(for key: StructuredOutputCapabilityKey)
    func removeAll()
}

public extension StructuredOutputCapabilityCaching {
    func entry(for key: StructuredOutputCapabilityKey) -> StructuredOutputCapabilityEntry? {
        entry(for: key, now: Date())
    }

    func record(_ capability: LearnedStructuredOutputCapability, for key: StructuredOutputCapabilityKey) {
        record(capability, for: key, now: Date())
    }
}

public final class InMemoryStructuredOutputCapabilityCache: StructuredOutputCapabilityCaching, @unchecked Sendable {
    private let lock = NSLock()
    private let ttl: TimeInterval
    private var entries: [String: StructuredOutputCapabilityEntry] = [:]

    public init(ttl: TimeInterval = StructuredOutputCapabilityPolicy.defaultTTL) {
        self.ttl = ttl
    }

    public func entry(for key: StructuredOutputCapabilityKey, now: Date) -> StructuredOutputCapabilityEntry? {
        lock.lock()
        defer { lock.unlock() }
        guard let existing = entries[key.storageKey] else { return nil }
        if existing.isExpired(at: now) {
            entries.removeValue(forKey: key.storageKey)
            return nil
        }
        return existing
    }

    public func record(
        _ capability: LearnedStructuredOutputCapability,
        for key: StructuredOutputCapabilityKey,
        now: Date
    ) {
        lock.lock()
        defer { lock.unlock() }
        entries[key.storageKey] = StructuredOutputCapabilityEntry(
            key: key,
            capability: capability,
            recordedAt: now,
            expiresAt: now.addingTimeInterval(ttl)
        )
    }

    public func remove(for key: StructuredOutputCapabilityKey) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeValue(forKey: key.storageKey)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }
}
