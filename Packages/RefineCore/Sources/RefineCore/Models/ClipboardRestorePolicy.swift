import Foundation

/// Decides whether the clipboard may be restored after a paste.
///
/// Restore only when nothing else wrote to the pasteboard while the paste was in flight. Otherwise the
/// user's newer copy would be overwritten.
public enum ClipboardRestorePolicy {
    public static func shouldRestore(expectedChangeCount: Int, currentChangeCount: Int) -> Bool {
        expectedChangeCount == currentChangeCount
    }
}
