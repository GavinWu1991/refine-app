import Foundation
import RefineCore
@testable import RefineMacAppLib

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL \(message)\n", stderr)
        exit(1)
    }
}

final class TestAPIKeyStore: APIKeyStore, @unchecked Sendable {
    private var storage: [ProviderPresetID: String] = [:]
    func load(provider: ProviderPresetID) throws -> String? { storage[provider] }
    func save(key: String, provider: ProviderPresetID) throws { storage[provider] = key }
    func delete(provider: ProviderPresetID) throws { storage.removeValue(forKey: provider) }
}

final class CustomEndpointModelsProtocol: URLProtocol, @unchecked Sendable {
    static let baseURL = "https://custom.example.com/openai/v1"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              url.absoluteString == "\(Self.baseURL)/models",
              request.httpMethod == "GET",
              let authorization = request.value(forHTTPHeaderField: "Authorization"),
              ["Bearer opaque-test-key", "Bearer sk-proj-test-key"].contains(authorization) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"data":[{"id":"custom-deployment"}]}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class FakePolishStream: PolishStreaming, @unchecked Sendable {
    enum Behavior: Sendable {
        case success(chunks: [String], chunkDelayMs: UInt64 = 0, truncated: Bool = false)
        case failure(Error, afterChunks: [String] = [])
        case hangAfterFirst(firstChunk: String)
    }

    private let lock = NSLock()
    private var behaviorsByKey: [String: [Behavior]] = [:]
    private(set) var recordedCredentials: [LLMCredentials] = []
    private(set) var recordedSources: [String] = []
    private(set) var cancelledCount = 0
    private(set) var requestCount = 0
    private var requestCountsByStyle: [String: Int] = [:]

    func requestCount(for styleID: String) -> Int {
        lock.withLock { requestCountsByStyle[styleID, default: 0] }
    }

    func enqueue(styleID: String, _ behavior: Behavior) {
        lock.withLock {
            behaviorsByKey[styleID, default: []].append(behavior)
        }
    }

    private func recordCancellation() {
        lock.withLock {
            cancelledCount += 1
        }
    }

    func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        let styleID = request.style.id
        let behavior: Behavior = lock.withLock {
            requestCount += 1
            requestCountsByStyle[styleID, default: 0] += 1
            recordedCredentials.append(request.credentials)
            recordedSources.append(request.sourceText)
            var queue = behaviorsByKey[styleID] ?? []
            let next = queue.isEmpty ? Behavior.success(chunks: ["[\(styleID)] polished"]) : queue.removeFirst()
            behaviorsByKey[styleID] = queue
            return next
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch behavior {
                    case .success(let chunks, let delayMs, let truncated):
                        for chunk in chunks {
                            try Task.checkCancellation()
                            if delayMs > 0 {
                                try await Task.sleep(for: .milliseconds(delayMs))
                            }
                            continuation.yield(.delta(chunk))
                        }
                        continuation.yield(.finished(truncated: truncated))
                        continuation.finish()
                    case .failure(let error, let afterChunks):
                        for chunk in afterChunks {
                            try Task.checkCancellation()
                            continuation.yield(.delta(chunk))
                        }
                        throw error
                    case .hangAfterFirst(let firstChunk):
                        continuation.yield(.delta(firstChunk))
                        try await Task.sleep(for: .seconds(30))
                        continuation.finish()
                    }
                } catch is CancellationError {
                    self.recordCancellation()
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

final class FakeTextReplacer: TextReplacing, @unchecked Sendable {
    enum Mode: Sendable {
        case outcome(ReplacementOutcome)
        case suspendThen(ReplacementOutcome, delayMs: UInt64)
    }

    private let lock = NSLock()
    var mode: Mode = .outcome(.replaced(method: .accessibility))
    private(set) var calls: [(text: String, original: String, bundleIdentifier: String?)] = []

    func replaceSelection(
        text: String,
        original: String,
        anchorID: String?,
        bundleIdentifier: String?,
        route: CaptureRoute
    ) async -> ReplacementOutcome {
        let currentMode: Mode = lock.withLock {
            calls.append((text, original, bundleIdentifier))
            return mode
        }

        switch currentMode {
        case .outcome(let outcome):
            return outcome
        case .suspendThen(let outcome, let delayMs):
            try? await Task.sleep(for: .milliseconds(delayMs))
            return Task.isCancelled ? .failed(.timedOut) : outcome
        }
    }
}

final class StubCredentialsProvider: ModelCredentialProviding, @unchecked Sendable {
    private let lock = NSLock()
    var credentialsValue: LLMCredentials?

    init(_ credentials: LLMCredentials?) {
        self.credentialsValue = credentials
    }

    func credentials(for provider: ProviderPresetID) throws -> LLMCredentials? {
        lock.withLock { credentialsValue }
    }
}

final class StubProviderSnapshot: ProviderSnapshotProviding, @unchecked Sendable {
    private let lock = NSLock()
    var states: [ProviderState]
    var preferred: ProviderPresetID?

    init(states: [ProviderState], preferred: ProviderPresetID? = .openai) {
        self.states = states
        self.preferred = preferred
    }

    func providerStates() -> [ProviderState] {
        lock.withLock { states }
    }

    func preferredProvider() -> ProviderPresetID? {
        lock.withLock { preferred }
    }
}

final class InMemoryPolishRecordRepository: PolishRecordRepository, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var records: [PolishRecord] = []

    func insert(_ record: PolishRecord) async throws {
        lock.withLock {
            records.append(record)
        }
    }

    func insertAdopted(_ record: PolishRecord, at timestamp: String) async throws -> PolishRecord {
        var stored = record
        stored.adoptionState = AdoptionState.adopted
        stored.adoptedAt = timestamp
        stored.extractionState = ExtractionState.running
        try await insert(stored)
        return stored
    }

    func record(id: String) async throws -> PolishRecord? {
        lock.withLock {
            records.first { $0.id == id && $0.deletedAt == nil }
        }
    }

    func recent(limit: Int) async throws -> [PolishRecord] {
        lock.withLock {
            Array(records.filter { $0.deletedAt == nil }.prefix(limit))
        }
    }

    func search(_ query: String, limit: Int) async throws -> [PolishRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return lock.withLock {
            let active = records.filter { $0.deletedAt == nil }
            let matched = trimmed.isEmpty ? active : active.filter { $0.sourceText.contains(trimmed) }
            let sorted = matched.sorted { lhs, rhs in
                let lt = lhs.adoptedAt ?? lhs.createdAt
                let rt = rhs.adoptedAt ?? rhs.createdAt
                if lt != rt { return lt > rt }
                return lhs.id > rhs.id
            }
            return Array(sorted.prefix(limit))
        }
    }

    func softDelete(id: String, at timestamp: String) async throws {
        lock.withLock {
            if let idx = records.firstIndex(where: { $0.id == id }) {
                records[idx].deletedAt = timestamp
                records[idx].updatedAt = timestamp
            }
        }
    }

    func hideRecord(id: String, at timestamp: String) async throws -> Bool {
        lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id == id && $0.deletedAt == nil }) else {
                return false
            }
            records[idx].deletedAt = timestamp
            records[idx].updatedAt = timestamp
            return true
        }
    }

    func restoreRecord(id: String, at timestamp: String) async throws -> Bool {
        lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id == id && $0.deletedAt != nil }) else {
                return false
            }
            records[idx].deletedAt = nil
            records[idx].updatedAt = timestamp
            records[idx].deletionCause = nil
            return true
        }
    }
    func userHiddenRecords() async throws -> [PolishRecord] { [] }
    func markAdopted(id: String, at timestamp: String) async throws -> Bool { false }
    func markExtraction(id: String, state: String, at timestamp: String) async throws {}
    func completeExtraction(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool { false }
    func failExtraction(id: String, error: ExtractionFailure, at timestamp: String) async throws -> Bool { false }
    func claimRetry(id: String, at timestamp: String) async throws -> Bool { false }
    func failStaleExtractions(olderThan timestamp: String, at now: String) async throws {}
}
