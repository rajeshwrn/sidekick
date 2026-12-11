// Generates AppIcon.png (1024x1024) for Sidekick: a macOS-style rounded
// rectangle with an indigo→teal gradient and a white calendar-checkmark glyph.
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

    // --- Glyph: calendar with checkmark, white, centered ---
    let glyphSize: CGFloat = 560
    let config = NSImage.SymbolConfiguration(pointSize: glyphSize, weight: .medium)
    if let symbol = NSImage(systemSymbolName: "calendar.badge.checkmark",
                            accessibilityDescription: "Sidekick")?
        .withSymbolConfiguration(config) {
        // Tint the template symbol white.
        let tinted = NSImage(size: symbol.size)
        tinted.lockFocus()
        symbol.draw(at: .zero, from: .zero, operation: .copy, fraction: 1.0)
        NSColor.white.set()
        NSRect(origin: .zero, size: symbol.size).fill(using: .sourceAtop)
        tinted.unlockFocus()

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()

        let origin = NSPoint(x: (canvas - tinted.size.width) / 2,
                             y: (canvas - tinted.size.height) / 2)
        tinted.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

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
