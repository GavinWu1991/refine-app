import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import RefineCore

/// Writes a polished text back into the app it was captured from.
///
/// Order: preflight (is the same element and selection still there?), then either an AX write with
/// read-back, or a clipboard paste. AX calls run on a dedicated background serial queue with 0.4 s
/// messaging timeouts. The whole call is capped at `budget`; once the cap passes or the caller
/// cancels, the call returns immediately and no new write step starts.
public struct TextReplacementService: TextReplacing, Sendable {
    /// Upper bound for one replacement (FR-036).
    public static let budget: Duration = .seconds(2)

    /// A captured selection older than this cannot be trusted when its text cannot be re-read.
    static let unreadableSelectionMaxAge: TimeInterval = 300

    /// Dedicated serial background queue for all AX replacement calls.
    private static let axQueue = DispatchQueue(label: "com.refine.mac.ax.replacement", qos: .userInitiated)

    public init() {}

    public func replaceSelection(
        text: String,
        original: String,
        anchorID: String?,
        bundleIdentifier: String?,
        route: CaptureRoute
    ) async -> ReplacementOutcome {
        let request = Request(
            text: text,
            original: original,
            anchorID: anchorID,
            bundleIdentifier: bundleIdentifier,
            strategy: ReplacementPlan.strategy(bundleID: bundleIdentifier, route: route)
        )
        let cancelFlag = CancelFlag()
        let oneShot = OneShotOutcome()

        let workTask = Task {
            let result = await Self.perform(request, cancelFlag: cancelFlag)
            oneShot.resolve(with: result)
        }
        let timerTask = Task {
            do {
                try await Task.sleep(for: Self.budget)
                cancelFlag.cancel()
                workTask.cancel()
                oneShot.resolve(with: .failed(.timedOut))
            } catch {
                // Cancelled because replacement finished in time or the caller cancelled.
            }
        }

        return await withTaskCancellationHandler {
            let outcome = await withCheckedContinuation { continuation in
                oneShot.attach(continuation)
            }
            timerTask.cancel()
            return outcome
        } onCancel: {
            cancelFlag.cancel()
            workTask.cancel()
            timerTask.cancel()
            oneShot.resolve(with: .failed(.timedOut))
        }
    }

    public func replaceRichSelection(
        payload: RichPasteboardPayload,
        originalPlainText: String,
        anchorID: String?,
        bundleIdentifier: String?,
        route: CaptureRoute
    ) async -> RichReplacementOutcome {
        let cancelFlag = CancelFlag()
        guard AccessibilityPermission.isTrusted() else {
            await MainActor.run { PasteboardGuard.copyRichToClipboard(payload: payload) }
            return .fallbackCopied
        }
        guard let anchorID, let anchor = CaptureAnchorStore.shared.anchor(id: anchorID) else {
            await MainActor.run { PasteboardGuard.copyRichToClipboard(payload: payload) }
            return .fallbackCopied
        }

        if await Self.bringToFront(pid: anchor.pid, cancelFlag: cancelFlag) != nil {
            await MainActor.run { PasteboardGuard.copyRichToClipboard(payload: payload) }
            return .fallbackCopied
        }

        let isPlainControl = await Self.runOnAXQueue {
            Self.isPlainTextOnlyControl(element: anchor.element, bundleIdentifier: bundleIdentifier)
        }
        if isPlainControl {
            await MainActor.run { PasteboardGuard.copyRichToClipboard(payload: payload) }
            return .fallbackCopied
        }

        let outcome = await PasteboardGuard.pasteRich(
            payload: payload,
            chromiumFamily: ReplacementPlan.isChromiumFamily(bundleID: bundleIdentifier)
        )
        switch outcome {
        case .pasted:
            return .replaced(method: .paste)
        case .cancelled:
            return .failed(.timedOut)
        case .secureInput, .failed:
            await MainActor.run { PasteboardGuard.copyRichToClipboard(payload: payload) }
            return .fallbackCopied
        }
    }

    private static let plainTextHostBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "dev.zed.Zed",
        "com.sublimetext.4",
    ]

    private static func isPlainTextOnlyControl(element: AXUIElement, bundleIdentifier: String?) -> Bool {
        if let bundleIdentifier, plainTextHostBundleIDs.contains(bundleIdentifier) {
            return true
        }
        AXUIElementSetMessagingTimeout(element, 0.4)
        let role = stringAttribute(kAXRoleAttribute, of: element).value
        if role == (kAXTextFieldRole as String) {
            return true
        }
        return false
    }

    private struct Request: Sendable {
        var text: String
        var original: String
        var anchorID: String?
        var bundleIdentifier: String?
        var strategy: ReplacementStrategy
    }

    /// Result of the AX section. `notAccepted` means AX did not take the write, so paste may run.
    private enum AXSection: Sendable, Equatable {
        case replaced
        case unconfirmed
        case notAccepted
        case failed(ReplacementFailure)
    }

    private static func perform(_ request: Request, cancelFlag: CancelFlag) async -> ReplacementOutcome {
        guard !cancelFlag.isCancelled, !Task.isCancelled else { return .failed(.timedOut) }
        guard AccessibilityPermission.isTrusted() else { return .failed(.accessibilityDenied) }
        guard let anchorID = request.anchorID,
              let anchor = CaptureAnchorStore.shared.anchor(id: anchorID)
        else { return .failed(.anchorMissing) }

        if let failure = await bringToFront(pid: anchor.pid, cancelFlag: cancelFlag) {
            return .failed(failure)
        }
        guard !cancelFlag.isCancelled, !Task.isCancelled else { return .failed(.timedOut) }

        let section = await runOnAXQueue {
            axSection(anchor: anchor, request: request, cancelFlag: cancelFlag)
        }

        switch section {
        case .replaced:
            return .replaced(method: .accessibility)
        case .unconfirmed:
            return .unconfirmed
        case .failed(let failure):
            return .failed(failure)
        case .notAccepted:
            break
        }

        guard !cancelFlag.isCancelled, !Task.isCancelled else { return .failed(.timedOut) }
        let pasteOutcome = await PasteboardGuard.paste(
            text: request.text,
            chromiumFamily: ReplacementPlan.isChromiumFamily(bundleID: request.bundleIdentifier)
        )
        switch pasteOutcome {
        case .pasted:
            return .replaced(method: .paste)
        case .secureInput:
            return .failed(.secureField)
        case .cancelled:
            return .failed(.timedOut)
        case .failed:
            return .failed(.pasteFailed)
        }
    }

    private static func runOnAXQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            axQueue.async {
                continuation.resume(returning: work())
            }
        }
    }

    /// Activates the source app if needed and waits at most 0.3 s for it to come forward.
    private static func bringToFront(pid: pid_t, cancelFlag: CancelFlag) async -> ReplacementFailure? {
        let alive = await MainActor.run { () -> Bool in
            guard let application = NSRunningApplication(processIdentifier: pid) else { return false }
            return !application.isTerminated
        }
        guard alive else { return .appUnavailable }

        let isFrontmost: @MainActor @Sendable () -> Bool = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        if await MainActor.run(body: isFrontmost) { return nil }

        await MainActor.run {
            _ = NSRunningApplication(processIdentifier: pid)?.activate()
        }
        let start = Date()
        let maxWait = Double(ClipboardPollPolicy.bringToFrontMaxWaitMs) / 1000.0
        let deadline = start.addingTimeInterval(maxWait)
        while Date() < deadline {
            if cancelFlag.isCancelled || Task.isCancelled { return .timedOut }
            if await MainActor.run(body: isFrontmost) { return nil }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000.0)
            let intervalMs = ClipboardPollPolicy.bringToFrontPollIntervalMs(elapsedMs: elapsedMs)
            do {
                try await Task.sleep(for: .milliseconds(intervalMs))
            } catch {
                return .timedOut
            }
        }
        return .appUnavailable
    }

    /// Runs on `axQueue`. Preflight, then one AX write and a read-back check.
    private static func axSection(
        anchor: CaptureAnchorStore.Anchor,
        request: Request,
        cancelFlag: CancelFlag
    ) -> AXSection {
        guard !cancelFlag.isCancelled else { return .failed(.timedOut) }
        let element: AXUIElement
        switch preflight(anchor: anchor, original: request.original) {
        case .element(let resolved):
            element = resolved
        case .unconfirmed:
            return .unconfirmed
        case .failed(let failure):
            return .failed(failure)
        }

        // Clipboard-first apps: skip the AX write entirely.
        guard request.strategy == .axThenPaste else { return .notAccepted }
        guard !cancelFlag.isCancelled else { return .failed(.timedOut) }

        let status = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            request.text as CFString
        )
        guard status == .success else { return .notAccepted }

        let firstCheck = confirm(element: element, written: request.text, original: request.original)
        if firstCheck != .unconfirmed || cancelFlag.isCancelled {
            return firstCheck
        }
        // Some apps apply `kAXSelectedTextAttribute` on the next run-loop tick. Wait briefly and re-verify once.
        Thread.sleep(forTimeInterval: 0.04)
        guard !cancelFlag.isCancelled else { return .failed(.timedOut) }
        return confirm(element: element, written: request.text, original: request.original)
    }

    private enum Preflight {
        case element(AXUIElement)
        case unconfirmed
        case failed(ReplacementFailure)
    }

    private static func preflight(anchor: CaptureAnchorStore.Anchor, original: String) -> Preflight {
        if IsSecureEventInputEnabled() {
            return .failed(.secureField)
        }
        let element: AXUIElement
        switch resolveFocusedElement(for: anchor.pid) {
        case .element(let resolved):
            element = resolved
        case .unconfirmed:
            return .unconfirmed
        case .failed(let failure):
            return .failed(failure)
        }
        AXUIElementSetMessagingTimeout(element, 0.4)

        let roleResult = stringAttribute(kAXRoleAttribute, of: element)
        if roleResult.status == .cannotComplete {
            return .failed(.timedOut)
        }
        if roleResult.value == "AXSecureTextField" {
            return .failed(.secureField)
        }
        let subroleResult = stringAttribute(kAXSubroleAttribute, of: element)
        if subroleResult.status == .cannotComplete {
            return .failed(.timedOut)
        }
        if subroleResult.value == "AXSecureTextField" {
            return .failed(.secureField)
        }
        let isElementEqual = CFEqual(element, anchor.element)
        let selectedResult = stringAttribute(kAXSelectedTextAttribute, of: element)
        if selectedResult.status == .cannotComplete {
            return .failed(.timedOut)
        }
        let currentSelectedText = selectedResult.status == .success ? (selectedResult.value ?? "") : ""
        if !currentSelectedText.isEmpty, normalized(currentSelectedText) != normalized(original) {
            return .unconfirmed
        }

        let currentRange = selectedRange(of: element)
        let currentLength = characterCount(of: element)
        let contextWindow = 16
        let currentPrefix: String?
        let currentSuffix: String?
        if let currentRange {
            let prefixLen = min(contextWindow, currentRange.location)
            currentPrefix = prefixLen > 0
                ? stringForRange(of: element, location: currentRange.location - prefixLen, length: prefixLen)
                : nil
            let suffixStart = currentRange.location + currentRange.length
            let suffixLen = currentLength.map { max(0, min(contextWindow, $0 - suffixStart)) } ?? contextWindow
            currentSuffix = suffixLen > 0
                ? stringForRange(of: element, location: suffixStart, length: suffixLen)
                : nil
        } else {
            currentPrefix = nil
            currentSuffix = nil
        }

        let currentSnapshot = SelectionAnchorSnapshot(
            selectedText: currentSelectedText,
            selectedRangeLocation: currentRange?.location,
            selectedRangeLength: currentRange?.length,
            surroundingPrefix: currentPrefix,
            surroundingSuffix: currentSuffix,
            valueUTF16Length: currentLength
        )

        if !isElementEqual {
            let candidateFingerprint = SoftAnchorFingerprint(
                pid: anchor.pid,
                bundleIdentifier: anchor.fingerprint.bundleIdentifier,
                role: roleResult.value,
                subrole: subroleResult.value,
                fieldFrame: elementFrame(of: element)
            )
            let reconcile = SoftAnchorReconciler.evaluate(
                anchor: anchor.fingerprint,
                candidate: candidateFingerprint,
                isElementEqual: false,
                anchorSnapshot: anchor.snapshot,
                currentSnapshot: currentSnapshot,
                currentSelectedTextReadable: selectedResult.status == .success && selectedResult.value != nil
            )
            switch reconcile {
            case .exact, .softMatched:
                break
            case .rejected(.secureInputActive):
                return .failed(.secureField)
            case .rejected(.timedOut):
                return .failed(.timedOut)
            case .rejected(.anchorNotFound), .rejected(.selectionDrifted):
                return .unconfirmed
            }
        }

        let decision = SelectionDriftDetector.detect(
            captured: anchor.snapshot,
            current: currentSnapshot,
            currentSelectedTextReadable: selectedResult.status == .success && selectedResult.value != nil
        )
        switch decision {
        case .drifted:
            return .unconfirmed
        case .indeterminate:
            if Date().timeIntervalSince(anchor.capturedAt) > unreadableSelectionMaxAge {
                return .unconfirmed
            }
        case .unchanged:
            break
        }

        return .element(element)
    }

    /// Resolves the focused element for `targetPID`. If the system-wide focused element is our own
    /// floating panel (or missing without timing out), queries the target application directly.
    private static func resolveFocusedElement(for targetPID: pid_t) -> Preflight {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        var focused: CFTypeRef?
        let focusedStatus = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        if focusedStatus == .cannotComplete {
            return .failed(.timedOut)
        }
        if focusedStatus == .apiDisabled {
            return .failed(.accessibilityDenied)
        }
        if focusedStatus == .success, let focused {
            let candidate = focused as! AXUIElement
            var candidatePID: pid_t = 0
            if AXUIElementGetPid(candidate, &candidatePID) == .success, candidatePID == targetPID {
                return .element(candidate)
            }
        }

        let app = AXUIElementCreateApplication(targetPID)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var appFocused: CFTypeRef?
        let appStatus = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &appFocused)
        switch appStatus {
        case .success:
            if let appFocused {
                return .element(appFocused as! AXUIElement)
            }
            return .failed(.selectionChanged)
        case .cannotComplete:
            return .failed(.timedOut)
        case .apiDisabled:
            return .failed(.accessibilityDenied)
        default:
            return .failed(.selectionChanged)
        }
    }

    /// Reads the selection back after an accepted AX write and decides whether it landed.
    private static func confirm(element: AXUIElement, written: String, original: String) -> AXSection {
        let normalizedWritten = normalized(written)
        let normalizedOriginal = normalized(original)

        let result = stringAttribute(kAXSelectedTextAttribute, of: element)
        if result.status == .cannotComplete {
            return .unconfirmed
        }
        if result.status == .success, let readBack = result.value, !readBack.isEmpty {
            let normalizedReadBack = normalized(readBack)
            if normalizedReadBack == normalizedWritten {
                return .replaced
            }
            if normalizedReadBack == normalizedOriginal {
                // AX accepted the call but changed nothing. Safe to paste: the selection is untouched.
                return .notAccepted
            }
            return .unconfirmed
        }

        // Selection collapsed (empty string or `.noValue`). Check the text right before the caret first,
        // which works even in rich text or WebKit views where `kAXValueAttribute` is unsupported.
        if let preceding = textBeforeCaret(of: element, utf16Length: written.utf16.count),
           normalized(preceding) == normalizedWritten {
            return .replaced
        }

        let valueResult = stringAttribute(kAXValueAttribute, of: element)
        if valueResult.status == .success, let value = valueResult.value {
            let normalizedValue = normalized(value)
            if normalizedValue.contains(normalizedWritten) {
                return .replaced
            }
        }
        return .unconfirmed
    }

    /// Reads `utf16Length` characters immediately before the collapsed caret via `kAXStringForRangeParameterizedAttribute`.
    private static func textBeforeCaret(of element: AXUIElement, utf16Length: Int) -> String? {
        guard utf16Length > 0 else { return nil }
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef,
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        let axRange = rangeRef as! AXValue
        guard AXValueGetType(axRange) == .cfRange else { return nil }
        var selection = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axRange, .cfRange, &selection) else { return nil }
        let start = selection.location - utf16Length
        guard start >= 0 else { return nil }
        var probe = CFRange(location: start, length: utf16Length)
        guard let probeValue = AXValueCreate(.cfRange, &probe) else { return nil }
        var textRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            probeValue,
            &textRef
        ) == .success else { return nil }
        return textRef as? String
    }

    private static func selectedRange(of element: AXUIElement) -> CFRange? {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef,
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        let axRange = rangeRef as! AXValue
        guard AXValueGetType(axRange) == .cfRange else { return nil }
        var selection = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axRange, .cfRange, &selection), selection.location >= 0, selection.length >= 0 else {
            return nil
        }
        return selection
    }

    private static func characterCount(of element: AXUIElement) -> Int? {
        var lengthRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &lengthRef) == .success,
              let number = lengthRef as? NSNumber
        else { return nil }
        return number.intValue
    }

    private static func stringForRange(of element: AXUIElement, location: Int, length: Int) -> String? {
        guard location >= 0, length > 0 else { return nil }
        var probe = CFRange(location: location, length: length)
        guard let probeValue = AXValueCreate(.cfRange, &probe) else { return nil }
        var textRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            probeValue,
            &textRef
        ) == .success else { return nil }
        return textRef as? String
    }

    private static func normalized(_ text: String) -> String {
        TextBoundaryNormalizer.normalizeForReadback(text)
    }

    private static func stringAttribute(_ attribute: String, of element: AXUIElement) -> (status: AXError, value: String?) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return (status, nil) }
        return (status, value as? String)
    }

    private static func elementFrame(of element: AXUIElement) -> SelectionFrame? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0
        else { return nil }
        return SelectionFrame(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }
}

private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }
}

private final class OneShotOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ReplacementOutcome, Never>?
    private var pending: ReplacementOutcome?
    private var resolved = false

    func attach(_ continuation: CheckedContinuation<ReplacementOutcome, Never>) {
        lock.lock()
        if let pending {
            self.pending = nil
            lock.unlock()
            continuation.resume(returning: pending)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func resolve(with outcome: ReplacementOutcome) {
        lock.lock()
        guard !resolved else {
            lock.unlock()
            return
        }
        resolved = true
        if let target = continuation {
            continuation = nil
            lock.unlock()
            target.resume(returning: outcome)
        } else {
            pending = outcome
            lock.unlock()
        }
    }
}
