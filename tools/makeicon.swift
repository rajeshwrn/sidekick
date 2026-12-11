// Generates AppIcon.png (1024x1024) for Sidekick: a macOS-style rounded
// rectangle with an indigo→teal gradient and the "sidekick pair" glyph —
// two mirrored calendar cards (your calendar + its twin) with a check on
// the front card.
//
// Run:  swift tools/makeicon.swift   (from the Sidekick/ directory)
// Then: ./build.sh bundles the icon via AppIcon.iconset.

import AppKit

let canvas: CGFloat = 1024

func makeIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: canvas, height: canvas))
    image.lockFocus()

    // --- Background: rounded rect with diagonal gradient ---
    let inset = canvas * 0.075
    let rect = NSRect(x: inset, y: inset, width: canvas - inset * 2, height: canvas - inset * 2)
    let radius = rect.width * 0.225
    let body = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let top = NSColor(srgbRed: 0.42, green: 0.35, blue: 0.98, alpha: 1.0)   // indigo
    let bottom = NSColor(srgbRed: 0.05, green: 0.66, blue: 0.86, alpha: 1.0) // teal
    NSGradient(starting: top, ending: bottom)?.draw(in: body, angle: -50)

    // Soft top-light highlight for depth (fades out smoothly, no seam).
    body.addClip()
    let highlight = NSGradient(colors: [NSColor(white: 1.0, alpha: 0.22),
                                        NSColor(white: 1.0, alpha: 0.0)],
                               atLocations: [0.0, 0.65], colorSpace: .deviceRGB)
    highlight?.draw(in: rect, angle: -90)

    // --- Glyph: the sidekick pair — two mirrored calendar cards ---
    let cardW: CGFloat = 430, cardH: CGFloat = 470, cardR: CGFloat = 92

    // Back card (the twin): translucent white, peeking out top-right.
    let back = NSRect(x: 400, y: 330, width: cardW, height: cardH)
    NSColor.white.withAlphaComponent(0.42).setFill()
    NSBezierPath(roundedRect: back, xRadius: cardR, yRadius: cardR).fill()

    // Front card (yours): solid white with a soft drop shadow.
    let front = NSRect(x: 210, y: 210, width: cardW, height: cardH)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: front, xRadius: cardR, yRadius: cardR).fill()
    NSShadow().set()  // clear shadow

    // Check on the front card, deep-indigo stroke, round caps.
    let check = NSBezierPath()
    check.move(to: NSPoint(x: 318, y: 452))
    check.line(to: NSPoint(x: 402, y: 368))
    check.line(to: NSPoint(x: 542, y: 512))
    check.lineWidth = 56
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    NSColor(srgbRed: 0.30, green: 0.26, blue: 0.75, alpha: 1.0).setStroke()
    check.stroke()

    image.unlockFocus()
    return image
}

let icon = makeIcon()
guard let tiff = icon.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("failed to render icon\n", stderr)
    exit(1)
}
let out = URL(fileURLWithPath: "AppIcon.png")
try! png.write(to: out)
print("wrote \(out.path) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
