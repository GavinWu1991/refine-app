import Foundation

/// Pure timing and polling constants for clipboard-fallback capture, writeback settle, and app activation.
public enum ClipboardPollPolicy {
    /// Polling step while waiting for `NSPasteboard.changeCount` to change after `Cmd+C`.
    public static let pollIntervalMs: Int = 8
    /// Brief settle buffer after `changeCount` increments so multi-MIME rich editors finish writing formats.
    public static let settleAfterChangeMs: Int = 10
    /// Upper bound for waiting on `changeCount` before performing a final read and restoring the snapshot.
    public static let maxWaitMs: Int = 180

    /// Polling interval while waiting for held modifier keys to release before posting synthetic shortcuts.
    public static let modifierReleasePollIntervalMs: Int = 10

    /// Post-`Cmd+V` settle wait for native (non-Chromium) apps before restoring original clipboard.
    public static let nativePasteSettleMs: Int = 150
    /// Post-`Cmd+V` settle wait for Chromium / Electron family apps before restoring original clipboard.
    public static let chromiumPasteSettleMs: Int = 280

    /// High-responsiveness frontmost activation polling window (first 60 ms).
    public static let bringToFrontFastWindowMs: Int = 60
    public static let bringToFrontFastPollMs: Int = 10
    public static let bringToFrontSlowPollMs: Int = 25
    public static let bringToFrontMaxWaitMs: Int = 300

    public enum PollDecision: Sendable, Equatable {
        case keepPolling
        case changedSettleAndRead
        case timedOutReadNow
    }

    /// Evaluates one poll step for clipboard fallback change detection.
    public static func evaluateChangePoll(
        initialChangeCount: Int,
        currentChangeCount: Int,
        elapsedMs: Int
    ) -> PollDecision {
        if currentChangeCount != initialChangeCount {
            return .changedSettleAndRead
        }
        if elapsedMs >= maxWaitMs {
            return .timedOutReadNow
        }
        return .keepPolling
    }

    /// Returns the next polling interval for `bringToFront` based on elapsed milliseconds.
    public static func bringToFrontPollIntervalMs(elapsedMs: Int) -> Int {
        elapsedMs < bringToFrontFastWindowMs ? bringToFrontFastPollMs : bringToFrontSlowPollMs
    }

    /// Returns the paste settle duration in milliseconds for the target app family.
    public static func pasteSettleMs(chromiumFamily: Bool) -> Int {
        chromiumFamily ? chromiumPasteSettleMs : nativePasteSettleMs
    }
}
