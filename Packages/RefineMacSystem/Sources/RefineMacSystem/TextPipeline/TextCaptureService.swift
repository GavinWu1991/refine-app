import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import RefineCore

public final class TextCaptureService: TextCapturing, @unchecked Sendable {
    private let capabilityCache: AXCapabilityCache

    public init(capabilityCache: AXCapabilityCache = .shared) {
        self.capabilityCache = capabilityCache
    }

    public func captureSelection() async -> CapturedSelection {
        await captureSelection(targeting: nil)
    }

    public func captureSelection(targeting externalPID: pid_t?) async -> CapturedSelection {
        guard AccessibilityPermission.isTrusted() else {
            return .emptyDraft
        }
        let targetInfo: (pid: pid_t?, key: AXProcessKey?)
        if let externalPID {
            let resolved = await MainActor.run { () -> (Bool, AXProcessKey?) in
                guard let app = NSRunningApplication(processIdentifier: externalPID), !app.isTerminated else {
                    return (false, nil)
                }
                let key = AXProcessKey(
                    pid: externalPID,
                    launchTimeStamp: app.launchDate?.timeIntervalSince1970,
                    bundleIdentifier: app.bundleIdentifier
                )
                return (true, key)
            }
            guard resolved.0 else { return .emptyDraft }
            targetInfo = (externalPID, resolved.1)
        } else {
            targetInfo = await MainActor.run { () -> (pid_t?, AXProcessKey?) in
                guard let frontmost = NSWorkspace.shared.frontmostApplication,
                      frontmost.bundleIdentifier != AppIdentity.bundleIdentifier
                else { return (nil, nil) }
                let key = AXProcessKey(
                    pid: frontmost.processIdentifier,
                    launchTimeStamp: frontmost.launchDate?.timeIntervalSince1970,
                    bundleIdentifier: frontmost.bundleIdentifier
                )
                return (frontmost.processIdentifier, key)
            }
        }

        let cache = self.capabilityCache
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.read(
                targetPID: externalPID,
                frontmostPID: targetInfo.pid,
                processKeyHint: targetInfo.key,
                capabilityCache: cache
            )
        }.value

        switch outcome.kind {
        case .secure, .dead:
            return .emptyDraft
        case .text:
            let identity = await names(for: outcome.pid)
            if Self.shouldProbeRichText(bundleIdentifier: identity.0) {
                let richCapture = await clipboardFallback(
                    pid: outcome.pid,
                    frame: outcome.frame,
                    fieldFrame: outcome.fieldFrame,
                    anchorID: outcome.anchorID,
                    fallbackPlainText: outcome.text,
                    fallbackRoute: .direct
                )
                if richCapture.richDocument != nil {
                    return richCapture
                }
            }
            return CapturePresentation.make(
                rawText: outcome.text,
                route: .direct,
                bundleIdentifier: identity.0,
                appName: identity.1,
                frame: outcome.frame,
                fieldFrame: outcome.fieldFrame,
                anchorID: outcome.anchorID
            )
        case .empty:
            let frontmostIsRefine = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == AppIdentity.bundleIdentifier
            }
            if frontmostIsRefine {
                return .emptyDraft
            }
            return await clipboardFallback(
                pid: outcome.pid,
                frame: outcome.frame,
                fieldFrame: outcome.fieldFrame,
                anchorID: outcome.anchorID
            )
        }
    }

    private static let plainTextOnlyBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "dev.zed.Zed",
        "com.sublimetext.4",
        "com.todesktop.230313mzl4w4u92", // Cursor
    ]

    private static let richTextHostBundleIDs: Set<String> = [
        "com.apple.mail",
        "com.apple.Notes",
        "com.apple.TextEdit",
        "com.apple.iWork.Pages",
        "com.microsoft.Word",
        "notion.id",
        "com.tinyspeck.slackmacgap",
        "com.electron.lark",
        "com.bytedance.feishu",
        "com.google.Chrome",
        "com.apple.Safari",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "company.thebrowser.Browser",
    ]

    private static func shouldProbeRichText(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        if plainTextOnlyBundleIDs.contains(bundleIdentifier) {
            return false
        }
        return richTextHostBundleIDs.contains(bundleIdentifier)
    }

    private func clipboardFallback(
        pid: pid_t?,
        frame: SelectionFrame?,
        fieldFrame: SelectionFrame?,
        anchorID: String?,
        fallbackPlainText: String? = nil,
        fallbackRoute: CaptureRoute = .clipboard
    ) async -> CapturedSelection {
        let (snapshot, initialChangeCount) = await MainActor.run {
            (PasteboardSnapshot.take(), NSPasteboard.general.changeCount)
        }
        await waitForModifiersToRelease(upTo: 0.25)
        if Task.isCancelled {
            await MainActor.run { snapshot.restore() }
            return .emptyDraft
        }
        let mute = OutputMute.engage()
        postCommandC()
        let start = Date()
        var didChange = false
        while !Task.isCancelled {
            let currentChangeCount = await MainActor.run { NSPasteboard.general.changeCount }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000.0)
            switch ClipboardPollPolicy.evaluateChangePoll(
                initialChangeCount: initialChangeCount,
                currentChangeCount: currentChangeCount,
                elapsedMs: elapsedMs
            ) {
            case .changedSettleAndRead:
                didChange = true
            case .timedOutReadNow:
                break
            case .keepPolling:
                try? await Task.sleep(for: .milliseconds(ClipboardPollPolicy.pollIntervalMs))
                continue
            }
            break
        }
        if Task.isCancelled {
            await MainActor.run { snapshot.restore() }
            OutputMute.restore(mute)
            return .emptyDraft
        }
        if didChange && ClipboardPollPolicy.settleAfterChangeMs > 0 {
            try? await Task.sleep(for: .milliseconds(ClipboardPollPolicy.settleAfterChangeMs))
        }
        let (copied, richResult) = await MainActor.run { () -> (String, (document: RichDocumentIR, context: RichAssetContext)?) in
            let plain = PasteboardSnapshot.currentPlainText()
            let rich = RichPasteboardCodec.decodeFromPasteboard()
            return (plain, rich)
        }
        await MainActor.run { snapshot.restore() }
        OutputMute.restore(mute)
        let identity = await names(for: pid)

        if let richResult, richResult.document.hasRichContent {
            RichAssetStore.shared.store(richResult.context)
            var selection = CapturePresentation.make(
                rawText: richResult.document.plainTextSummary,
                route: fallbackRoute,
                bundleIdentifier: identity.0,
                appName: identity.1,
                frame: frame,
                fieldFrame: fieldFrame,
                anchorID: anchorID
            )
            selection.richDocument = richResult.document
            selection.richAssetContextID = richResult.context.contextID
            return selection
        }

        let effectiveText = copied.isEmpty ? (fallbackPlainText ?? "") : copied
        return CapturePresentation.make(
            rawText: effectiveText,
            route: fallbackRoute,
            bundleIdentifier: identity.0,
            appName: identity.1,
            frame: frame,
            fieldFrame: fieldFrame,
            anchorID: anchorID
        )
    }

    private func waitForModifiersToRelease(upTo seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if Task.isCancelled { return }
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty { return }
            try? await Task.sleep(for: .milliseconds(ClipboardPollPolicy.modifierReleasePollIntervalMs))
        }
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
        var fieldFrame: SelectionFrame? = nil
        var pid: pid_t?
        /// Set when the focused element was registered as the capture anchor.
        var anchorID: String?
    }

    private static func read(
        targetPID: pid_t?,
        frontmostPID: pid_t?,
        processKeyHint: AXProcessKey?,
        capabilityCache: AXCapabilityCache
    ) -> AXOutcome {
        if IsSecureEventInputEnabled() {
            return AXOutcome(kind: .secure, text: "", frame: nil, pid: targetPID ?? frontmostPID, anchorID: nil)
        }
        func processKey(for pid: pid_t) -> AXProcessKey {
            if let processKeyHint, processKeyHint.pid == pid {
                return processKeyHint
            }
            return AXProcessKey(pid: pid)
        }

        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        let element: AXUIElement
        if let targetPID {
            let application = AXUIElementCreateApplication(targetPID)
            AXUIElementSetMessagingTimeout(application, 0.4)
            wakeIfNeeded(application, key: processKey(for: targetPID), cache: capabilityCache)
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
                wakeIfNeeded(application, key: processKey(for: frontmostPID), cache: capabilityCache)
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
        var activeElement = element
        if let resolvedPID {
            let application = AXUIElementCreateApplication(resolvedPID)
            AXUIElementSetMessagingTimeout(application, 0.4)
            if wakeIfNeeded(application, key: processKey(for: resolvedPID), cache: capabilityCache) {
                var wokenFocused: CFTypeRef?
                if AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &wokenFocused) == .success,
                   let wokenFocused {
                    activeElement = wokenFocused as! AXUIElement
                    AXUIElementSetMessagingTimeout(activeElement, 0.4)
                }
            }
        }

        // Read role & subrole once and reuse for security check, capability lookup, and anchor fingerprint.
        var activeRole = role(of: activeElement)
        var activeSubrole = subrole(of: activeElement)
        if activeRole == "AXSecureTextField" || activeSubrole == "AXSecureTextField" {
            return AXOutcome(kind: .secure, text: "", frame: nil, pid: resolvedPID, anchorID: nil)
        }
        var selected: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(activeElement, kAXSelectedTextAttribute as CFString, &selected)
        var text = status == .success ? (selected as? String ?? "") : ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let probed = probeEditableDescendant(from: activeElement, rootRole: activeRole) {
            activeElement = probed.element
            AXUIElementSetMessagingTimeout(activeElement, 0.4)
            activeRole = role(of: activeElement)
            activeSubrole = subrole(of: activeElement)
            if activeRole == "AXSecureTextField" || activeSubrole == "AXSecureTextField" {
                return AXOutcome(kind: .secure, text: "", frame: nil, pid: resolvedPID, anchorID: nil)
            }
            if !probed.selectedText.isEmpty {
                text = probed.selectedText
                status = .success
            } else {
                var probedSelected: CFTypeRef?
                status = AXUIElementCopyAttributeValue(activeElement, kAXSelectedTextAttribute as CFString, &probedSelected)
                text = status == .success ? (probedSelected as? String ?? "") : ""
            }
        }
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let resolvedKey = resolvedPID.map { processKey(for: $0) }
        var roleCaps = resolvedKey.map { capabilityCache.profile(for: $0).capabilities(forRole: activeRole) } ?? AXRoleCapabilities()

        // Read kAXSelectedTextRangeAttribute once and share across context snapshot and bounds probe.
        var sharedRangeRef: CFTypeRef?
        let sharedRangeStatus: AXError
        if roleCaps.selectedTextRange == .unsupported {
            sharedRangeStatus = .attributeUnsupported
        } else {
            sharedRangeStatus = AXUIElementCopyAttributeValue(
                activeElement,
                kAXSelectedTextRangeAttribute as CFString,
                &sharedRangeRef
            )
            if sharedRangeStatus == .attributeUnsupported {
                roleCaps.selectedTextRange = .unsupported
            } else if sharedRangeStatus == .success {
                roleCaps.selectedTextRange = .supported
            }
        }

        let contextSnapshot = selectionContext(
            of: activeElement,
            rangeStatus: sharedRangeStatus,
            rangeRef: sharedRangeRef,
            roleCaps: &roleCaps
        )
        let frames = boundsAndFieldFrame(
            of: activeElement,
            rangeStatus: sharedRangeStatus,
            rangeRef: sharedRangeRef,
            roleCaps: &roleCaps
        )
        roleCaps.recordDirectRead(hadText: !blank)
        if let resolvedKey {
            let finalRoleCaps = roleCaps
            capabilityCache.update(for: resolvedKey) { profile in
                if let normalized = AXProcessCapabilities.normalizeRole(activeRole) {
                    profile.byRole[normalized] = finalRoleCaps
                }
            }
        }
        let fingerprint = SoftAnchorFingerprint(
            pid: resolvedPID ?? 0,
            role: activeRole,
            subrole: activeSubrole,
            fieldFrame: frames.fieldFrame ?? frames.frame
        )
        // The anchor lets replacement check later that this is still the same element and selection.
        let anchorID = resolvedPID.map {
            CaptureAnchorStore.shared.register(
                pid: $0,
                element: activeElement,
                selectedText: blank ? "" : text,
                selectedRange: contextSnapshot.range,
                surroundingPrefix: contextSnapshot.prefix,
                surroundingSuffix: contextSnapshot.suffix,
                valueUTF16Length: contextSnapshot.valueUTF16Length,
                fingerprint: fingerprint
            )
        }
        if blank {
            return AXOutcome(
                kind: .empty,
                text: "",
                frame: frames.frame,
                fieldFrame: frames.fieldFrame,
                pid: resolvedPID,
                anchorID: anchorID
            )
        }
        return AXOutcome(
            kind: .text,
            text: text,
            frame: frames.frame,
            fieldFrame: frames.fieldFrame,
            pid: resolvedPID,
            anchorID: anchorID
        )
    }

    @discardableResult
    private static func wakeIfNeeded(
        _ application: AXUIElement,
        key: AXProcessKey,
        cache: AXCapabilityCache
    ) -> Bool {
        if cache.profile(for: key).shouldSkipManualWake {
            return false
        }
        let status = AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let supported = status != .attributeUnsupported
        cache.update(for: key) { profile in
            profile.recordManualWakeResult(supported: supported)
        }
        guard supported else { return false }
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
            if !axChildren(application).isEmpty { return true }
            Thread.sleep(forTimeInterval: 0.015)
        }
        return true
    }

    private static func probeEditableDescendant(
        from root: AXUIElement,
        rootRole: String?
    ) -> (element: AXUIElement, selectedText: String)? {
        let containerRoles: Set<String> = ["AXWebArea", "AXGroup", "AXScrollArea"]
        guard let rootRole, containerRoles.contains(rootRole) else {
            return nil
        }
        let maxDepth = 4
        let maxChildrenPerLevel = 24
        let maxVisitedNodes = 40
        var visited = 0
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var head = 0

        while head < queue.count, visited < maxVisitedNodes {
            let current = queue[head]
            head += 1
            if current.depth > 0 {
                AXUIElementSetMessagingTimeout(current.element, 0.4)
                let nodeRole = role(of: current.element)
                let nodeSubrole = subrole(of: current.element)
                if nodeRole == "AXSecureTextField" || nodeSubrole == "AXSecureTextField" {
                    continue
                }
                var selectedRef: CFTypeRef?
                let selectedStatus = AXUIElementCopyAttributeValue(
                    current.element,
                    kAXSelectedTextAttribute as CFString,
                    &selectedRef
                )
                if selectedStatus == .cannotComplete {
                    return nil
                }
                let selectedText = selectedStatus == .success ? (selectedRef as? String ?? "") : ""
                if !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return (current.element, selectedText)
                }
                if nodeRole == "AXTextArea" || nodeRole == "AXTextField" {
                    return (current.element, "")
                }
            }
            guard current.depth < maxDepth else { continue }
            let children = axChildren(current.element).prefix(maxChildrenPerLevel)
            for child in children {
                visited += 1
                if visited > maxVisitedNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
        return nil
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

    private static func selectionContext(
        of element: AXUIElement,
        rangeStatus: AXError,
        rangeRef: CFTypeRef?,
        roleCaps: inout AXRoleCapabilities
    ) -> (range: CFRange?, prefix: String?, suffix: String?, valueUTF16Length: Int?) {
        var lengthRef: CFTypeRef?
        let valueUTF16Length: Int?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &lengthRef) == .success,
           let number = lengthRef as? NSNumber {
            valueUTF16Length = number.intValue
        } else {
            valueUTF16Length = nil
        }

        guard rangeStatus == .success,
              let rangeRef,
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else {
            return (nil, nil, nil, valueUTF16Length)
        }
        let axRange = rangeRef as! AXValue
        guard AXValueGetType(axRange) == .cfRange else {
            return (nil, nil, nil, valueUTF16Length)
        }
        var selection = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axRange, .cfRange, &selection), selection.location >= 0, selection.length >= 0 else {
            return (nil, nil, nil, valueUTF16Length)
        }

        guard AXCapabilityPolicy.shouldAttemptStringForRange(roleCapabilities: roleCaps) else {
            return (selection, nil, nil, valueUTF16Length)
        }

        let contextWindow = 16
        let prefixLength = min(contextWindow, selection.location)
        let prefix = prefixLength > 0
            ? stringForRange(of: element, location: selection.location - prefixLength, length: prefixLength, roleCaps: &roleCaps)
            : nil

        let suffixStart = selection.location + selection.length
        let suffixLength: Int
        if let valueUTF16Length {
            suffixLength = max(0, min(contextWindow, valueUTF16Length - suffixStart))
        } else {
            suffixLength = contextWindow
        }
        let suffix = (suffixLength > 0 && AXCapabilityPolicy.shouldAttemptStringForRange(roleCapabilities: roleCaps))
            ? stringForRange(of: element, location: suffixStart, length: suffixLength, roleCaps: &roleCaps)
            : nil

        return (selection, prefix, suffix, valueUTF16Length)
    }

    private static func stringForRange(
        of element: AXUIElement,
        location: Int,
        length: Int,
        roleCaps: inout AXRoleCapabilities
    ) -> String? {
        guard location >= 0, length > 0 else { return nil }
        var probe = CFRange(location: location, length: length)
        guard let probeValue = AXValueCreate(.cfRange, &probe) else { return nil }
        var textRef: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            probeValue,
            &textRef
        )
        if status == .attributeUnsupported || status == .parameterizedAttributeUnsupported {
            roleCaps.stringForRange = .unsupported
            return nil
        }
        guard status == .success else { return nil }
        roleCaps.stringForRange = .supported
        return textRef as? String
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

    /// Reads selection bounds first (reusing the already-fetched `selectedTextRange`). If selection bounds succeed, `fieldFrame` stays `nil`.
    /// If selection bounds time out (`.cannotComplete`), both stay `nil` and no second read is issued.
    /// Only when selection bounds are missing without timeout do we read the focused element's frame once.
    private static func boundsAndFieldFrame(
        of element: AXUIElement,
        rangeStatus: AXError,
        rangeRef: CFTypeRef?,
        roleCaps: inout AXRoleCapabilities
    ) -> (frame: SelectionFrame?, fieldFrame: SelectionFrame?) {
        if rangeStatus == .cannotComplete {
            return (nil, nil)
        }
        if rangeStatus == .success, let rangeRef,
           AXCapabilityPolicy.shouldAttemptBoundsForRange(roleCapabilities: roleCaps) {
            var value: CFTypeRef?
            let boundsStatus = AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXBoundsForRangeParameterizedAttribute as CFString,
                rangeRef,
                &value
            )
            if boundsStatus == .cannotComplete {
                return (nil, nil)
            }
            if boundsStatus == .attributeUnsupported || boundsStatus == .parameterizedAttributeUnsupported {
                roleCaps.boundsForRange = .unsupported
            } else if boundsStatus == .success, let value, let rect = cgRect(from: value),
               isUsableSelectionRect(rect) {
                roleCaps.boundsForRange = .supported
                return (
                    SelectionFrame(
                        x: rect.origin.x,
                        y: rect.origin.y,
                        width: rect.size.width,
                        height: rect.size.height
                    ),
                    nil
                )
            }
        }

        // WebKit / Chromium / Electron apps often expose selection bounds via TextMarkerRange instead of NSRange.
        if AXCapabilityPolicy.shouldAttemptTextMarkerBounds(roleCapabilities: roleCaps) {
            var markerRange: CFTypeRef?
            let markerStatus = AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &markerRange)
            if markerStatus == .cannotComplete {
                return (nil, nil)
            }
            if markerStatus == .attributeUnsupported {
                roleCaps.textMarkerRange = .unsupported
            } else if markerStatus == .success, let markerRange {
                var markerBounds: CFTypeRef?
                let markerBoundsStatus = AXUIElementCopyParameterizedAttributeValue(
                    element,
                    "AXBoundsForTextMarkerRange" as CFString,
                    markerRange,
                    &markerBounds
                )
                if markerBoundsStatus == .cannotComplete {
                    return (nil, nil)
                }
                if markerBoundsStatus == .attributeUnsupported || markerBoundsStatus == .parameterizedAttributeUnsupported {
                    roleCaps.textMarkerRange = .unsupported
                } else if markerBoundsStatus == .success, let markerBounds, let rect = cgRect(from: markerBounds),
                   isUsableSelectionRect(rect) {
                    roleCaps.textMarkerRange = .supported
                    return (
                        SelectionFrame(
                            x: rect.origin.x,
                            y: rect.origin.y,
                            width: rect.size.width,
                            height: rect.size.height
                        ),
                        nil
                    )
                }
            }
        }

        return (nil, elementFrame(of: element))
    }

    /// Rejects all-zero placeholder rects `(0, 0, 0, 0)` that Electron/WebKit often return
    /// when `AXBoundsForRange` is unsupported, while still allowing valid zero-height caret rects.
    private static func isUsableSelectionRect(_ rect: CGRect) -> Bool {
        !(rect.origin.x == 0 && rect.origin.y == 0 && rect.size.width == 0 && rect.size.height == 0)
    }

    /// Rejects full-window / document-sized containers (e.g. an entire `AXWebArea` or `AXWindow`)
    /// so we don't anchor above the top of the whole window and flip to the bottom of the screen.
    private static func isUsableFieldRect(_ rect: CGRect) -> Bool {
        isUsableSelectionRect(rect) && (rect.width > 0 || rect.height > 0) && rect.height <= 320
    }

    private static func elementFrame(of element: AXUIElement) -> SelectionFrame? {
        if let direct = directElementFrame(of: element) {
            return direct
        }
        // If an inner text node has no frame, check its immediate parent once (with 0.4s timeout).
        var parentRef: CFTypeRef?
        let parentStatus = AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parentRef)
        guard parentStatus == .success, let parentRef,
              CFGetTypeID(parentRef) == AXUIElementGetTypeID()
        else { return nil }
        let parent = parentRef as! AXUIElement
        AXUIElementSetMessagingTimeout(parent, 0.4)
        return directElementFrame(of: parent)
    }

    private static func directElementFrame(of element: AXUIElement) -> SelectionFrame? {
        var frameValue: CFTypeRef?
        let frameStatus = AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &frameValue)
        if frameStatus == .cannotComplete {
            return nil
        }
        if frameStatus == .success, let frameValue, let rect = cgRect(from: frameValue),
           isUsableFieldRect(rect) {
            return SelectionFrame(
                x: rect.origin.x,
                y: rect.origin.y,
                width: rect.size.width,
                height: rect.size.height
            )
        }
        var posValue: CFTypeRef?
        let posStatus = AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posValue)
        guard posStatus == .success, let posValue else { return nil }
        let axPos = posValue as! AXValue
        guard AXValueGetType(axPos) == .cgPoint else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axPos, .cgPoint, &point) else { return nil }

        var sizeValue: CFTypeRef?
        let sizeStatus = AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue)
        guard sizeStatus == .success, let sizeValue else { return nil }
        let axSize = sizeValue as! AXValue
        guard AXValueGetType(axSize) == .cgSize else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(axSize, .cgSize, &size) else { return nil }
        let rect = CGRect(origin: point, size: size)
        guard isUsableFieldRect(rect) else { return nil }
        return SelectionFrame(x: point.x, y: point.y, width: size.width, height: size.height)
    }

    private static func cgRect(from value: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgRect else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
        return rect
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
