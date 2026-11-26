import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import RefineCore

public final class TextCaptureService: TextCapturing, @unchecked Sendable {
    private let wake = WakeMemory()

    public init() {}

    public func captureSelection() async -> CapturedSelection {
        await captureSelection(targeting: nil)
    }

    public func captureSelection(targeting externalPID: pid_t?) async -> CapturedSelection {
        guard AccessibilityPermission.isTrusted() else {
            return .emptyDraft
        }
        let fallbackPID: pid_t?
        if let externalPID {
            let alive = await MainActor.run {
                NSRunningApplication(processIdentifier: externalPID)?.isTerminated == false
            }
            guard alive else { return .emptyDraft }
            fallbackPID = externalPID
        } else {
            fallbackPID = await MainActor.run {
                guard let frontmost = NSWorkspace.shared.frontmostApplication,
                      frontmost.bundleIdentifier != AppIdentity.bundleIdentifier
                else { return nil }
                return frontmost.processIdentifier
            }
        }

        let outcome = await Task.detached(priority: .userInitiated) {
            Self.read(targetPID: externalPID, frontmostPID: fallbackPID, wake: self.wake)
        }.value

        switch outcome.kind {
        case .secure, .dead:
            return .emptyDraft
        case .text:
            let identity = await names(for: outcome.pid)
            return CapturePresentation.make(
                rawText: outcome.text,
                route: .direct,
                bundleIdentifier: identity.0,
                appName: identity.1,
                frame: outcome.frame,
                anchorID: outcome.anchorID
            )
        case .empty:
            let frontmostIsRefine = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == AppIdentity.bundleIdentifier
            }
            if frontmostIsRefine {
                return .emptyDraft
            }
            return await clipboardFallback(pid: outcome.pid, frame: outcome.frame, anchorID: outcome.anchorID)
        }
    }

    private func clipboardFallback(pid: pid_t?, frame: SelectionFrame?, anchorID: String?) async -> CapturedSelection {
        let snapshot = await MainActor.run { PasteboardSnapshot.take() }
        let mute = OutputMute.engage()
        postCommandC()
        try? await Task.sleep(nanoseconds: 120_000_000)
        let copied = await MainActor.run { PasteboardSnapshot.currentPlainText() }
        await MainActor.run { snapshot.restore() }
        OutputMute.restore(mute)
        let identity = await names(for: pid)
        return CapturePresentation.make(
            rawText: copied,
            route: .clipboard,
            bundleIdentifier: identity.0,
            appName: identity.1,
            frame: frame,
            anchorID: anchorID
        )
    }

    private func names(for pid: pid_t?) async -> (String?, String?) {
        guard let pid else { return (nil, nil) }
        return await MainActor.run {
            let application = NSRunningApplication(processIdentifier: pid)
            return (application?.bundleIdentifier, application?.localizedName)
        }
    }

    private struct AXOutcome: Sendable {
        enum Kind: Sendable {
            case secure
            case text
            case empty
            case dead
        }

        var kind: Kind
        var text: String
        var frame: SelectionFrame?
        var pid: pid_t?
        /// Set when the focused element was registered as the capture anchor.
        var anchorID: String?
    }

    private static func read(targetPID: pid_t?, frontmostPID: pid_t?, wake: WakeMemory) -> AXOutcome {
        if IsSecureEventInputEnabled() {
            return AXOutcome(kind: .secure, text: "", frame: nil, pid: targetPID ?? frontmostPID, anchorID: nil)
        }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        let element: AXUIElement
        if let targetPID {
            let application = AXUIElementCreateApplication(targetPID)
            AXUIElementSetMessagingTimeout(application, 0.4)
            wakeIfNeeded(application, pid: targetPID, wake: wake)
            var focused: CFTypeRef?
            guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
                  let focused
            else {
                return AXOutcome(kind: .empty, text: "", frame: nil, pid: targetPID, anchorID: nil)
            }
            element = focused as! AXUIElement
        } else {
            var focused: CFTypeRef?
            if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
               let focused {
                element = focused as! AXUIElement
            } else if let frontmostPID {
                // Electron / WebView2 apps may expose a focused element only after manual accessibility wakes.
                let application = AXUIElementCreateApplication(frontmostPID)
                AXUIElementSetMessagingTimeout(application, 0.4)
                wakeIfNeeded(application, pid: frontmostPID, wake: wake)
                var appFocused: CFTypeRef?
                guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &appFocused) == .success,
                      let appFocused
                else {
                    return AXOutcome(kind: .empty, text: "", frame: nil, pid: frontmostPID, anchorID: nil)
                }
                element = appFocused as! AXUIElement
            } else {
                return AXOutcome(kind: .empty, text: "", frame: nil, pid: nil, anchorID: nil)
            }
        }

        AXUIElementSetMessagingTimeout(element, 0.4)
        var pid: pid_t = 0
        let pidStatus = AXUIElementGetPid(element, &pid)
        let resolvedPID: pid_t? = pidStatus == .success ? pid : (targetPID ?? frontmostPID)
        if let resolvedPID {
            let application = AXUIElementCreateApplication(resolvedPID)
            AXUIElementSetMessagingTimeout(application, 0.4)
            wakeIfNeeded(application, pid: resolvedPID, wake: wake)
        }
        if role(of: element) == "AXSecureTextField" || subrole(of: element) == "AXSecureTextField" {
            return AXOutcome(kind: .secure, text: "", frame: nil, pid: resolvedPID, anchorID: nil)
        }
        var selected: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected)
        let text = status == .success ? (selected as? String ?? "") : ""
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // The anchor lets replacement check later that this is still the same element and selection.
        let anchorID = resolvedPID.map {
            CaptureAnchorStore.shared.register(pid: $0, element: element, selectedText: blank ? "" : text)
        }
        if blank {
            return AXOutcome(kind: .empty, text: "", frame: bounds(of: element), pid: resolvedPID, anchorID: anchorID)
        }
        return AXOutcome(kind: .text, text: text, frame: bounds(of: element), pid: resolvedPID, anchorID: anchorID)
    }

    private static func wakeIfNeeded(_ application: AXUIElement, pid: pid_t, wake: WakeMemory) {
        guard !wake.contains(pid) else { return }
        let status = AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        wake.insert(pid)
        guard status != .attributeUnsupported else { return }
        let children = axChildren(application)
        for child in children {
            AXUIElementSetMessagingTimeout(child, 0.4)
            _ = AXUIElementSetAttributeValue(child, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            for grandchild in axChildren(child) {
                AXUIElementSetMessagingTimeout(grandchild, 0.4)
                _ = AXUIElementSetAttributeValue(grandchild, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            }
        }
        let deadline = Date().addingTimeInterval(0.2)
        while Date() < deadline {
            if !axChildren(application).isEmpty { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    private static func axChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let value
        else { return [] }
        guard CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        let array = value as! CFArray
        let count = CFArrayGetCount(array)
        var children: [AXUIElement] = []
        children.reserveCapacity(count)
        for index in 0..<count {
            let pointer = CFArrayGetValueAtIndex(array, index)
            children.append(unsafeBitCast(pointer, to: AXUIElement.self))
        }
        return children
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func subrole(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &value) == .success else {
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

    private func postCommandC() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}

private final class WakeMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var pids = Set<pid_t>()

    func contains(_ pid: pid_t) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pids.contains(pid)
    }

    func insert(_ pid: pid_t) {
        lock.lock()
        defer { lock.unlock() }
        pids.insert(pid)
    }
}
