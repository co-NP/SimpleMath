// Draws the app icon and writes an .iconset folder. Usage: swift make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.17, blue: 0.24, alpha: 1),
                        NSColor(srgbRed: 0.07, green: 0.07, blue: 0.11, alpha: 1)])!.draw(in: path, angle: -90)
    NSColor(white: 1, alpha: 0.08).setStroke(); path.lineWidth = s * 0.006; path.stroke()

    let para = NSMutableParagraphStyle(); para.alignment = .center
    let font = NSFont(name: "Times New Roman Italic", size: s * 0.5) ?? .systemFont(ofSize: s * 0.5)
    let glyph = NSAttributedString(string: "∑", attributes: [
        .font: NSFont(name: "Times New Roman", size: s * 0.56) ?? font,
        .foregroundColor: NSColor(srgbRed: 1, green: 0.78, blue: 0.36, alpha: 1), .paragraphStyle: para])
    let gs = glyph.size()
    glyph.draw(at: NSPoint(x: (s - gs.width) / 2 - s * 0.03, y: (s - gs.height) / 2 + s * 0.01))
    let x = NSAttributedString(string: "x", attributes: [
        .font: font.withSize(s * 0.2), .foregroundColor: NSColor(white: 0.95, alpha: 1)])
    x.draw(at: NSPoint(x: s * 0.62, y: s * 0.22))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
