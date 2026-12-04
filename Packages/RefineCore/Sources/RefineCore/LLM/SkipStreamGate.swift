import Foundation

public struct SkipStreamGate: Sendable, Equatable {
    public static let sentinel = "[[REFINE_SKIP]]"

    public enum Step: Sendable, Equatable {
        case hold
        case reveal(String)
    }

    private var buffer = ""
    private var released = false

    public init() {}

    public mutating func append(_ delta: String) -> Step {
        if released {
            return .reveal(delta)
        }
        buffer += delta
        if Self.sentinel.hasPrefix(buffer), buffer.utf8.count <= 16 {
            return .hold
        }
        let revealed = buffer
        buffer = ""
        released = true
        return .reveal(revealed)
    }

    public mutating func finish() -> PolishSkipReason? {
        if !released, buffer == Self.sentinel {
            return .modelApproved
        }
        return nil
    }
}
