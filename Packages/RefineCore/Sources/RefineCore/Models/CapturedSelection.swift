import Foundation

public enum CaptureRoute: String, Sendable, Equatable {
    case direct
    case clipboard
    case unavailable
}

public struct SelectionFrame: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct CapturedSelection: Sendable, Equatable {
    public var text: String
    public var bundleIdentifier: String?
    public var appName: String?
    public var frame: SelectionFrame?
    public var fieldFrame: SelectionFrame?
    public var isDraft: Bool
    public var route: CaptureRoute
    public var isPartialPreview: Bool
    /// True when the capture was only whitespace. Empty selections stay drafts and leave this false.
    public var isWhitespaceOnly: Bool
    /// Points at the capture-side anchor (focused element and selected text). `nil` for drafts.
    public var anchorID: String?
    /// Non-nil when the captured selection contains rich formatting, links, or attachments.
    public var richDocument: RichDocumentIR?
    /// Points to the in-memory `RichAssetContext` holding local binary payloads.
    public var richAssetContextID: String?

    public init(
        text: String,
        bundleIdentifier: String?,
        appName: String?,
        frame: SelectionFrame?,
        fieldFrame: SelectionFrame? = nil,
        isDraft: Bool,
        route: CaptureRoute,
        isPartialPreview: Bool,
        isWhitespaceOnly: Bool = false,
        anchorID: String? = nil,
        richDocument: RichDocumentIR? = nil,
        richAssetContextID: String? = nil
    ) {
        self.text = text
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.frame = frame
        self.fieldFrame = fieldFrame
        self.isDraft = isDraft
        self.route = route
        self.isPartialPreview = isPartialPreview
        self.isWhitespaceOnly = isWhitespaceOnly
        self.anchorID = anchorID
        self.richDocument = richDocument
        self.richAssetContextID = richAssetContextID
    }

    public static let emptyDraft = CapturedSelection(
        text: "",
        bundleIdentifier: nil,
        appName: nil,
        frame: nil,
        isDraft: true,
        route: .unavailable,
        isPartialPreview: false
    )
}

public protocol TextCapturing: Sendable {
    func captureSelection() async -> CapturedSelection
}

/// How a replacement landed in the target app.
public enum ReplacementMethod: String, Sendable, Equatable {
    /// Written through `kAXSelectedTextAttribute` and read back.
    case accessibility
    /// Written to the clipboard, pasted with Cmd+V, then the clipboard was restored when unchanged.
    case paste
}

/// Why a replacement did not land. Each case maps to a user-visible message in `UserFacingError`.
public enum ReplacementFailure: String, Sendable, Equatable {
    /// The capture anchor is gone (a newer capture replaced it, or the app was not captured).
    case anchorMissing
    /// The source app has quit or cannot be brought to the front.
    case appUnavailable
    /// The focused element is a secure text field; nothing is written.
    case secureField
    /// The selection no longer matches what was captured.
    case selectionChanged
    /// A bounded step exceeded its time budget.
    case timedOut
    /// The paste path failed.
    case pasteFailed
    /// Accessibility permission is missing.
    case accessibilityDenied
}

public enum ReplacementOutcome: Sendable, Equatable {
    case replaced(method: ReplacementMethod)
    /// The write was sent but could not be confirmed. The target state is unknown, so the app
    /// does not try another route and does not record the adoption.
    case unconfirmed
    case failed(ReplacementFailure)
}

public struct RichPasteboardPayload: Sendable, Equatable {
    public var rtfdData: Data?
    public var rtfData: Data?
    public var htmlData: Data?
    public var plainText: String

    public init(
        rtfdData: Data? = nil,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        plainText: String
    ) {
        self.rtfdData = rtfdData
        self.rtfData = rtfData
        self.htmlData = htmlData
        self.plainText = plainText
    }
}

public enum RichReplacementOutcome: Sendable, Equatable {
    case replaced(method: ReplacementMethod)
    case fallbackCopied
    case failed(ReplacementFailure)
}

public protocol TextReplacing: Sendable {
    /// Replaces the captured selection in its source app.
    /// - Parameters:
    ///   - text: The final text to write (already framed with the original whitespace).
    ///   - original: The selection text as captured, used to detect changes.
    ///   - anchorID: The capture anchor from `CapturedSelection.anchorID`.
    ///   - bundleIdentifier: The source app, used to choose a route.
    ///   - route: How the selection was captured.
    func replaceSelection(
        text: String,
        original: String,
        anchorID: String?,
        bundleIdentifier: String?,
        route: CaptureRoute
    ) async -> ReplacementOutcome

    func replaceRichSelection(
        payload: RichPasteboardPayload,
        originalPlainText: String,
        anchorID: String?,
        bundleIdentifier: String?,
        route: CaptureRoute
    ) async -> RichReplacementOutcome
}

public extension TextReplacing {
    func replaceRichSelection(
        payload: RichPasteboardPayload,
        originalPlainText: String,
        anchorID: String?,
        bundleIdentifier: String?,
        route: CaptureRoute
    ) async -> RichReplacementOutcome {
        .fallbackCopied
    }
}
