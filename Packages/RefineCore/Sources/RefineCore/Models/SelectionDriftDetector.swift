import Foundation

/// Pure value snapshot of a captured or current selection used for pre-writeback drift detection.
public struct SelectionAnchorSnapshot: Sendable, Equatable {
    public let selectedText: String
    public let selectedRangeLocation: Int?
    public let selectedRangeLength: Int?
    public let surroundingPrefix: String?
    public let surroundingSuffix: String?
    public let valueUTF16Length: Int?

    public init(
        selectedText: String,
        selectedRangeLocation: Int? = nil,
        selectedRangeLength: Int? = nil,
        surroundingPrefix: String? = nil,
        surroundingSuffix: String? = nil,
        valueUTF16Length: Int? = nil
    ) {
        self.selectedText = selectedText
        self.selectedRangeLocation = selectedRangeLocation
        self.selectedRangeLength = selectedRangeLength
        self.surroundingPrefix = surroundingPrefix
        self.surroundingSuffix = surroundingSuffix
        self.valueUTF16Length = valueUTF16Length
    }
}

public enum SelectionDriftDecision: Sendable, Equatable {
    case unchanged
    case drifted
    case indeterminate
}

/// Deterministic selection drift detector shared by `RefineMacSystem` and unit tests.
public enum SelectionDriftDetector {
    public static func detect(
        captured: SelectionAnchorSnapshot,
        current: SelectionAnchorSnapshot,
        currentSelectedTextReadable: Bool = true
    ) -> SelectionDriftDecision {
        var verifiedAnySignal = false

        if !captured.selectedText.isEmpty && !current.selectedText.isEmpty {
            let capturedNormalized = TextBoundaryNormalizer.normalizeForReadback(captured.selectedText)
            let currentNormalized = TextBoundaryNormalizer.normalizeForReadback(current.selectedText)
            if capturedNormalized != currentNormalized {
                return .drifted
            }
            verifiedAnySignal = true
        } else if !captured.selectedText.isEmpty && current.selectedText.isEmpty && currentSelectedTextReadable {
            return .drifted
        }

        if let capLoc = captured.selectedRangeLocation,
           let capLen = captured.selectedRangeLength,
           let curLoc = current.selectedRangeLocation,
           let curLen = current.selectedRangeLength {
            if capLoc != curLoc || capLen != curLen {
                return .drifted
            }
            verifiedAnySignal = true
        }

        if let capPrefix = captured.surroundingPrefix, !capPrefix.isEmpty,
           let curPrefix = current.surroundingPrefix {
            if TextBoundaryNormalizer.normalizeForReadback(capPrefix)
                != TextBoundaryNormalizer.normalizeForReadback(curPrefix) {
                return .drifted
            }
            verifiedAnySignal = true
        }

        if let capSuffix = captured.surroundingSuffix, !capSuffix.isEmpty,
           let curSuffix = current.surroundingSuffix {
            if TextBoundaryNormalizer.normalizeForReadback(capSuffix)
                != TextBoundaryNormalizer.normalizeForReadback(curSuffix) {
                return .drifted
            }
            verifiedAnySignal = true
        }

        if let capLength = captured.valueUTF16Length,
           let curLength = current.valueUTF16Length {
            if capLength != curLength {
                return .drifted
            }
            verifiedAnySignal = true
        }

        return verifiedAnySignal ? .unchanged : .indeterminate
    }
}
