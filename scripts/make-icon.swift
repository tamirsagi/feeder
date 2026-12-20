// Generates Resources/AppIcon.icns (RSS glyph on a rounded gradient square).
// Usage: swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.0977
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.2237, yRadius: rect.width * 0.2237)
    NSGradient(colors: [NSColor(red: 1.0, green: 0.62, blue: 0.2, alpha: 1),
                        NSColor(red: 0.93, green: 0.35, blue: 0.1, alpha: 1)])!.draw(in: bg, angle: -90)
    NSColor.white.setFill(); NSColor.white.setStroke()
    let o = NSPoint(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.27)
    let dot = rect.width * 0.075
    NSBezierPath(ovalIn: NSRect(x: o.x - dot, y: o.y - dot, width: dot * 2, height: dot * 2)).fill()
    for r in [0.26, 0.46] {
        let arc = NSBezierPath()
        arc.appendArc(withCenter: o, radius: rect.width * r, startAngle: 0, endAngle: 90)
        arc.lineWidth = rect.width * 0.085
        arc.lineCapStyle = .round
        arc.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = NSTemporaryDirectory() + "AppIcon.iconset"
try? FileManager.default.removeItem(atPath: dir)
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try render(base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", dir, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
exit(p.terminationStatus)
