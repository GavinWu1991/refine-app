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
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func containsInclusive(x px: Double, y py: Double, tolerance: Double = 1.0) -> Bool {
        px >= minX - tolerance && px <= maxX + tolerance && py >= minY - tolerance && py <= maxY + tolerance
    }

    public func intersectionArea(with other: CandidateRect) -> Double {
        let overlapWidth = min(maxX, other.maxX) - max(minX, other.minX)
        let overlapHeight = min(maxY, other.maxY) - max(minY, other.minY)
        guard overlapWidth > 0, overlapHeight > 0 else { return 0 }
        return overlapWidth * overlapHeight
    }

    public func squaredDistanceTo(x px: Double, y py: Double) -> Double {
        let dx = px < minX ? (minX - px) : (px > maxX ? (px - maxX) : 0)
        let dy = py < minY ? (minY - py) : (py > maxY ? (py - maxY) : 0)
        return dx * dx + dy * dy
    }
}

public struct ScreenDescriptor: Sendable, Equatable {
    public var id: String
    public var frame: CandidateRect
    public var visibleFrame: CandidateRect
    public var isPrimary: Bool

    public init(id: String, frame: CandidateRect, visibleFrame: CandidateRect, isPrimary: Bool) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isPrimary = isPrimary
    }
}

public struct MultiDisplayPlacementResult: Sendable, Equatable {
    public var placement: CandidatePlacement
    public var resolvedAnchor: CandidateAnchorKind
    public var targetScreenID: String

    public init(placement: CandidatePlacement, resolvedAnchor: CandidateAnchorKind, targetScreenID: String) {
        self.placement = placement
        self.resolvedAnchor = resolvedAnchor
        self.targetScreenID = targetScreenID
    }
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

    public static func isValidAXFrame(
        _ frame: SelectionFrame,
        screens: [ScreenDescriptor],
        primaryScreenHeight: Double
    ) -> Bool {
        guard frame.x.isFinite, frame.y.isFinite, frame.width.isFinite, frame.height.isFinite else {
            return false
        }
        guard frame.width >= 0, frame.height >= 0 else {
            return false
        }
        // Reject common bogus (0, 0, 0, 0) frames from web/Electron controls without bounds.
        if frame.x == 0 && frame.y == 0 && frame.width == 0 && frame.height == 0 {
            return false
        }
        guard !screens.isEmpty else {
            return frame.width > 0 || frame.height > 0
        }
        let rect = appKitRect(from: frame, primaryScreenHeight: primaryScreenHeight)
        if rect.width > 0 && rect.height > 0 {
            return screens.contains { $0.frame.intersectionArea(with: rect) > 0 }
        }
        return screens.contains { $0.frame.containsInclusive(x: rect.midX, y: rect.midY, tolerance: 2.0) }
    }

    public static func selectScreen(
        for anchor: CandidateAnchorKind,
        screens: [ScreenDescriptor],
        primaryScreenHeight: Double
    ) -> ScreenDescriptor? {
        guard !screens.isEmpty else { return nil }
        let fallback = screens.first(where: \.isPrimary) ?? screens[0]

        switch anchor {
        case .selection(let axFrame), .field(let axFrame):
            let rect = appKitRect(from: axFrame, primaryScreenHeight: primaryScreenHeight)
            if let bestOverlap = screens
                .map({ ($0, $0.frame.intersectionArea(with: rect)) })
                .filter({ $0.1 > 0 })
                .max(by: { $0.1 < $1.1 })?.0 {
                return bestOverlap
            }
            if let containingMid = screens.first(where: { $0.frame.containsInclusive(x: rect.midX, y: rect.midY, tolerance: 2.0) }) {
                return containingMid
            }
            return screens.min(by: {
                $0.frame.squaredDistanceTo(x: rect.midX, y: rect.midY) < $1.frame.squaredDistanceTo(x: rect.midX, y: rect.midY)
            }) ?? fallback

        case .pointer(let x, let y):
            if let containing = screens.first(where: { $0.frame.containsInclusive(x: x, y: y, tolerance: 2.0) }) {
                return containing
            }
            return screens.min(by: {
                $0.frame.squaredDistanceTo(x: x, y: y) < $1.frame.squaredDistanceTo(x: x, y: y)
            }) ?? fallback
        }
    }

    public static func placeAcrossScreens(
        anchor: CandidateAnchorKind,
        pointerFallback: (x: Double, y: Double),
        panelWidth: Double,
        panelHeight: Double,
        screens: [ScreenDescriptor]
    ) -> MultiDisplayPlacementResult {
        let primary = screens.first(where: \.isPrimary) ?? screens.first
        let primaryHeight = primary?.frame.height ?? 0

        let resolvedAnchor: CandidateAnchorKind
        switch anchor {
        case .selection(let frame), .field(let frame):
            if isValidAXFrame(frame, screens: screens, primaryScreenHeight: primaryHeight) {
                resolvedAnchor = anchor
            } else {
                resolvedAnchor = .pointer(x: pointerFallback.x, y: pointerFallback.y)
            }
        case .pointer:
            resolvedAnchor = anchor
        }

        let targetScreen = selectScreen(
            for: resolvedAnchor,
            screens: screens,
            primaryScreenHeight: primaryHeight
        )
        let visibleFrame = targetScreen?.visibleFrame ?? CandidateRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        let placement = place(
            anchor: resolvedAnchor,
            panelWidth: panelWidth,
            panelHeight: panelHeight,
            primaryScreenHeight: primaryHeight,
            visibleFrame: visibleFrame
        )
        return MultiDisplayPlacementResult(
            placement: placement,
            resolvedAnchor: resolvedAnchor,
            targetScreenID: targetScreen?.id ?? "unknown"
        )
    }
}
