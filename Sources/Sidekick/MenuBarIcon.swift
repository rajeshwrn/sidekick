import AppKit

/// The menu-bar glyph: the "sidekick pair" — two mirrored calendar cards with
/// a check on the front card, mirroring the app icon. Drawn as a monochrome
/// template image so macOS tints it correctly for light/dark menu bars.
enum MenuBarIcon {
    static let image: NSImage = make()

    private static func make() -> NSImage {
        let w: CGFloat = 18, h: CGFloat = 15
        let image = NSImage(size: NSSize(width: w, height: h))
        image.lockFocus()
        guard let ctx = NSGraphicsContext.current else {
            image.unlockFocus()
            return image
        }

        let stroke: CGFloat = 1.4
        let radius: CGFloat = 2.6
        let back = NSRect(x: 7.0, y: 4.2, width: 9.4, height: 9.4)
        let front = NSRect(x: 1.6, y: 1.2, width: 9.4, height: 9.4)

        NSColor.black.setStroke()

        // Back card (the twin), peeking out top-right.
        let backPath = NSBezierPath(roundedRect: back, xRadius: radius, yRadius: radius)
        backPath.lineWidth = stroke
        backPath.stroke()

        // Punch a hole slightly larger than the front card so the back card's
        // lines stop at its edge — the front card reads as "in front".
        let pad = stroke / 2 + 0.7
        let hole = front.insetBy(dx: -pad, dy: -pad)
        let holePath = NSBezierPath(roundedRect: hole, xRadius: radius + pad, yRadius: radius + pad)
        ctx.compositingOperation = .destinationOut
        holePath.fill()
        ctx.compositingOperation = .sourceOver

        // Front card (yours), solid outline.
        let frontPath = NSBezierPath(roundedRect: front, xRadius: radius, yRadius: radius)
        frontPath.lineWidth = stroke
        frontPath.stroke()

        // Check on the front card.
        let check = NSBezierPath()
        check.move(to: NSPoint(x: 4.1, y: 5.8))
        check.line(to: NSPoint(x: 5.8, y: 4.1))
        check.line(to: NSPoint(x: 8.7, y: 7.1))
        check.lineWidth = 1.5
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        NSColor.black.setStroke()
        check.stroke()

        image.unlockFocus()
        image.isTemplate = true
        return image
    }
}
