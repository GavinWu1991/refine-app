import Foundation
import RefineCore

func runRemoteUpdatesCatalogPricingChecks() async {
    checkSHA256Digest()
    checkSemanticVersion()
    await checkUpdateChecker()
    await checkRemoteCatalogClientAndComparator()
    checkDynamicPricingEngine()
}

private func checkSHA256Digest() {
    // FIPS 180-4 test vector: SHA-256("abc")
    expect(
        SHA256Digest.hex(of: "abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "SHA256Digest matches FIPS 180-4 vector for 'abc'"
    )
    expect(
        SHA256Digest.hex(of: "") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "SHA256Digest matches FIPS 180-4 vector for empty string"
    )
    let parsed = SHA256Digest.parseChecksumFile("BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD  models-catalog.json\n")
    expect(
        parsed == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "parseChecksumFile normalizes hex token"
    )
    expect(SHA256Digest.parseChecksumFile("not-a-sha") == nil, "invalid checksum rejected")
}

private func checkSemanticVersion() {
    let v1 = SemanticVersion("v1.2.0")
    let v2 = SemanticVersion("1.2.0")
    let beta = SemanticVersion("1.2.0-beta.1")
    let beta2 = SemanticVersion("1.2.0-beta.2")
    let next = SemanticVersion("1.2.1")

    expect(v1 == v2, "leading v stripped cleanly")
    expect(beta != nil && beta2 != nil && v2 != nil && next != nil, "valid SemVer strings parse")
    expect(beta! < beta2!, "beta.1 < beta.2")
    expect(beta2! < v2!, "prerelease < release")
    expect(v2! < next!, "1.2.0 < 1.2.1")
    expect(SemanticVersion("1.0") == SemanticVersion("1.0.0"), "2-part macOS version normalizes to patch 0")
    expect(SemanticVersion("invalid") == nil, "invalid SemVer returns nil")
}

private func checkUpdateChecker() async {
    expect(RemoteEndpoints.dlHost == "https://refine.gavwu.top", "RemoteEndpoints.dlHost unified to refine.gavwu.top")
    expect(
        RemoteEndpoints.latestManifestURL.absoluteString == "https://refine.gavwu.top/latest.json",
        "latestManifestURL points to unified domain"
    )
    expect(
        RemoteEndpoints.modelsCatalogURL.absoluteString == "https://refine.gavwu.top/config/models-catalog.json",
        "modelsCatalogURL points to unified domain"
    )
    final class UpdateStubProtocol: URLProtocol {
        nonisolated(unsafe) static var mode: String = "update"
        nonisolated(unsafe) static var lastHeaders: [String: String] = [:]

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "update-stub"
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.lastHeaders = request.allHTTPHeaderFields ?? [:]
            if Self.mode == "304" {
                let resp = HTTPURLResponse(url: request.url!, statusCode: 304, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            if Self.mode == "offline" {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let json = """
            {
              "version": "1.5.0",
              "buildNumber": 42,
              "pubDate": "2026-12-15T00:00:00Z",
              "downloadUrl": "https://refine-dl.gavwu.top/releases/Refine-v1.5.0-macOS.zip",
              "sha256": "abc123",
              "minMacOSVersion": "14.0",
              "releaseNotes": "Faster polish"
            }
            """
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json", "ETag": "\"v1.5.0\""]
            )!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(json.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [UpdateStubProtocol.self]
    let session = URLSession(configuration: config)
    let checker = UpdateChecker(
        session: session,
        manifestURL: URL(string: "update-stub://refine-dl.gavwu.top/latest.json")!
    )

    UpdateStubProtocol.mode = "update"
    let found = await checker.check(currentVersion: "1.4.0", etag: nil)
    if case .updateAvailable(let manifest, let etag) = found {
        expect(manifest.version == "1.5.0", "updateAvailable decodes version")
        expect(etag == "\"v1.5.0\"", "updateAvailable captures ETag")
    } else {
        expect(false, "expected updateAvailable")
    }
    expect(UpdateStubProtocol.lastHeaders["Authorization"] == nil, "update check sends no Authorization header")

    let same = await checker.check(currentVersion: "1.5.0", etag: nil)
    expect(same == .upToDate, "same version is upToDate")

    UpdateStubProtocol.mode = "304"
    let notMod = await checker.check(currentVersion: "1.4.0", etag: "\"v1.5.0\"")
    expect(notMod == .upToDate, "HTTP 304 treated as upToDate")
    expect(UpdateStubProtocol.lastHeaders["If-None-Match"] == "\"v1.5.0\"", "ETag sent via If-None-Match")

    UpdateStubProtocol.mode = "offline"
    let offline = await checker.check(currentVersion: "1.4.0", etag: nil)
    if case .failed = offline {
        expect(true, "offline returns .failed")
    } else {
        expect(false, "expected .failed on offline")
    }
    session.invalidateAndCancel()
}

private func checkRemoteCatalogClientAndComparator() async {
    final class CatalogStubProtocol: URLProtocol {
        nonisolated(unsafe) static var checksumOverride: String?
        nonisolated(unsafe) static var offline = false
        nonisolated(unsafe) static var payloadData = Data()

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "catalog-stub"
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            if Self.offline {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            if request.url!.path.hasSuffix(".sha256") {
                let hash = Self.checksumOverride ?? SHA256Digest.hex(of: Self.payloadData)
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("\(hash)  models-catalog.json\n".utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"cat-1\""]
            )!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.payloadData)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-catalog-check-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let catalog = RemoteModelCatalog(
        schemaVersion: 1,
        catalogVersion: "2026.12.15.1",
        generatedAt: "2026-12-15T00:00:00Z",
        providers: [
            RemoteProviderModels(
                providerID: "openai",
                recommendedFastModel: "gpt-4.1-mini",
                recommendedSlowModel: "gpt-4.1",
                models: [
                    RemoteModelEntry(id: "gpt-4.1-mini", contextWindow: 1_000_000, supportsStreaming: true),
                    RemoteModelEntry(id: "gpt-3.5-turbo", deprecated: true, replacementModelID: "gpt-4.1-mini"),
                ]
            ),
        ]
    )
    CatalogStubProtocol.payloadData = try! JSONEncoder().encode(catalog)
    CatalogStubProtocol.checksumOverride = nil
    CatalogStubProtocol.offline = false

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CatalogStubProtocol.self]
    let session = URLSession(configuration: config)
    let client = RemoteCatalogClient(session: session, cacheDirectory: tempDir)

    let url = URL(string: "catalog-stub://refine-dl.gavwu.top/config/models-catalog.json")!
    let shaURL = URL(string: "catalog-stub://refine-dl.gavwu.top/config/models-catalog.json.sha256")!

    let okOutcome = await client.fetchModelCatalog(url: url, checksumURL: shaURL)
    if case .updated(let decoded, let etag) = okOutcome {
        expect(decoded.catalogVersion == "2026.12.15.1", "verified model catalog decoded")
        expect(etag == "\"cat-1\"", "catalog ETag preserved")
    } else {
        expect(false, "expected .updated for valid SHA-256")
    }

    // Tampered checksum -> discarded and falls back to cached valid catalog
    CatalogStubProtocol.checksumOverride = String(repeating: "0", count: 64)
    let badOutcome = await client.fetchModelCatalog(url: url, checksumURL: shaURL)
    if case .fallback(let cached, _) = badOutcome {
        expect(cached?.catalogVersion == "2026.12.15.1", "checksum mismatch falls back to valid cache")
    } else {
        expect(false, "expected .fallback on SHA-256 mismatch")
    }

    // Offline -> falls back to valid cache
    CatalogStubProtocol.offline = true
    let offlineOutcome = await client.fetchModelCatalog(url: url, checksumURL: shaURL)
    if case .fallback(let cached, _) = offlineOutcome {
        expect(cached?.catalogVersion == "2026.12.15.1", "offline falls back to valid cache")
    } else {
        expect(false, "expected .fallback on offline")
    }

    // Comparator: deprecation, new recommendation, dismiss
    let depDiff = ModelRecommendationComparator.compare(
        providerID: .openai,
        currentModel: "gpt-3.5-turbo",
        catalog: catalog
    )
    if case .deprecatedCurrentModel(let replacement) = depDiff?.kind {
        expect(replacement == "gpt-4.1-mini", "deprecation suggests replacement")
    } else {
        expect(false, "expected deprecatedCurrentModel diff")
    }

    let recDiff = ModelRecommendationComparator.compare(
        providerID: .openai,
        currentModel: "gpt-4o-mini",
        catalog: catalog
    )
    if case .newFastRecommendation(let modelID) = recDiff?.kind {
        expect(modelID == "gpt-4.1-mini", "newFastRecommendation detects newer model")
    } else {
        expect(false, "expected newFastRecommendation diff")
    }

    let dismissed = ModelRecommendationComparator.compare(
        providerID: .openai,
        currentModel: "gpt-4o-mini",
        catalog: catalog,
        dismissedKeys: [recDiff!.dismissKey]
    )
    expect(dismissed == nil, "dismissed version is suppressed")

    session.invalidateAndCancel()
}

private func checkDynamicPricingEngine() {
    let custom = CustomModelPrice(
        providerID: "openai",
        modelPattern: "gpt-4o-mini",
        currency: .usd,
        inputPer1M: 10.0,
        outputPer1M: 20.0,
        cachedInputPer1M: 5.0,
        reasoningPer1M: 30.0
    )
    let remote = RemotePricingCatalog(
        catalogVersion: "2026.12.15.1",
        generatedAt: "2026-12-15T00:00:00Z",
        entries: [
            RemoteModelPriceEntry(
                providerID: "deepseek",
                modelPattern: "deepseek-chat",
                currency: .cny,
                inputPer1M: 2.0,
                outputPer1M: 8.0,
                cachedInputPer1M: 0.5
            ),
        ]
    )

    // L1: localFree
    let localEvent = makeUsageEvent(provider: "ollama", model: "qwen2.5:7b", billingMode: .localFree, prompt: 1000, completion: 500)
    let l1 = DynamicPricingEngine.estimateCost(for: localEvent, customPrices: [custom], remoteCatalog: remote)
    expect(l1.provenance == .localFree && l1.amount == 0, "L1 localFree costs 0")

    // L2: custom override beats catalog + accounts for cached & reasoning tokens
    let customEvent = makeUsageEvent(provider: "openai", model: "gpt-4o-mini", billingMode: .byok, prompt: 1_000_000, completion: 1_000_000, cached: 500_000, reasoning: 200_000)
    let l2 = DynamicPricingEngine.estimateCost(for: customEvent, customPrices: [custom], remoteCatalog: remote)
    // 500k uncached * 10 + 500k cached * 5 + 800k regular * 20 + 200k reasoning * 30 = 5 + 2.5 + 16 + 6 = 29.5
    expect(l2.provenance == .custom, "L2 custom provenance selected")
    expect(abs((l2.amount ?? 0) - 29.5) < 0.0001, "L2 accounts for cached and reasoning tokens: \(l2.amount ?? -1)")

    // L3a: remote exact match in CNY
    let dsEvent = makeUsageEvent(provider: "deepseek", model: "deepseek-chat", billingMode: .byok, prompt: 1_000_000, completion: 500_000)
    let l3a = DynamicPricingEngine.estimateCost(for: dsEvent, customPrices: [], remoteCatalog: remote)
    expect(l3a.provenance == .exactCatalog && l3a.currency == .cny, "L3a remote exact CNY match")
    expect(abs((l3a.amount ?? 0) - 6.0) < 0.0001, "L3a CNY calculation accurate")

    // L3b: gateway prefix + date suffix normalization -> familyNormalized (~ prefix)
    let datedEvent = makeUsageEvent(provider: "openai", model: "openai/gpt-4o-2025-02-19", billingMode: .byok, prompt: 100_000, completion: 100_000)
    let l3b = DynamicPricingEngine.estimateCost(for: datedEvent, customPrices: [], remoteCatalog: remote)
    expect(l3b.provenance == .familyNormalized && l3b.formattedAmount.hasPrefix("~"), "L3b familyNormalized adds ~ prefix")

    // L4: heuristic guess
    let unknownTierEvent = makeUsageEvent(provider: "custom_openai", model: "acme-super-mini-v2", billingMode: .byok, prompt: 100_000, completion: 100_000)
    let l4 = DynamicPricingEngine.estimateCost(for: unknownTierEvent, customPrices: [], remoteCatalog: remote)
    expect(l4.provenance == .heuristicGuess && l4.formattedAmount.hasPrefix("~"), "L4 heuristicGuess adds ~ prefix")

    // Unavailable fallback
    let privateEvent = makeUsageEvent(provider: "custom_openai", model: "internal-private-x", billingMode: .byok, prompt: 100_000, completion: 100_000)
    let unavail = DynamicPricingEngine.estimateCost(for: privateEvent, customPrices: [], remoteCatalog: remote)
    expect(unavail.provenance == .unavailable && unavail.formattedAmount == "暂无单价", "unknown private model falls back to 暂无单价")
}

private func makeUsageEvent(
    provider: String,
    model: String,
    billingMode: BillingMode,
    prompt: Int,
    completion: Int,
    cached: Int? = nil,
    reasoning: Int? = nil
) -> LLMUsageEvent {
    LLMUsageEvent(
        id: UUID().uuidString.lowercased(),
        requestID: UUID().uuidString.lowercased(),
        loopType: .fast,
        provider: provider,
        model: model,
        styleID: PolishStyleID.technical,
        outcome: .succeeded,
        durationMs: 400,
        usage: LLMTokenUsage(
            promptTokens: prompt,
            completionTokens: completion,
            totalTokens: prompt + completion,
            cachedTokens: cached,
            reasoningTokens: reasoning,
            source: .providerReported
        ),
        billingMode: billingMode,
        idempotencyKey: UUID().uuidString.lowercased(),
        createdAt: "2026-12-15T12:00:00Z"
    )
}
