import Foundation

/// Which route a replacement tries first.
public enum ReplacementStrategy: String, Sendable, Equatable {
    /// Clipboard paste first. Used where AX writes are unreliable or the selection came from the clipboard.
    case pasteFirst
    /// AX write with read-back first. Paste is used only if the AX write is rejected.
    case axThenPaste
}

public enum ReplacementPlan {
    /// Chromium and Electron apps that ignore `kAXSelectedTextAttribute` writes. Data, not logic:
    /// add an entry here when a new app needs the paste route.
    public static let chromiumFamilyBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "com.tinyspeck.slackmacgap",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",
        "com.hnc.Discord",
        "notion.id",
        "md.obsidian",
    ]

    /// Prefixes for families whose bundle ids change between releases (for example `com.microsoft.teams2`
    /// or `com.microsoft.edgemac.Beta`).
    public static let chromiumFamilyPrefixes: [String] = [
        "com.microsoft.teams",
        "com.microsoft.edgemac",
    ]

    public static func isChromiumFamily(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        if chromiumFamilyBundleIDs.contains(bundleID) { return true }
        return chromiumFamilyPrefixes.contains { bundleID.hasPrefix($0) }
    }

    public static func strategy(bundleID: String?, route: CaptureRoute) -> ReplacementStrategy {
        if route == .clipboard || isChromiumFamily(bundleID: bundleID) {
            return .pasteFirst
        }
        return .axThenPaste
    }

    /// Final text to write: the original selection's leading and trailing whitespace, around the
    /// polished body. The body is trimmed; newlines inside it are kept.
    public static func framed(original: String, polished: String) -> String {
        let body = polished.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.allSatisfy(\.isWhitespace) else { return body }
        let leading = original.prefix { $0.isWhitespace }
        let trailing = original.reversed().prefix { $0.isWhitespace }.reversed()
        return String(leading) + body + String(trailing)
    }
}
