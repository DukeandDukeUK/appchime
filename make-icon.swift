// Draws the AppChime app icon and writes AppIcon.iconset. Run: swift make-icon.swift && iconutil -c icns AppIcon.iconset
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.098
    let box = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
    NSGradient(colors: [NSColor(srgbRed: 0.36, green: 0.20, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.00, green: 0.72, blue: 1.00, alpha: 1)])!
        .draw(in: shape, angle: 60)
    // Colored signal arcs on either side of the bell: one color per "app".
    let center = NSPoint(x: s / 2, y: s * 0.52)
    let arcs: [(CGFloat, NSColor)] = [(0.27, NSColor(srgbRed: 1.0, green: 0.84, blue: 0.04, alpha: 1)), (0.345, NSColor(srgbRed: 1.0, green: 0.42, blue: 0.20, alpha: 1))]
    for (r, color) in arcs {
        color.setStroke()
        for (a0, a1) in [(CGFloat(-32), CGFloat(32)), (CGFloat(148), CGFloat(212))] {
            let p = NSBezierPath()
            p.appendArc(withCenter: center, radius: s * r, startAngle: a0, endAngle: a1)
            p.lineWidth = s * 0.038; p.lineCapStyle = .round; p.stroke()
        }
    }
    // White bell.
    let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.36, weight: .semibold).applying(.init(paletteColors: [.white]))
    if let bell = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let sz = bell.size
        bell.draw(in: NSRect(x: center.x - sz.width / 2, y: center.y - sz.height / 2, width: sz.width, height: sz.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: "AppIcon.iconset")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: dir.appendingPathComponent("icon_\(name).png"))
}
