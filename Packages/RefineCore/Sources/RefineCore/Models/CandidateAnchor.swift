import Foundation

public struct CandidateRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
}

public enum CandidateAnchorKind: Sendable, Equatable {
    case selection(SelectionFrame)
    case field(SelectionFrame)
    case pointer(x: Double, y: Double)

    public static func resolve(
        selectionFrame: SelectionFrame?,
        fieldFrame: SelectionFrame?,
        pointerX: Double,
        pointerY: Double
    ) -> CandidateAnchorKind {
        if let selectionFrame {
            return .selection(selectionFrame)
        }
        if let fieldFrame {
            return .field(fieldFrame)
        }
        return .pointer(x: pointerX, y: pointerY)
    }
}

public struct CandidatePlacement: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var flippedBelow: Bool

    public init(x: Double, y: Double, flippedBelow: Bool) {
        self.x = x
        self.y = y
        self.flippedBelow = flippedBelow
    }
}

public enum CandidateAnchor {
    public static let spacing: Double = 9
    public static let pointerSpacing: Double = 8

    /// Converts an Accessibility frame (top-left origin on the primary screen)
    /// into AppKit screen coordinates (bottom-left origin) using the height of
    /// the screen whose origin is `(0, 0)`.
    public static func appKitRect(
        from axFrame: SelectionFrame,
        primaryScreenHeight: Double
    ) -> CandidateRect {
        CandidateRect(
            x: axFrame.x,
            y: primaryScreenHeight - axFrame.y - axFrame.height,
            width: axFrame.width,
            height: axFrame.height
        )
    }

    /// Computes the panel origin in AppKit screen coordinates for the given anchor.
    /// Zero-height caret rectangles are valid `.selection` anchors.
    public static func place(
        anchor: CandidateAnchorKind,
        panelWidth: Double,
        panelHeight: Double,
        primaryScreenHeight: Double,
        visibleFrame: CandidateRect
    ) -> CandidatePlacement {
        let rawX: Double
        let rawY: Double
        let flippedBelow: Bool

        switch anchor {
        case .selection(let axFrame), .field(let axFrame):
            let rect = appKitRect(from: axFrame, primaryScreenHeight: primaryScreenHeight)
            rawX = rect.minX
            let aboveY = rect.maxY + spacing
            if aboveY + panelHeight <= visibleFrame.maxY {
                rawY = aboveY
                flippedBelow = false
            } else {
                rawY = rect.minY - spacing - panelHeight
                flippedBelow = true
            }
        case .pointer(let x, let y):
            rawX = x
            let aboveY = y + pointerSpacing
            if aboveY + panelHeight <= visibleFrame.maxY {
                rawY = aboveY
                flippedBelow = false
            } else {
                rawY = y - panelHeight - pointerSpacing
                flippedBelow = true
            }
        }

        let maxOriginX = max(visibleFrame.minX, visibleFrame.maxX - panelWidth)
        let maxOriginY = max(visibleFrame.minY, visibleFrame.maxY - panelHeight)
        let clampedX = min(max(rawX, visibleFrame.minX), maxOriginX)
        let clampedY = min(max(rawY, visibleFrame.minY), maxOriginY)
        return CandidatePlacement(x: clampedX, y: clampedY, flippedBelow: flippedBelow)
    }
}
