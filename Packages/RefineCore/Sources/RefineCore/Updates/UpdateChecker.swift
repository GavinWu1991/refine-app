import Foundation

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate
    case updateAvailable(ReleaseManifest, etag: String?)
    case failed(String)
}

public final class UpdateChecker: @unchecked Sendable {
    private let session: URLSession
    private let manifestURL: URL

    public init(
        session: URLSession = PolishTransport.session,
        manifestURL: URL = RemoteEndpoints.latestManifestURL
    ) {
        self.session = session
        self.manifestURL = manifestURL
    }

    public func check(currentVersion: String, etag: String? = nil) async -> UpdateCheckResult {
        let request = RemoteCatalogClient.makeReadOnlyRequest(url: manifestURL, etag: etag)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed("无法识别更新服务响应。")
            }
            if http.statusCode == 304 {
                return .upToDate
            }
            guard (200..<300).contains(http.statusCode) else {
                return .failed("检查更新失败（HTTP \(http.statusCode)）。")
            }

            let manifest = try JSONDecoder().decode(ReleaseManifest.self, from: data)
            guard let remoteVer = manifest.semanticVersion,
                  let localVer = SemanticVersion(currentVersion),
                  !manifest.downloadUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return .failed("版本清单格式无效。")
            }

            if remoteVer > localVer {
                return .updateAvailable(manifest, etag: http.value(forHTTPHeaderField: "ETag"))
            }
            return .upToDate
        } catch {
            return .failed("网络不可用或检查更新超时。")
        }
    }
}
