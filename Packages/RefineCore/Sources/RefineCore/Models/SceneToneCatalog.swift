import Foundation

public struct SceneApp: Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var recommendedTone: TonePreset

    public init(id: String, displayName: String, recommendedTone: TonePreset) {
        self.id = id
        self.displayName = displayName
        self.recommendedTone = recommendedTone
    }
}

public enum SceneToneCatalog {
    public static let apps: [SceneApp] = rules.map(\.app)

    public static func match(bundleID: String?) -> SceneApp? {
        guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty else {
            return nil
        }
        var best: (length: Int, app: SceneApp)?
        for rule in rules {
            for exact in rule.exactIDs where bundleID == exact {
                if best == nil || exact.count > best!.length {
                    best = (exact.count, rule.app)
                }
            }
            for prefix in rule.prefixes where bundleID.hasPrefix(prefix) {
                if best == nil || prefix.count > best!.length {
                    best = (prefix.count, rule.app)
                }
            }
        }
        return best?.app
    }

    private struct Rule {
        var app: SceneApp
        var exactIDs: [String]
        var prefixes: [String]
    }

    private static let rules: [Rule] = [
        Rule(app: SceneApp(id: "slack", displayName: "Slack", recommendedTone: .casual), exactIDs: ["com.tinyspeck.slackmacgap"], prefixes: []),
        Rule(app: SceneApp(id: "discord", displayName: "Discord", recommendedTone: .casual), exactIDs: ["com.hnc.Discord"], prefixes: []),
        Rule(app: SceneApp(id: "teams", displayName: "Microsoft Teams", recommendedTone: .casual), exactIDs: [], prefixes: ["com.microsoft.teams"]),
        Rule(app: SceneApp(id: "feishu", displayName: "飞书", recommendedTone: .casual), exactIDs: ["com.electron.lark"], prefixes: []),
        Rule(app: SceneApp(id: "lark", displayName: "Lark", recommendedTone: .casual), exactIDs: ["com.larksuite.larkApp"], prefixes: []),
        Rule(app: SceneApp(id: "wechat", displayName: "微信", recommendedTone: .casual), exactIDs: ["com.tencent.xinWeChat", "com.tencent.xin"], prefixes: []),
        Rule(app: SceneApp(id: "telegram", displayName: "Telegram", recommendedTone: .casual), exactIDs: ["ru.keepcoder.Telegram", "org.telegram.desktop"], prefixes: []),
        Rule(app: SceneApp(id: "xcode", displayName: "Xcode", recommendedTone: .technical), exactIDs: ["com.apple.dt.Xcode"], prefixes: []),
        Rule(app: SceneApp(id: "vscode", displayName: "Visual Studio Code", recommendedTone: .technical), exactIDs: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"], prefixes: []),
        Rule(app: SceneApp(id: "cursor", displayName: "Cursor", recommendedTone: .technical), exactIDs: ["com.todesktop.230313mzl4w4u92"], prefixes: []),
        Rule(app: SceneApp(id: "terminal", displayName: "终端", recommendedTone: .technical), exactIDs: ["com.apple.Terminal"], prefixes: []),
        Rule(app: SceneApp(id: "iterm2", displayName: "iTerm2", recommendedTone: .technical), exactIDs: ["com.googlecode.iterm2"], prefixes: []),
        Rule(app: SceneApp(id: "warp", displayName: "Warp", recommendedTone: .technical), exactIDs: ["dev.warp.Warp-Stable"], prefixes: []),
        Rule(app: SceneApp(id: "linear", displayName: "Linear", recommendedTone: .technical), exactIDs: ["com.linear"], prefixes: []),
        Rule(app: SceneApp(id: "mail", displayName: "Apple Mail", recommendedTone: .formal), exactIDs: ["com.apple.mail"], prefixes: []),
        Rule(app: SceneApp(id: "outlook", displayName: "Outlook", recommendedTone: .formal), exactIDs: ["com.microsoft.Outlook"], prefixes: []),
        Rule(app: SceneApp(id: "spark", displayName: "Spark", recommendedTone: .formal), exactIDs: ["com.readdle.smartemail", "com.readdle.smartemail-Mac", "com.readdle.SparkDesktop"], prefixes: []),
    ]
}
