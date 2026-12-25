import AppKit
// Draws the app icon: a glowing bulb.
let out = CommandLine.arguments[1]
func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186).addClip()
    NSGradient(colors: [c(0.10, 0.07, 0.25), c(0.27, 0.12, 0.42)])!.draw(in: body, angle: 90)
    NSGradient(colors: [c(1, 0.72, 0.3, 0.75), c(1, 0.5, 0.3, 0)])!
        .draw(fromCenter: NSPoint(x: 512, y: 575), radius: 0, toCenter: NSPoint(x: 512, y: 575), radius: 430, options: [])
    NSGradient(colors: [c(1, 0.96, 0.78), c(1, 0.70, 0.28)])!
        .draw(in: NSBezierPath(ovalIn: NSRect(x: 342, y: 405, width: 340, height: 340)), angle: -90)
    c(1, 0.70, 0.28).setFill()
    NSBezierPath(roundedRect: NSRect(x: 432, y: 372, width: 160, height: 90), xRadius: 24, yRadius: 24).fill()
    for (i, w) in [160.0, 160, 90].enumerated() {
        c(0.93, 0.90, 1, 0.95 - Double(i) * 0.15).setFill()
        NSBezierPath(roundedRect: NSRect(x: 512 - w / 2, y: 322 - Double(i) * 46, width: w, height: 30), xRadius: 15, yRadius: 15).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! png(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try! png(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
