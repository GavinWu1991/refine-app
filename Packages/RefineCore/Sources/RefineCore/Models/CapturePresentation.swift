import Foundation

public enum CapturePresentation {
    public static let fullLimit = 20_000
    public static let previewLength = 1_000

    public static func make(
        rawText: String,
        route: CaptureRoute,
        bundleIdentifier: String?,
        appName: String?,
        frame: SelectionFrame?,
        fieldFrame: SelectionFrame? = nil,
        anchorID: String? = nil
    ) -> CapturedSelection {
        let usable = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if usable.isEmpty {
            return CapturedSelection(
                text: "",
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                frame: frame,
                fieldFrame: fieldFrame,
                isDraft: true,
                route: .unavailable,
                isPartialPreview: false,
                isWhitespaceOnly: !rawText.isEmpty,
                anchorID: nil
            )
        }
        if rawText.count > fullLimit {
            return CapturedSelection(
                text: String(rawText.prefix(previewLength)),
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                frame: frame,
                fieldFrame: fieldFrame,
                isDraft: false,
                route: route,
                isPartialPreview: true,
                anchorID: anchorID
            )
        }
        return CapturedSelection(
            text: rawText,
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            frame: frame,
            fieldFrame: fieldFrame,
            isDraft: false,
            route: route,
            isPartialPreview: false,
            anchorID: anchorID
        )
    }
}
