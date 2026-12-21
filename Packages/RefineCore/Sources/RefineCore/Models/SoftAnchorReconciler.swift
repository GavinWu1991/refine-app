import Foundation

public struct SoftAnchorFingerprint: Sendable, Equatable {
    public var pid: Int32
    public var bundleIdentifier: String?
    public var role: String?
    public var subrole: String?
    public var fieldFrame: SelectionFrame?

    public init(
        pid: Int32,
        bundleIdentifier: String? = nil,
        role: String? = nil,
        subrole: String? = nil,
        fieldFrame: SelectionFrame? = nil
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.role = role
        self.subrole = subrole
        self.fieldFrame = fieldFrame
    }
}

public enum WritebackDiagnosticReason: String, Sendable, Equatable {
    case anchorNotFound
    case selectionDrifted
    case secureInputActive
    case timedOut
}

public enum SoftAnchorMatchResult: Sendable, Equatable {
    case exact
    case softMatched(confidence: Double)
    case rejected(WritebackDiagnosticReason)
}

/// Pure-Foundation soft anchor reconciler for web/Electron editors that rebuild AX proxy nodes
/// between capture and writeback.
public enum SoftAnchorReconciler {
    private static let centerTolerancePoints: Double = 80
    private static let sizeTolerancePoints: Double = 120

    private static let editableRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXWebArea",
        "AXGroup",
        "AXScrollArea",
    ]

    public static func evaluate(
        anchor: SoftAnchorFingerprint,
        candidate: SoftAnchorFingerprint,
        isElementEqual: Bool,
        anchorSnapshot: SelectionAnchorSnapshot,
        currentSnapshot: SelectionAnchorSnapshot,
        currentSelectedTextReadable: Bool = true
    ) -> SoftAnchorMatchResult {
        if candidate.role == "AXSecureTextField" || candidate.subrole == "AXSecureTextField" {
            return .rejected(.secureInputActive)
        }

        let driftDecision = SelectionDriftDetector.detect(
            captured: anchorSnapshot,
            current: currentSnapshot,
            currentSelectedTextReadable: currentSelectedTextReadable
        )

        if isElementEqual {
            if driftDecision == .drifted {
                return .rejected(.selectionDrifted)
            }
            return .exact
        }

        guard anchor.pid == candidate.pid else {
            return .rejected(.anchorNotFound)
        }
        guard areRolesCompatible(anchorRole: anchor.role, candidateRole: candidate.role) else {
            return .rejected(.anchorNotFound)
        }

        var frameConfidence: Double = 0.5
        if let anchorFrame = anchor.fieldFrame, let candidateFrame = candidate.fieldFrame {
            guard isFrameCompatible(anchorFrame, candidateFrame) else {
                return .rejected(.anchorNotFound)
            }
            frameConfidence = 0.85
        }

        switch driftDecision {
        case .drifted:
            return .rejected(.selectionDrifted)
        case .unchanged:
            return .softMatched(confidence: max(frameConfidence, 0.9))
        case .indeterminate:
            // Only allow soft match when selected text cannot be read if both field frames match closely.
            if let anchorFrame = anchor.fieldFrame, let candidateFrame = candidate.fieldFrame,
               isFrameCompatible(anchorFrame, candidateFrame) {
                return .softMatched(confidence: 0.75)
            }
            return .rejected(.anchorNotFound)
        }
    }

    private static func areRolesCompatible(anchorRole: String?, candidateRole: String?) -> Bool {
        guard let anchorRole, let candidateRole else { return false }
        if anchorRole == candidateRole {
            return editableRoles.contains(anchorRole)
        }
        return editableRoles.contains(anchorRole) && editableRoles.contains(candidateRole)
    }

    private static func isFrameCompatible(_ lhs: SelectionFrame, _ rhs: SelectionFrame) -> Bool {
        guard lhs.width > 0, lhs.height > 0, rhs.width > 0, rhs.height > 0 else {
            return false
        }
        let lhsMidX = lhs.x + lhs.width / 2
        let lhsMidY = lhs.y + lhs.height / 2
        let rhsMidX = rhs.x + rhs.width / 2
        let rhsMidY = rhs.y + rhs.height / 2
        let centerDelta = hypot(lhsMidX - rhsMidX, lhsMidY - rhsMidY)
        let widthDelta = abs(lhs.width - rhs.width)
        let heightDelta = abs(lhs.height - rhs.height)
        return centerDelta <= centerTolerancePoints
            && widthDelta <= sizeTolerancePoints
            && heightDelta <= sizeTolerancePoints
    }
}
