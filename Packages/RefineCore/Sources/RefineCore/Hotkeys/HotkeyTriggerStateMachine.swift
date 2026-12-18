import Foundation

/// Pure state machine coordinating Carbon `kEventHotKeyPressed` / `kEventHotKeyReleased`
/// with a one-shot fallback timer so Refine never needs a background global `keyUp` monitor.
public struct HotkeyTriggerStateMachine: Sendable, Equatable {
    public static let defaultFallbackDelayMs: Int64 = 250

    public enum State: Sendable, Equatable {
        case idle
        case armed(id: UInt32, token: UInt64, deadlineEpochMs: Int64)
    }

    public private(set) var state: State = .idle
    public let fallbackDelayMs: Int64
    private var nextToken: UInt64 = 0

    public init(fallbackDelayMs: Int64 = HotkeyTriggerStateMachine.defaultFallbackDelayMs) {
        self.fallbackDelayMs = max(1, fallbackDelayMs)
    }

    /// Arms a pressed hotkey and returns the monotonic token for its one-shot fallback timer.
    public mutating func press(id: UInt32, nowMs: Int64) -> UInt64 {
        nextToken &+= 1
        let token = nextToken
        state = .armed(id: id, token: token, deadlineEpochMs: nowMs + fallbackDelayMs)
        return token
    }

    /// Consumes a matching `kEventHotKeyReleased` event. Returns `true` if this release should fire.
    public mutating func release(id: UInt32) -> Bool {
        guard case let .armed(armedID, _, _) = state, armedID == id else {
            return false
        }
        state = .idle
        return true
    }

    /// Consumes the one-shot fallback timeout for `token`. Returns the hotkey ID if it should fire.
    public mutating func fallbackTimeout(token: UInt64) -> UInt32? {
        guard case let .armed(armedID, armedToken, _) = state, armedToken == token else {
            return nil
        }
        state = .idle
        return armedID
    }

    /// Clears any armed state (e.g., on `reregister()`).
    public mutating func reset() {
        state = .idle
    }
}
