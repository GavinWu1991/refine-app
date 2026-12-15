import Foundation

public struct ReleaseManifest: Codable, Sendable, Equatable {
    public let version: String
    public let buildNumber: Int
    public let pubDate: String
    public let downloadUrl: String
    public let sha256: String
    public let minMacOSVersion: String
    public let releaseNotes: String?

    public init(
        version: String,
        buildNumber: Int,
        pubDate: String,
        downloadUrl: String,
        sha256: String,
        minMacOSVersion: String = "14.0",
        releaseNotes: String? = nil
    ) {
        self.version = version
        self.buildNumber = buildNumber
        self.pubDate = pubDate
        self.downloadUrl = downloadUrl
        self.sha256 = sha256
        self.minMacOSVersion = minMacOSVersion
        self.releaseNotes = releaseNotes
    }

    public var semanticVersion: SemanticVersion? {
        SemanticVersion(version)
    }
}
