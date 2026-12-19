import Foundation
import RefineCore

public struct RichAssetPayload: @unchecked Sendable {
    public var anchorID: String
    public var kind: RichAttachmentKind
    public var previewLabel: String
    public var displaySize: RichAttachmentSize?
    public var rawData: Data?
    public var thumbnailData: Data?
    public var fileExtension: String?
    public var originalHTMLTag: String?

    public init(
        anchorID: String,
        kind: RichAttachmentKind,
        previewLabel: String,
        displaySize: RichAttachmentSize? = nil,
        rawData: Data? = nil,
        thumbnailData: Data? = nil,
        fileExtension: String? = nil,
        originalHTMLTag: String? = nil
    ) {
        self.anchorID = anchorID
        self.kind = kind
        self.previewLabel = previewLabel
        self.displaySize = displaySize
        self.rawData = rawData
        self.thumbnailData = thumbnailData
        self.fileExtension = fileExtension
        self.originalHTMLTag = originalHTMLTag
    }
}

public struct RichAssetContext: @unchecked Sendable {
    public var contextID: String
    public var attachments: [String: RichAssetPayload]
    public var links: [String: String]

    public init(
        contextID: String = UUID().uuidString,
        attachments: [String: RichAssetPayload] = [:],
        links: [String: String] = [:]
    ) {
        self.contextID = contextID
        self.attachments = attachments
        self.links = links
    }
}

public final class RichAssetStore: @unchecked Sendable {
    public static let shared = RichAssetStore()

    private let lock = NSLock()
    private var contexts: [String: RichAssetContext] = [:]

    public init() {}

    public func store(_ context: RichAssetContext) {
        lock.lock()
        defer { lock.unlock() }
        contexts[context.contextID] = context
    }

    public func context(id: String) -> RichAssetContext? {
        lock.lock()
        defer { lock.unlock() }
        return contexts[id]
    }

    public func remove(id: String) {
        lock.lock()
        defer { lock.unlock() }
        contexts.removeValue(forKey: id)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        contexts.removeAll()
    }
}
