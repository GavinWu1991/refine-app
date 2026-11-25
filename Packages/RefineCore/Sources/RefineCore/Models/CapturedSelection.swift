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
    public var isDraft: Bool
    public var route: CaptureRoute
    public var isPartialPreview: Bool

    public init(
        text: String,
        bundleIdentifier: String?,
        appName: String?,
        frame: SelectionFrame?,
        isDraft: Bool,
        route: CaptureRoute,
        isPartialPreview: Bool
    ) {
        self.text = text
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.frame = frame
        self.isDraft = isDraft
        self.route = route
        self.isPartialPreview = isPartialPreview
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

public enum ReplacementOutcome: Sendable, Equatable {
    case replaced
    case failed(message: String)
}

public protocol TextReplacing: Sendable {
    func replaceSelection(with text: String) async -> ReplacementOutcome
}
