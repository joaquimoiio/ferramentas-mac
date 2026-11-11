// Gera o ícone do Faxina: swift scripts/make-icon.swift <pasta.iconset>
import AppKit

let output = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

func roundedRect(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

/// Brilho de 4 pontas (o "limpinho").
func sparkle(center: NSPoint, radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    let inner = radius * 0.22
    for index in 0..<8 {
        let angle = CGFloat(index) * .pi / 4 + .pi / 2
        let length = index % 2 == 0 ? radius : inner
        let point = NSPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
        index == 0 ? path.move(to: point) : path.line(to: point)
    }
    path.close()
    return path
}

func drawIcon() {
    let body = roundedRect(NSRect(x: 100, y: 100, width: 824, height: 824), 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor.black.setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(srgbRed: 0.05, green: 0.60, blue: 0.55, alpha: 1),
               ending: NSColor(srgbRed: 0.35, green: 0.85, blue: 0.55, alpha: 1))!.draw(in: body, angle: 90)

    // Vassoura inclinada: cabo + escova.
    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: 470, yBy: 470)
    transform.rotate(byDegrees: -35)
    transform.concat()
    NSColor.white.withAlphaComponent(0.95).setFill()
    roundedRect(NSRect(x: -28, y: -40, width: 56, height: 400), 28).fill()
    let brush = NSBezierPath()
    brush.move(to: NSPoint(x: -90, y: -40))
    brush.line(to: NSPoint(x: 90, y: -40))
    brush.line(to: NSPoint(x: 150, y: -300))
    brush.line(to: NSPoint(x: -150, y: -300))
    brush.close()
    NSColor(srgbRed: 1.0, green: 0.80, blue: 0.30, alpha: 1).setFill()
    brush.fill()
    NSColor(srgbRed: 0.85, green: 0.55, blue: 0.15, alpha: 1).setStroke()
    for x in stride(from: -100.0, through: 100.0, by: 50.0) {
        let line = NSBezierPath()
        line.move(to: NSPoint(x: x * 0.6, y: -70))
        line.line(to: NSPoint(x: x, y: -290))
        line.lineWidth = 10
        line.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()

    NSColor.white.setFill()
    sparkle(center: NSPoint(x: 720, y: 720), radius: 110).fill()
    NSColor.white.withAlphaComponent(0.85).setFill()
    sparkle(center: NSPoint(x: 780, y: 470), radius: 60).fill()
    sparkle(center: NSPoint(x: 560, y: 790), radius: 45).fill()
}

let sizes: [(Int, String)] = [
    (16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"),
    (128, "128x128"), (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"),
    (512, "512x512"), (1024, "512x512@2x"),
]

for (pixels, name) in sizes {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(output)/icon_\(name).png"))
}
