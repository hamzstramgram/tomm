// Draws the Tomm app icon (1024x1024 PNG). Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// macOS icon grid: 824pt rounded square centered in the 1024 canvas, with a soft shadow
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.28); shadow.shadowBlurRadius = 28; shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
NSColor.white.setFill(); shape.fill()
NSGraphicsContext.current?.restoreGraphicsState()
NSGradient(starting: NSColor(red: 0.20, green: 0.20, blue: 0.24, alpha: 1), ending: NSColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1))!.draw(in: shape, angle: -90)

// hexagonal cluster of seven dots, like the menu bar glyph (circle.hexagongrid.fill): one in the middle, six around it
let center: [NSColor] = [NSColor(red: 0.99, green: 0.80, blue: 0.22, alpha: 1)]
let ring: [NSColor] = [
    NSColor(red: 0.84, green: 0.20, blue: 0.24, alpha: 1), NSColor(red: 0.96, green: 0.52, blue: 0.16, alpha: 1),
    NSColor(red: 0.45, green: 0.78, blue: 0.22, alpha: 1), NSColor(red: 0.26, green: 0.68, blue: 0.78, alpha: 1),
    NSColor(red: 0.28, green: 0.30, blue: 0.86, alpha: 1), NSColor(red: 0.74, green: 0.34, blue: 0.80, alpha: 1),
]
let d: CGFloat = 196, pitch: CGFloat = 232
func dot(_ c: NSColor, at p: NSPoint) {
    c.setFill(); NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).fill()
}
let mid = NSPoint(x: size / 2, y: size / 2)
dot(center[0], at: mid)
for (i, c) in ring.enumerated() {
    let a = (90 + 60 * CGFloat(i)) * .pi / 180
    dot(c, at: NSPoint(x: mid.x + pitch * cos(a), y: mid.y + pitch * sin(a)))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
