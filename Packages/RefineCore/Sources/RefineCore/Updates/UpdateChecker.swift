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
            guard let remoteVer = manifest.semanticVersion else {
                return .failed("版本清单版本号无效（\(manifest.version)）。")
            }
            guard let localVer = SemanticVersion(currentVersion) else {
                return .failed("本地版本号格式无效（\(currentVersion)）。")
            }
            guard !manifest.downloadUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failed("版本清单缺少下载地址。")
            }

            if remoteVer > localVer {
                return .updateAvailable(manifest, etag: http.value(forHTTPHeaderField: "ETag"))
            }
            return .upToDate
        } catch is DecodingError {
            return .failed("版本清单 JSON 格式无效。")
        } catch let urlError as URLError where [
            .serverCertificateUntrusted,
            .serverCertificateHasBadDate,
            .serverCertificateNotYetValid,
            .serverCertificateHasUnknownRoot,
            .secureConnectionFailed
        ].contains(urlError.code) {
            return .failed("更新服务 HTTPS 证书校验失败。")
        } catch {
            return .failed("网络不可用或检查更新超时。")
        }
    }
}
