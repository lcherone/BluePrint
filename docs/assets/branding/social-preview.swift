import AppKit

/// Convert the documented brand palette's hexadecimal colors to sRGB.
func brandColor(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// Draw the product messaging with native typography and the established palette.
func drawText(_ text: String, at point: NSPoint, size: CGFloat, color: NSColor,
              weight: NSFont.Weight = .regular, kerning: CGFloat = 0) {
    (text as NSString).draw(at: point, withAttributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .kern: kerning
    ])
}

let branding = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let docs = branding.deletingLastPathComponent().deletingLastPathComponent()
let root = docs.deletingLastPathComponent()
let screenshotURL = docs.appendingPathComponent("screenshots/fieldnote-workspace-designs-20261223.jpg")
let iconURL = root.appendingPathComponent("Resources/Blueprint.icns")
let outputURL = branding.appendingPathComponent("social-preview.png")

// Use the genuine Fieldnote Studio capture, already cropped to the native window.
// Preserve every visible application control and the original screenshot proportions.
guard let original = NSImage(contentsOf: screenshotURL),
      let raster = original.cgImage(forProposedRect: nil, context: nil, hints: nil),
      raster.width == 1800, raster.height == 1055,
      let icon = NSImage(contentsOf: iconURL) else {
    throw NSError(domain: "Blueprint social preview", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "The documented Fieldnote screenshot or native app icon is unavailable. Review the source image before regenerating."
    ])
}
let screenshot = NSImage(cgImage: raster, size: NSSize(width: 1800, height: 1055))
let size = NSSize(width: 1280, height: 640)
let ivory = brandColor(0xF5F2E9)
let carbon = brandColor(0x202632)
let cobalt = brandColor(0x2454D6)
let ink = brandColor(0x17358C)
let imageFrame = NSRect(x: 490, y: 132, width: 724, height: 724 * 1055 / 1800)

let preview = NSImage(size: size, flipped: true) { bounds in
    ivory.setFill()
    bounds.fill()
    NSGraphicsContext.current?.imageInterpolation = .high
    cobalt.setFill()
    NSBezierPath(roundedRect: NSRect(x: 64, y: 65, width: 40, height: 5),
                 xRadius: 2.5, yRadius: 2.5).fill()
    drawText("A creative workspace for macOS", at: NSPoint(x: 116, y: 56),
             size: 19, color: ink, weight: .medium)
    icon.draw(in: NSRect(x: 62, y: 113, width: 66, height: 66), from: .zero,
              operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    drawText("Blueprint", at: NSPoint(x: 62, y: 198), size: 72, color: carbon,
             weight: .bold, kerning: -2.4)
    for (index, line) in ["Discuss it.", "Design it.", "Build it."].enumerated() {
        drawText(line, at: NSPoint(x: 65, y: 292 + CGFloat(index) * 46),
                 size: 40, color: ink, weight: .semibold, kerning: -0.6)
    }
    brandColor(0xC8CDD7).setFill()
    NSRect(x: 65, y: 466, width: 365, height: 1).fill()
    drawText("From an idea to working software", at: NSPoint(x: 65, y: 482),
             size: 19, color: carbon, weight: .medium)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.shadowBlurRadius = 20
    shadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: imageFrame, xRadius: 12, yRadius: 12).fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: imageFrame, xRadius: 12, yRadius: 12).addClip()
    screenshot.draw(in: imageFrame, from: .zero, operation: .copy, fraction: 1,
                    respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()

    let border = NSBezierPath(roundedRect: imageFrame, xRadius: 12, yRadius: 12)
    border.lineWidth = 1
    brandColor(0xCFD4DD).setStroke()
    border.stroke()
    return true
}

guard let tiff = preview.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]),
      bitmap.pixelsWide == 1280, bitmap.pixelsHigh == 640 else {
    throw NSError(domain: "Blueprint social preview", code: 2, userInfo: [
        NSLocalizedDescriptionKey: "The preview export did not produce the expected 1280 × 640 pixels."
    ])
}
try png.write(to: outputURL, options: .atomic)
print(outputURL.path)
