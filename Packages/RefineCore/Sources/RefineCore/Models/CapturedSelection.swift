import Foundation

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

    public init(
        text: String,
        bundleIdentifier: String?,
        appName: String?,
        frame: SelectionFrame?,
        isDraft: Bool
    ) {
        self.text = text
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.frame = frame
        self.isDraft = isDraft
    }

    public static let emptyDraft = CapturedSelection(
        text: "",
        bundleIdentifier: nil,
        appName: nil,
        frame: nil,
        isDraft: true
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
