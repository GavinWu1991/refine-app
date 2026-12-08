import Foundation

/// Hover sentences shared by the candidate bar and the privacy settings legend.
enum PanelChromeCopy {
    static let shieldOff = "脱敏未开启。原文会发往当前模型。"
    static let shieldOnClear = "脱敏已开启。这次没有发现需要托名的内容。"
    static let shieldOnHitsPattern = "脱敏已开启。这次有 N 处已托名后发送。"

    static func shieldOnHits(_ count: Int) -> String {
        "脱敏已开启。这次有 \(count) 处已托名后发送。"
    }
}
