// Renders the MarkView app icon into an .iconset folder.
// usage: swift scripts/make-icon.swift build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.098
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225

    // Soft shadow
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    let body = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGradient(colors: [NSColor(calibratedRed: 0.17, green: 0.36, blue: 0.93, alpha: 1),
                        NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.86, alpha: 1)])!
        .draw(in: body, angle: -60)
    NSGraphicsContext.restoreGraphicsState()

    // Paper sheet
    let paper = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.15)
    let paperPath = NSBezierPath(roundedRect: paper, xRadius: paper.width * 0.08, yRadius: paper.width * 0.08)
    NSColor.white.withAlphaComponent(0.97).setFill()
    paperPath.fill()

    // "M↓" glyph
    let font = NSFont.systemFont(ofSize: paper.width * 0.42, weight: .heavy)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(calibratedRed: 0.20, green: 0.27, blue: 0.80, alpha: 1),
        .kern: -paper.width * 0.02,
    ]
    let str = NSAttributedString(string: "M↓", attributes: attrs)
    let size = str.size()
    str.draw(at: NSPoint(x: paper.midX - size.width / 2, y: paper.maxY - paper.height * 0.12 - size.height))

    // Text lines
    NSColor(calibratedWhite: 0.78, alpha: 1).setFill()
    let lineH = paper.height * 0.045
    for (i, w) in [0.78, 0.62, 0.72, 0.48].enumerated() {
        let y = paper.minY + paper.height * 0.12 + CGFloat(i) * lineH * 2.1
        let r = NSRect(x: paper.minX + paper.width * 0.11, y: y, width: paper.width * 0.78 * w, height: lineH)
        NSBezierPath(roundedRect: r, xRadius: lineH / 2, yRadius: lineH / 2).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
print("wrote \(out.path)")
