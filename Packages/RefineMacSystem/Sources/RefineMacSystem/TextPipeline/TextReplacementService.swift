import ApplicationServices
import Foundation
import RefineCore

public struct TextReplacementService: TextReplacing, Sendable {
    public init() {}

    public func replaceSelection(with text: String) async -> ReplacementOutcome {
        await Task.detached(priority: .userInitiated) {
            Self.write(text)
        }.value
    }

    private static func write(_ text: String) -> ReplacementOutcome {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused
        else {
            return .failed(message: "没有找到可写回的文本框。")
        }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.4)
        let status = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        if status == .success {
            return .replaced
        }
        return .failed(message: "原位替换失败（AX \(status.rawValue)）。")
    }
}
