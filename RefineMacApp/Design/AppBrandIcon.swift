import AppKit

/// Single-source-of-truth vector renderer for the Refine brand mark
/// (aligned with `official-website/index.html` 28x28 SVG geometry).
enum AppBrandIcon {
    /// Monochrome template image (`18x18` pt) for the macOS menu bar (`NSStatusItem`).
    /// Adapts automatically to Light/Dark menu bars and wallpaper vibrancy.
    static func statusBarTemplateImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            let scale = rect.width / 28.0
            NSColor.black.setStroke()

            // Outer rounded square matching SVG rect (x:2, y:2, w:24, h:24, rx:7)
            let frameRect = NSRect(
                x: 2.0 * scale,
                y: 2.0 * scale,
                width: 24.0 * scale,
                height: 24.0 * scale
            )
            let framePath = NSBezierPath(
                roundedRect: frameRect,
                xRadius: 6.5 * scale,
                yRadius: 6.5 * scale
            )
            framePath.lineWidth = 1.65 * scale
            framePath.stroke()

            // Three staggered text lines: (8,10.5)-(15.5,10.5), (8,14.5)-(13.5,14.5), (8,18.5)-(11.5,18.5)
            let lines = NSBezierPath()
            lines.lineCapStyle = .round
            lines.lineWidth = 2.0 * scale
            lines.move(to: NSPoint(x: 7.8 * scale, y: 10.2 * scale))
            lines.line(to: NSPoint(x: 15.6 * scale, y: 10.2 * scale))
            lines.move(to: NSPoint(x: 7.8 * scale, y: 14.3 * scale))
            lines.line(to: NSPoint(x: 13.6 * scale, y: 14.3 * scale))
            lines.move(to: NSPoint(x: 7.8 * scale, y: 18.4 * scale))
            lines.line(to: NSPoint(x: 11.4 * scale, y: 18.4 * scale))
            lines.stroke()

            // Checkmark: (15.2,17.5) -> (17.4,19.7) -> (21.5,14.8)
            let check = NSBezierPath()
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            check.lineWidth = 2.2 * scale
            check.move(to: NSPoint(x: 15.0 * scale, y: 17.5 * scale))
            check.line(to: NSPoint(x: 17.4 * scale, y: 19.9 * scale))
            check.line(to: NSPoint(x: 21.6 * scale, y: 14.6 * scale))
            check.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Refine"
        return image
    }

    /// Full-color macOS application icon matching the Refine frosted glass + indigo (`#3B6CF6`) design system.
    static func applicationIconImage(size: CGFloat = 512) -> NSImage {
        let canvas = NSSize(width: size, height: size)
        let image = NSImage(size: canvas, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let s = rect.width / 1024.0

            // Standard macOS HIG icon canvas inset (~100px on 1024px grid)
            let tileRect = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
            let tileRadius = 185 * s
            let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: tileRadius, yRadius: tileRadius)

            // Subtle ambient drop shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -18 * s),
                blur: 36 * s,
                color: NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.17, alpha: 0.24).cgColor
            )
            NSColor.white.setFill()
            tilePath.fill()
            ctx.restoreGState()

            // Frosted mist gradient fill clipped to tile
            ctx.saveGState()
            tilePath.addClip()

            let bgColors = [
                NSColor(calibratedRed: 0.985, green: 0.992, blue: 1.0, alpha: 1.0).cgColor,
                NSColor(calibratedRed: 0.915, green: 0.942, blue: 0.988, alpha: 1.0).cgColor,
            ] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: bgColors,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: tileRect.minX, y: tileRect.minY),
                    end: CGPoint(x: tileRect.maxX, y: tileRect.maxY),
                    options: []
                )
            }

            // Soft indigo ambient glow behind checkmark corner
            let glowColors = [
                NSColor(calibratedRed: 59 / 255.0, green: 108 / 255.0, blue: 246 / 255.0, alpha: 0.20).cgColor,
                NSColor(calibratedRed: 59 / 255.0, green: 108 / 255.0, blue: 246 / 255.0, alpha: 0.0).cgColor,
            ] as CFArray
            if let radial = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: glowColors,
                locations: [0.0, 1.0]
            ) {
                let center = CGPoint(x: tileRect.minX + tileRect.width * 0.72, y: tileRect.minY + tileRect.height * 0.70)
                ctx.drawRadialGradient(
                    radial,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: 340 * s,
                    options: []
                )
            }

            // Top glass specular highlight
            let highlightRect = NSRect(x: tileRect.minX, y: tileRect.minY, width: tileRect.width, height: tileRect.height * 0.45)
            let highlightColors = [
                NSColor.white.withAlphaComponent(0.55).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor,
            ] as CFArray
            if let hl = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: highlightColors,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    hl,
                    start: CGPoint(x: highlightRect.midX, y: highlightRect.minY),
                    end: CGPoint(x: highlightRect.midX, y: highlightRect.maxY),
                    options: []
                )
            }
            ctx.restoreGState()

            // Crisp hairline border
            let borderPath = NSBezierPath(
                roundedRect: tileRect.insetBy(dx: 5 * s, dy: 5 * s),
                xRadius: tileRadius - 4 * s,
                yRadius: tileRadius - 4 * s
            )
            borderPath.lineWidth = 10 * s
            NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.17, alpha: 0.10).setStroke()
            borderPath.stroke()

            // Map official 28x28 SVG coordinates (2..26) into the 824x824 tile
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                let u = (x - 2.0) / 24.0
                let v = (y - 2.0) / 24.0
                return NSPoint(
                    x: tileRect.minX + u * tileRect.width,
                    y: tileRect.minY + v * tileRect.height
                )
            }

            let unit = tileRect.width / 24.0

            // Three staggered text lines in deep slate (#0F172A)
            let lines = NSBezierPath()
            lines.lineCapStyle = .round
            lines.lineWidth = 1.95 * unit
            lines.move(to: pt(7.6, 10.2))
            lines.line(to: pt(15.6, 10.2))
            lines.move(to: pt(7.6, 14.3))
            lines.line(to: pt(13.5, 14.3))
            lines.move(to: pt(7.6, 18.4))
            lines.line(to: pt(11.3, 18.4))
            NSColor(calibratedRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.90).setStroke()
            lines.stroke()

            // Refine Indigo checkmark (#3B6CF6) with subtle shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -8 * s),
                blur: 18 * s,
                color: NSColor(calibratedRed: 59 / 255.0, green: 108 / 255.0, blue: 246 / 255.0, alpha: 0.35).cgColor
            )
            let check = NSBezierPath()
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            check.lineWidth = 2.25 * unit
            check.move(to: pt(15.0, 17.4))
            check.line(to: pt(17.4, 19.8))
            check.line(to: pt(21.7, 14.5))
            NSColor(calibratedRed: 59 / 255.0, green: 108 / 255.0, blue: 246 / 255.0, alpha: 1.0).setStroke()
            check.stroke()
            ctx.restoreGState()

            return true
        }
        image.isTemplate = false
        return image
    }
}
