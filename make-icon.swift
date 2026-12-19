// Draws the app icon and writes Resources/AppIcon.icns.  Run: swift make-icon.swift
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

    // Background tile
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [NSColor(red: 0.20, green: 0.24, blue: 0.33, alpha: 1),
                        NSColor(red: 0.09, green: 0.11, blue: 0.16, alpha: 1)])!.draw(in: tile, angle: -90)

    // Base plate
    NSColor(white: 1, alpha: 0.16).setFill()
    NSBezierPath(roundedRect: NSRect(x: 190, y: 600, width: 644, height: 120), xRadius: 44, yRadius: 44).fill()

    // Three pedals: narrow, wide, narrow
    let pedals: [(x: CGFloat, w: CGFloat, top: CGFloat, color: NSColor)] = [
        (205, 150, 660, NSColor(white: 0.80, alpha: 1)),
        (385, 254, 690, NSColor(red: 1.0, green: 0.62, blue: 0.20, alpha: 1)),
        (669, 150, 660, NSColor(white: 0.80, alpha: 1)),
    ]
    for p in pedals {
        let rect = NSRect(x: p.x, y: 250, width: p.w, height: p.top - 250)
        let path = NSBezierPath(roundedRect: rect, xRadius: 46, yRadius: 46)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: NSColor(white: 0, alpha: 0.45).cgColor)
        p.color.setFill()
        path.fill()
        ctx.restoreGState()
        // Grip lines
        NSColor(white: 0, alpha: 0.18).setFill()
        for i in 0..<3 {
            NSBezierPath(roundedRect: NSRect(x: p.x + 30, y: 310 + CGFloat(i) * 62, width: p.w - 60, height: 20),
                         xRadius: 10, yRadius: 10).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: "build/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
