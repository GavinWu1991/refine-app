import Foundation

public enum QuickJumpDestination: Hashable, Sendable {
    case historySection(String)
    case settingsTab(String, highlightItemID: String?)
}

public struct QuickJumpEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let categoryTitle: String
    public let icon: String
    public let keywords: [String]
    public let destination: QuickJumpDestination

    public init(
        id: String,
        title: String,
        categoryTitle: String,
        icon: String,
        keywords: [String],
        destination: QuickJumpDestination
    ) {
        self.id = id
        self.title = title
        self.categoryTitle = categoryTitle
        self.icon = icon
        self.keywords = keywords
        self.destination = destination
    }
}

public enum QuickJumpCatalog {
    public static let allEntries: [QuickJumpEntry] = [
        // History & Review Sections
        QuickJumpEntry(
            id: "history.timeline",
            title: "时间轴",
            categoryTitle: "历史与复盘",
            icon: "clock",
            keywords: ["timeline", "history", "历史", "时间轴", "记录"],
            destination: .historySection("timeline")
        ),
        QuickJumpEntry(
            id: "history.archive",
            title: "英语提升档案",
            categoryTitle: "历史与复盘",
            icon: "books.vertical",
            keywords: ["archive", "knowledge", "提升", "档案", "知识点"],
            destination: .historySection("archive")
        ),
        QuickJumpEntry(
            id: "history.weakness",
            title: "薄弱点档案",
            categoryTitle: "历史与复盘",
            icon: "exclamationmark.bubble",
            keywords: ["weakness", "mistake", "薄弱点", "错因", "盲区"],
            destination: .historySection("weakness")
        ),
        QuickJumpEntry(
            id: "history.translationVault",
            title: "语料与翻译",
            categoryTitle: "历史与复盘",
            icon: "character.book.closed",
            keywords: ["corpus", "vault", "translation", "语料", "翻译", "素材本"],
            destination: .historySection("translationVault")
        ),
        QuickJumpEntry(
            id: "history.reviewPractice",
            title: "复盘与练习",
            categoryTitle: "历史与复盘",
            icon: "rectangle.and.pencil.and.ellipsis",
            keywords: ["review", "practice", "fsrs", "复盘", "练习", "温习"],
            destination: .historySection("reviewPractice")
        ),
        QuickJumpEntry(
            id: "history.usage",
            title: "用量统计",
            categoryTitle: "历史与复盘",
            icon: "chart.bar",
            keywords: ["usage", "token", "cost", "billing", "用量", "统计", "费用"],
            destination: .historySection("usage")
        ),
        QuickJumpEntry(
            id: "history.hidden",
            title: "已隐藏",
            categoryTitle: "历史与复盘",
            icon: "eye.slash",
            keywords: ["hidden", "restore", "隐藏", "恢复"],
            destination: .historySection("hidden")
        ),

        // Settings Tabs & Granular Setting Items
        QuickJumpEntry(
            id: "settings.general.defaultStyle",
            title: "默认档位",
            categoryTitle: "设置 · 通用与交互",
            icon: "slider.horizontal.3",
            keywords: ["default", "style", "tone", "默认档位", "默认风格", "语气"],
            destination: .settingsTab("general", highlightItemID: "general.defaultStyle")
        ),
        QuickJumpEntry(
            id: "settings.general.returnCopies",
            title: "回车主动作（替换 / 复制）",
            categoryTitle: "设置 · 通用与交互",
            icon: "return",
            keywords: ["return", "enter", "copy", "replace", "回车", "采纳", "替换", "复制"],
            destination: .settingsTab("general", highlightItemID: "general.returnAction")
        ),
        QuickJumpEntry(
            id: "settings.general.diffMode",
            title: "默认差异对比模式",
            categoryTitle: "设置 · 通用与交互",
            icon: "text.badge.checkmark",
            keywords: ["diff", "compare", "对比", "完整", "新增", "纯净"],
            destination: .settingsTab("general", highlightItemID: "general.diffMode")
        ),
        QuickJumpEntry(
            id: "settings.general.rememberPerApp",
            title: "按应用记住常用档位",
            categoryTitle: "设置 · 通用与交互",
            icon: "app.badge",
            keywords: ["per-app", "remember", "应用", "记忆", "习惯"],
            destination: .settingsTab("general", highlightItemID: "general.rememberPerApp")
        ),
        QuickJumpEntry(
            id: "settings.general.reviewBadge",
            title: "菜单栏待温习角标",
            categoryTitle: "设置 · 通用与交互",
            icon: "bell.badge",
            keywords: ["badge", "review", "角标", "待温习", "提醒"],
            destination: .settingsTab("general", highlightItemID: "general.reviewBadge")
        ),
        QuickJumpEntry(
            id: "settings.general.updates",
            title: "应用更新与检查",
            categoryTitle: "设置 · 通用与交互",
            icon: "arrow.triangle.2.circlepath",
            keywords: ["update", "release", "更新", "版本"],
            destination: .settingsTab("general", highlightItemID: "general.updates")
        ),
        QuickJumpEntry(
            id: "settings.shortcuts.polish",
            title: "全局润色快捷键",
            categoryTitle: "设置 · 快捷键与权限",
            icon: "command",
            keywords: ["shortcut", "hotkey", "polish", "快捷键", "热键", "润色"],
            destination: .settingsTab("shortcuts", highlightItemID: "shortcuts.polish")
        ),
        QuickJumpEntry(
            id: "settings.shortcuts.syntaxFix",
            title: "快速语法纠错快捷键",
            categoryTitle: "设置 · 快捷键与权限",
            icon: "checkmark.bubble",
            keywords: ["syntax", "grammar", "shortcut", "语法", "纠错", "快捷键"],
            destination: .settingsTab("shortcuts", highlightItemID: "shortcuts.syntaxFix")
        ),
        QuickJumpEntry(
            id: "settings.shortcuts.translate",
            title: "翻译快捷键",
            categoryTitle: "设置 · 快捷键与权限",
            icon: "character.book.closed",
            keywords: ["translate", "translation", "shortcut", "翻译快捷键", "划词翻译"],
            destination: .settingsTab("shortcuts", highlightItemID: "shortcuts.translate")
        ),
        QuickJumpEntry(
            id: "settings.shortcuts.accessibility",
            title: "辅助功能权限状态",
            categoryTitle: "设置 · 快捷键与权限",
            icon: "hand.raised",
            keywords: ["accessibility", "permission", "tcc", "辅助功能", "权限"],
            destination: .settingsTab("shortcuts", highlightItemID: "shortcuts.accessibility")
        ),
        QuickJumpEntry(
            id: "settings.models.ollama",
            title: "Ollama / 本地模型配置",
            categoryTitle: "设置 · 模型与路由",
            icon: "desktopcomputer",
            keywords: ["ollama", "local", "lmstudio", "本地模型", "离线模型"],
            destination: .settingsTab("models", highlightItemID: "models.local")
        ),
        QuickJumpEntry(
            id: "settings.models.routing",
            title: "双循环模型路由与备用模型",
            categoryTitle: "设置 · 模型与路由",
            icon: "cpu",
            keywords: ["model", "routing", "fast", "slow", "openai", "anthropic", "模型", "路由", "密钥", "key"],
            destination: .settingsTab("models", highlightItemID: "models.routing")
        ),
        QuickJumpEntry(
            id: "settings.styles",
            title: "润色风格管理",
            categoryTitle: "设置 · 润色风格",
            icon: "sparkles",
            keywords: ["styles", "custom", "prompt", "风格", "自定义风格"],
            destination: .settingsTab("styles", highlightItemID: nil)
        ),
        QuickJumpEntry(
            id: "settings.voiceProfile",
            title: "个人表达画像",
            categoryTitle: "设置 · 表达画像",
            icon: "person.text.rectangle",
            keywords: ["voice", "profile", "表达画像", "约束", "风格特征"],
            destination: .settingsTab("voiceProfile", highlightItemID: nil)
        ),
        QuickJumpEntry(
            id: "settings.privacy.redaction",
            title: "隐私脱敏开关与规则",
            categoryTitle: "设置 · 隐私与脱敏",
            icon: "shield.lefthalf.filled",
            keywords: ["privacy", "redaction", "pii", "脱敏", "脱敏开关", "隐私"],
            destination: .settingsTab("privacy", highlightItemID: "privacy.redaction")
        ),
    ]

    public static func search(query: String) -> [QuickJumpEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(allEntries.prefix(10))
        }
        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else {
            return Array(allEntries.prefix(10))
        }

        let scored: [(entry: QuickJumpEntry, score: Int)] = allEntries.compactMap { entry in
            let titleLower = entry.title.lowercased()
            let categoryLower = entry.categoryTitle.lowercased()
            let keywordsLower = entry.keywords.map { $0.lowercased() }
            let haystack = ([titleLower, categoryLower] + keywordsLower).joined(separator: " ")

            guard tokens.allSatisfy({ haystack.contains($0) }) else {
                return nil
            }

            var score = 0
            for token in tokens {
                if titleLower.hasPrefix(token) {
                    score += 100
                } else if titleLower.contains(token) {
                    score += 60
                } else if keywordsLower.contains(where: { $0 == token }) {
                    score += 50
                } else if keywordsLower.contains(where: { $0.contains(token) }) {
                    score += 30
                } else {
                    score += 10
                }
            }
            return (entry, score)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }
                return lhs.entry.title < rhs.entry.title
            }
            .map(\.entry)
    }
}
