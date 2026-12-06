import CryptoKit
import Foundation
import RefineCore

public enum LocalPIIModelState: Sendable, Equatable {
    case notInstalled
    case verifying
    case ready(modelID: String, sha256: String)
    case verificationFailed(reason: String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var statusText: String {
        switch self {
        case .notInstalled:
            return "未安装（自动退回推荐组合）"
        case .verifying:
            return "正在校验模型摘要…"
        case .ready(let modelID, _):
            return "已就绪 · \(modelID)"
        case .verificationFailed(let reason):
            return "校验未通过（\(reason)），已退回推荐组合"
        }
    }
}

public enum LocalPIIModelStorageError: Error, Sendable, Equatable {
    case forbiddenLocation(String)
}

public struct LocalPIIModelManifest: Codable, Sendable, Equatable {
    public var modelID: String
    public var fileName: String
    public var sha256: String

    public init(modelID: String, fileName: String, sha256: String) {
        self.modelID = modelID
        self.fileName = fileName
        self.sha256 = sha256
    }
}

/// Mechanism 3: Optional on-device PII model manager with strict Application Support storage isolation
/// and SHA-256 digest verification. Never bundles weights into the main app and never blocks hotkeys.
public struct LocalPIIModelManager: Sendable {
    public let directoryURL: URL?

    public init(directoryURL: URL? = nil) {
        self.directoryURL = directoryURL
    }

    public static func modelsDirectoryURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        let url = base
            .appendingPathComponent(AppIdentity.bundleIdentifier, isDirectory: true)
            .appendingPathComponent("pii-models", isDirectory: true)
        try validateStorageURL(url)
        return url
    }

    public static func validateStorageURL(_ url: URL) throws {
        let path = url.standardizedFileURL.path
        let forbidden = ["Mobile Documents", "com~apple~CloudDocs", "iCloud", "/Documents/", "/Desktop/"]
        if let hit = forbidden.first(where: { path.contains($0) }) {
            throw LocalPIIModelStorageError.forbiddenLocation(hit)
        }
    }

    public static func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func verifyFile(at fileURL: URL, expectedSHA256: String) -> Bool {
        let expected = expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !expected.isEmpty,
              let actual = try? sha256Hex(of: fileURL)
        else {
            return false
        }
        return actual == expected
    }

    public func currentState() -> LocalPIIModelState {
        let resolvedDir: URL
        do {
            if let directoryURL {
                try Self.validateStorageURL(directoryURL)
                resolvedDir = directoryURL
            } else {
                resolvedDir = try Self.modelsDirectoryURL()
            }
        } catch {
            return .verificationFailed(reason: "存储路径不合规")
        }

        let manifestURL = resolvedDir.appendingPathComponent("manifest.json", isDirectory: false)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            return .notInstalled
        }
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(LocalPIIModelManifest.self, from: manifestData),
              !manifest.modelID.isEmpty,
              !manifest.fileName.isEmpty
        else {
            return .verificationFailed(reason: "模型清单损坏")
        }

        let modelFileURL = resolvedDir.appendingPathComponent(manifest.fileName, isDirectory: false)
        guard FileManager.default.fileExists(atPath: modelFileURL.path) else {
            return .verificationFailed(reason: "模型文件缺失")
        }
        guard Self.verifyFile(at: modelFileURL, expectedSHA256: manifest.sha256) else {
            return .verificationFailed(reason: "SHA-256 摘要不匹配")
        }
        return .ready(modelID: manifest.modelID, sha256: manifest.sha256.lowercased())
    }

    /// Returns additional PII spans only when the model is verified and ready;
    /// otherwise returns `[]` immediately with zero hotkey delay.
    public func detectIfReady(in text: String) -> [ExternalRedactionSpan] {
        guard !text.isEmpty, case .ready = currentState() else {
            return []
        }
        // Optional Core ML / ONNX model runtime hook: returns empty until an external verified runtime is attached.
        return []
    }
}
