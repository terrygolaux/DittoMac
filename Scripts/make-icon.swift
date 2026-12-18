// Draws the Ditto Mac app icon and writes AppIcon.appiconset.
// Usage: swift Scripts/make-icon.swift DittoMac/Assets.xcassets/AppIcon.appiconset
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // macOS icon grid: an 824 pt body centered in 1024, with a soft drop shadow.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 24
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [
        NSColor(calibratedRed: 0.36, green: 0.30, blue: 0.95, alpha: 1),
        NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.98, alpha: 1),
    ])!.draw(in: body, angle: 90 + 25)
    // Gentle top highlight.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Two stacked sheets behind the clipboard, for the history.
    for (offset, alpha) in [(CGFloat(70), CGFloat(0.35)), (CGFloat(35), CGFloat(0.6))] {
        let sheet = NSBezierPath(roundedRect: NSRect(x: 300 + offset, y: 230 + offset, width: 380, height: 470),
                                 xRadius: 48, yRadius: 48)
        NSColor.white.withAlphaComponent(alpha).setFill()
        sheet.fill()
    }

    // Clipboard board.
    let board = NSRect(x: 290, y: 200, width: 400, height: 500)
    NSGraphicsContext.saveGraphicsState()
    let boardShadow = NSShadow()
    boardShadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    boardShadow.shadowOffset = NSSize(width: 0, height: -10)
    boardShadow.shadowBlurRadius = 20
    boardShadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: board, xRadius: 52, yRadius: 52).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Clip.
    let accent = NSColor(calibratedRed: 0.27, green: 0.38, blue: 0.96, alpha: 1)
    accent.setFill()
    NSBezierPath(roundedRect: NSRect(x: 390, y: 655, width: 200, height: 90), xRadius: 30, yRadius: 30).fill()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: 466, y: 700, width: 48, height: 30)).fill()

    // Text lines.
    let lineColor = NSColor(calibratedRed: 0.27, green: 0.38, blue: 0.96, alpha: 0.85)
    for (index, width) in [CGFloat(280), 220, 260, 170].enumerated() {
        lineColor.setFill()
        let y = 560 - CGFloat(index) * 80
        NSBezierPath(roundedRect: NSRect(x: 350, y: y, width: width, height: 34), xRadius: 17, yRadius: 17).fill()
    }
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(pixels: points * scale).write(to: output.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appending(path: "Contents.json"))
print("Wrote \(images.count) images to \(output.path)")
