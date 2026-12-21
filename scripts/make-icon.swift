// Draws overhear's app icon and writes Support/AppIcon.icns.
// Usage: swift scripts/make-icon.swift   (needs iconutil, part of macOS)
import AppKit

func draw(size: CGFloat) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()
    let s = size / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // Body: the macOS icon grid's rounded square, with a soft shadow.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSColor.black.setFill()
    shape.fill()
    ctx.restoreGState()
    let top = NSColor(srgbRed: 0.33, green: 0.52, blue: 1.0, alpha: 1)
    let bottom = NSColor(srgbRed: 0.42, green: 0.25, blue: 0.86, alpha: 1)
    NSGradient(starting: top, ending: bottom)!.draw(in: shape, angle: -70)
    // A faint sheen on the upper half.
    ctx.saveGState()
    shape.addClip()
    NSGradient(starting: NSColor.white.withAlphaComponent(0.16), ending: NSColor.white.withAlphaComponent(0))!
        .draw(in: NSRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
    ctx.restoreGState()

    // Speech bubble with its tail at the lower left.
    let bubble = NSBezierPath(roundedRect: NSRect(x: 222, y: 318, width: 580, height: 420), xRadius: 160, yRadius: 160)
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: 300, y: 372))
    tail.curve(to: NSPoint(x: 236, y: 236), controlPoint1: NSPoint(x: 296, y: 300), controlPoint2: NSPoint(x: 276, y: 262))
    tail.curve(to: NSPoint(x: 420, y: 330), controlPoint1: NSPoint(x: 320, y: 250), controlPoint2: NSPoint(x: 380, y: 290))
    tail.close()
    bubble.append(tail)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: NSColor.black.withAlphaComponent(0.22).cgColor)
    NSColor.white.setFill()
    bubble.fill()
    ctx.restoreGState()

    // Waveform bars in the bubble, in the body's colours.
    let heights: [CGFloat] = [0.34, 0.66, 1.0, 0.56, 0.82, 0.4]
    let barW: CGFloat = 46, gap: CGFloat = 30, maxH: CGFloat = 250
    let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
    var x = 512 - total / 2
    let midY: CGFloat = 528
    let bars = NSBezierPath()
    for h in heights {
        let bh = maxH * h
        bars.append(NSBezierPath(roundedRect: NSRect(x: x, y: midY - bh / 2, width: barW, height: bh),
                                 xRadius: barW / 2, yRadius: barW / 2))
        x += barW + gap
    }
    ctx.saveGState()
    bars.addClip()
    NSGradient(starting: top, ending: bottom)!.draw(in: NSRect(x: 222, y: 318, width: 580, height: 420), angle: -60)
    ctx.restoreGState()

    img.unlockFocus()
    return img
}

func png(_ img: NSImage, pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try png(draw(size: CGFloat(px)), pixels: px).write(to: set.appendingPathComponent(name))
    }
}
try png(draw(size: 1024), pixels: 1024).write(to: root.appendingPathComponent("Support/AppIcon-1024.png"))
let out = root.appendingPathComponent("Support/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote \(out.path)" : "iconutil failed")
