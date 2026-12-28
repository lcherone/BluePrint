import AppKit

let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let rect = NSRect(x: 60, y: 60, width: 904, height: 904)
let background = NSBezierPath(roundedRect: rect, xRadius: 202, yRadius: 202)
NSGradient(starting: NSColor(calibratedRed: 0.14, green: 0.39, blue: 0.79, alpha: 1), ending: NSColor(calibratedRed: 0.035, green: 0.12, blue: 0.32, alpha: 1))!.draw(in: background, angle: 280)
NSGraphicsContext.saveGraphicsState()
background.addClip()
NSColor.white.withAlphaComponent(0.12).setStroke()
for p in stride(from: 100, through: 920, by: 64) {
    let path = NSBezierPath(); path.move(to: NSPoint(x: p, y: 60)); path.line(to: NSPoint(x: p, y: 964)); path.lineWidth = 2; path.stroke()
    let horizontal = NSBezierPath(); horizontal.move(to: NSPoint(x: 60, y: p)); horizontal.line(to: NSPoint(x: 964, y: p)); horizontal.lineWidth = 2; horizontal.stroke()
}
NSGraphicsContext.restoreGraphicsState()
NSColor.white.withAlphaComponent(0.92).setStroke()
let outer = NSBezierPath(roundedRect: NSRect(x: 253, y: 263, width: 518, height: 498), xRadius: 29, yRadius: 29)
outer.lineWidth = 21; outer.stroke()
let inner = NSBezierPath(roundedRect: NSRect(x: 309, y: 319, width: 406, height: 386), xRadius: 12, yRadius: 12)
inner.lineWidth = 8; inner.setLineDash([20, 13], count: 2, phase: 0); inner.stroke()
NSColor.white.withAlphaComponent(0.9).setFill()
NSBezierPath(roundedRect: NSRect(x: 362, y: 379, width: 112, height: 266), xRadius: 8, yRadius: 8).fill()
NSBezierPath(roundedRect: NSRect(x: 493, y: 518, width: 169, height: 127), xRadius: 8, yRadius: 8).fill()
NSBezierPath(roundedRect: NSRect(x: 493, y: 379, width: 169, height: 119), xRadius: 8, yRadius: 8).fill()
image.unlockFocus()
let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
