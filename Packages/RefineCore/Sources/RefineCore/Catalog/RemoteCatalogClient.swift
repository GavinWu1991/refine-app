import Foundation

public enum RemoteEndpoints {
    public static let dlHost = "https://refine-dl.gavwu.top"
    public static let websiteURL = URL(string: "https://refine.gavwu.top")!
    public static let latestManifestURL = URL(string: "\(dlHost)/latest.json")!
    public static let installScriptCommand = "curl -fsSL \(dlHost)/install.sh | bash"
    public static let modelsCatalogURL = URL(string: "\(dlHost)/config/models-catalog.json")!
    public static let modelsCatalogChecksumURL = URL(string: "\(dlHost)/config/models-catalog.json.sha256")!
    public static let pricingCatalogURL = URL(string: "\(dlHost)/config/pricing-catalog.json")!
    public static let pricingCatalogChecksumURL = URL(string: "\(dlHost)/config/pricing-catalog.json.sha256")!
}

public enum RemoteCatalogFetchOutcome<T: Sendable>: Sendable {
    case updated(T, etag: String?)
    case notModified
    case fallback(T?, reason: String)
}

/// Read-only, zero-credential remote catalog fetcher with SHA-256 verification and atomic disk caching.
public final class RemoteCatalogClient: @unchecked Sendable {
    private let session: URLSession
    private let cacheDirectory: URL?

    public init(
        session: URLSession = PolishTransport.session,
        cacheDirectory: URL? = nil
    ) {
        self.session = session
        self.cacheDirectory = cacheDirectory ?? Self.defaultCacheDirectory()
    }

    public func fetchModelCatalog(
        url: URL = RemoteEndpoints.modelsCatalogURL,
        checksumURL: URL = RemoteEndpoints.modelsCatalogChecksumURL,
        etag: String? = nil
    ) async -> RemoteCatalogFetchOutcome<RemoteModelCatalog> {
        await fetchVerified(
            url: url,
            checksumURL: checksumURL,
            cacheFileName: "models-catalog.json",
            etag: etag
        ) { catalog in
            catalog.schemaVersion == 1 && !catalog.providers.isEmpty
        }
    }

    public func fetchPricingCatalog(
        url: URL = RemoteEndpoints.pricingCatalogURL,
        checksumURL: URL = RemoteEndpoints.pricingCatalogChecksumURL,
        etag: String? = nil
    ) async -> RemoteCatalogFetchOutcome<RemotePricingCatalog> {
        await fetchVerified(
            url: url,
            checksumURL: checksumURL,
            cacheFileName: "pricing-catalog.json",
            etag: etag
        ) { catalog in
            catalog.schemaVersion == 1 && !catalog.entries.isEmpty
        }
    }

    public func loadCachedModelCatalog() -> RemoteModelCatalog? {
        loadCached(fileName: "models-catalog.json", as: RemoteModelCatalog.self)
    }

    public func loadCachedPricingCatalog() -> RemotePricingCatalog? {
        loadCached(fileName: "pricing-catalog.json", as: RemotePricingCatalog.self)
    }

    private func fetchVerified<T: Decodable & Sendable>(
        url: URL,
        checksumURL: URL,
        cacheFileName: String,
        etag: String?,
        validate: (T) -> Bool
    ) async -> RemoteCatalogFetchOutcome<T> {
        var request = Self.makeReadOnlyRequest(url: url, etag: etag)
        request.timeoutInterval = 10

        do {
            let (payloadData, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .fallback(loadCached(fileName: cacheFileName, as: T.self), reason: "响应格式无效")
            }
            if http.statusCode == 304 {
                return .notModified
            }
            guard (200..<300).contains(http.statusCode) else {
                return .fallback(loadCached(fileName: cacheFileName, as: T.self), reason: "HTTP \(http.statusCode)")
            }

            let checksumRequest = Self.makeReadOnlyRequest(url: checksumURL, etag: nil)
            let (checksumData, checksumResponse) = try await session.data(for: checksumRequest)
            guard let checksumHTTP = checksumResponse as? HTTPURLResponse,
                  (200..<300).contains(checksumHTTP.statusCode),
                  let checksumText = String(data: checksumData, encoding: .utf8),
                  let expectedHex = SHA256Digest.parseChecksumFile(checksumText)
            else {
                return .fallback(loadCached(fileName: cacheFileName, as: T.self), reason: "校验摘要获取失败")
            }

            let actualHex = SHA256Digest.hex(of: payloadData)
            guard actualHex == expectedHex else {
                return .fallback(loadCached(fileName: cacheFileName, as: T.self), reason: "SHA-256 校验不匹配")
            }

            let decoded = try JSONDecoder().decode(T.self, from: payloadData)
            guard validate(decoded) else {
                return .fallback(loadCached(fileName: cacheFileName, as: T.self), reason: "目录结构或版本校验失败")
            }

            saveCached(payloadData, fileName: cacheFileName)
            let responseETag = http.value(forHTTPHeaderField: "ETag")
            return .updated(decoded, etag: responseETag)
        } catch {
            return .fallback(loadCached(fileName: cacheFileName, as: T.self), reason: error.localizedDescription)
        }
    }

    static func makeReadOnlyRequest(url: URL, etag: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        return request
    }

    private func loadCached<T: Decodable>(fileName: String, as type: T.Type) -> T? {
        guard let cacheDirectory else { return nil }
        let fileURL = cacheDirectory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func saveCached(_ data: Data, fileName: String) {
        guard let cacheDirectory else { return }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let targetURL = cacheDirectory.appendingPathComponent(fileName)
        try? data.write(to: targetURL, options: .atomic)
    }

    private static func defaultCacheDirectory() -> URL? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return nil
        }
        return appSupport
            .appendingPathComponent("com.refine.mac", isDirectory: true)
            .appendingPathComponent("remote-cache", isDirectory: true)
    }
}
