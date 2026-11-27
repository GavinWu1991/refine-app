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

    private struct Request: Sendable {
        var text: String
        var original: String
        var anchorID: String?
        var bundleIdentifier: String?
        var strategy: ReplacementStrategy
    }

    /// Result of the AX section. `notAccepted` means AX did not take the write, so paste may run.
    private enum AXSection: Sendable {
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
        let deadline = Date().addingTimeInterval(0.3)
        while Date() < deadline {
            if cancelFlag.isCancelled || Task.isCancelled { return .timedOut }
            if await MainActor.run(body: isFrontmost) { return nil }
            do {
                try await Task.sleep(for: .milliseconds(30))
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

        return confirm(element: element, written: request.text, original: request.original)
    }

    private enum Preflight {
        case element(AXUIElement)
        case failed(ReplacementFailure)
    }

    private static func preflight(anchor: CaptureAnchorStore.Anchor, original: String) -> Preflight {
        if IsSecureEventInputEnabled() {
            return .failed(.secureField)
        }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        var focused: CFTypeRef?
        let focusedStatus = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        switch focusedStatus {
        case .success:
            break
        case .cannotComplete:
            return .failed(.timedOut)
        case .apiDisabled:
            return .failed(.accessibilityDenied)
        default:
            return .failed(.selectionChanged)
        }
        guard let focused else { return .failed(.selectionChanged) }
        let element = focused as! AXUIElement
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
        guard CFEqual(element, anchor.element) else {
            return .failed(.selectionChanged)
        }

        let selectedResult = stringAttribute(kAXSelectedTextAttribute, of: element)
        if selectedResult.status == .cannotComplete {
            return .failed(.timedOut)
        }
        if selectedResult.status == .success, let current = selectedResult.value {
            if !current.isEmpty {
                guard normalized(current) == normalized(original) else { return .failed(.selectionChanged) }
            } else if !anchor.selectedText.isEmpty {
                // AX returned the selection text at capture time, so an empty string now means the user
                // deselected or moved the caret.
                return .failed(.selectionChanged)
            } else if Date().timeIntervalSince(anchor.capturedAt) > unreadableSelectionMaxAge {
                return .failed(.selectionChanged)
            }
        } else if Date().timeIntervalSince(anchor.capturedAt) > unreadableSelectionMaxAge {
            return .failed(.selectionChanged)
        }
        return .element(element)
    }

    /// Reads the selection back after an accepted AX write and decides whether it landed.
    private static func confirm(element: AXUIElement, written: String, original: String) -> AXSection {
        let result = stringAttribute(kAXSelectedTextAttribute, of: element)
        guard result.status == .success, let readBack = result.value else { return .unconfirmed }
        if normalized(readBack) == normalized(written) {
            return .replaced
        }
        if normalized(readBack) == normalized(original) {
            // AX accepted the call but changed nothing. Safe to paste: the selection is untouched.
            return .notAccepted
        }
        if readBack.isEmpty, let value = stringAttribute(kAXValueAttribute, of: element).value,
           normalized(value).contains(normalized(written)) {
            // Selection collapsed after the write, and the field now contains the new text.
            return .replaced
        }
        return .unconfirmed
    }

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func stringAttribute(_ attribute: String, of element: AXUIElement) -> (status: AXError, value: String?) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return (status, nil) }
        return (status, value as? String)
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
