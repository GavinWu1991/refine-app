import AppKit
import ApplicationServices
import Foundation
import RefineCore

public struct TextCaptureService: TextCapturing, Sendable {
    public init() {}

    public func captureSelection() async -> CapturedSelection {
        let snapshot = await Task.detached(priority: .userInitiated) {
            Self.readAX()
        }.value
        let identity = await MainActor.run { () -> (String?, String?) in
            guard let pid = snapshot.pid else { return (nil, nil) }
            let application = NSRunningApplication(processIdentifier: pid)
            return (application?.bundleIdentifier, application?.localizedName)
        }
        let trimmed = snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return CapturedSelection(
            text: snapshot.text,
            bundleIdentifier: identity.0,
            appName: identity.1,
            frame: snapshot.frame,
            isDraft: trimmed.isEmpty
        )
    }

    private struct AXSnapshot: Sendable {
        var text: String
        var frame: SelectionFrame?
        var pid: pid_t?
    }

    private static func readAX() -> AXSnapshot {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused
        else {
            return AXSnapshot(text: "", frame: nil, pid: nil)
        }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.4)
        var pid: pid_t = 0
        let pidStatus = AXUIElementGetPid(element, &pid)
        let resolvedPID: pid_t? = pidStatus == .success ? pid : nil
        if let resolvedPID {
            let application = AXUIElementCreateApplication(resolvedPID)
            AXUIElementSetMessagingTimeout(application, 0.4)
            AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        if role(of: element) == "AXSecureTextField" {
            return AXSnapshot(text: "", frame: nil, pid: resolvedPID)
        }
        var selected: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected)
        let text = status == .success ? (selected as? String ?? "") : ""
        return AXSnapshot(text: text, frame: bounds(of: element), pid: resolvedPID)
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func bounds(of element: AXUIElement) -> SelectionFrame? {
        var range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
              let range
        else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            range,
            &value
        ) == .success, let value else { return nil }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgRect else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
        return SelectionFrame(
            x: rect.origin.x,
            y: rect.origin.y,
            width: rect.size.width,
            height: rect.size.height
        )
    }
}
