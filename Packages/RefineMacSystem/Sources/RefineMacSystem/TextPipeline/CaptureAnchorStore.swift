import ApplicationServices
import Foundation
import RefineCore

/// The focused element and selected text from the most recent capture.
///
/// Keeps only one anchor: a newer capture replaces it. AX types stay inside this module; callers
/// only see the string `id`.
public final class CaptureAnchorStore: @unchecked Sendable {
    public static let shared = CaptureAnchorStore()

    /// `AXUIElement` is only used on background tasks; the anchor is never touched on two threads at once.
    /// `selectedText` is non-empty when `kAXSelectedTextAttribute` returned text at capture time, and
    /// empty when capture had to fall back to the clipboard (so preflight can distinguish a cleared
    /// selection from an app whose AX text attribute is always blank).
    struct Anchor: @unchecked Sendable {
        let id: String
        let pid: pid_t
        let capturedAt: Date
        let element: AXUIElement
        let selectedText: String
        let selectedRange: CFRange?
        let surroundingPrefix: String?
        let surroundingSuffix: String?
        let valueUTF16Length: Int?
        let fingerprint: SoftAnchorFingerprint

        var snapshot: SelectionAnchorSnapshot {
            SelectionAnchorSnapshot(
                selectedText: selectedText,
                selectedRangeLocation: selectedRange?.location,
                selectedRangeLength: selectedRange?.length,
                surroundingPrefix: surroundingPrefix,
                surroundingSuffix: surroundingSuffix,
                valueUTF16Length: valueUTF16Length
            )
        }
    }

    private let lock = NSLock()
    private var current: Anchor?

    private init() {}

    /// Stores a new anchor, replacing any previous one, and returns its id.
    func register(
        pid: pid_t,
        element: AXUIElement,
        selectedText: String,
        selectedRange: CFRange? = nil,
        surroundingPrefix: String? = nil,
        surroundingSuffix: String? = nil,
        valueUTF16Length: Int? = nil,
        fingerprint: SoftAnchorFingerprint? = nil
    ) -> String {
        let id = UUID().uuidString.lowercased()
        lock.lock()
        defer { lock.unlock() }
        current = Anchor(
            id: id,
            pid: pid,
            capturedAt: Date(),
            element: element,
            selectedText: selectedText,
            selectedRange: selectedRange,
            surroundingPrefix: surroundingPrefix,
            surroundingSuffix: surroundingSuffix,
            valueUTF16Length: valueUTF16Length,
            fingerprint: fingerprint ?? SoftAnchorFingerprint(pid: pid)
        )
        return id
    }

    func anchor(id: String) -> Anchor? {
        lock.lock()
        defer { lock.unlock() }
        guard let current, current.id == id else { return nil }
        return current
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        current = nil
    }
}
