// Gera o ícone do MesaTab: swift scripts/make-icon.swift <pasta.iconset>
import AppKit

let output = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

func roundedRect(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func drawIcon() {
    // Corpo do ícone na grade padrão do macOS (824 de 1024).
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
    NSGradient(starting: NSColor(srgbRed: 0.45, green: 0.30, blue: 0.95, alpha: 1),
               ending: NSColor(srgbRed: 0.20, green: 0.55, blue: 1.00, alpha: 1))!.draw(in: body, angle: 90)

    // Mesa 2, ao fundo.
    NSColor.white.withAlphaComponent(0.30).setFill()
    roundedRect(NSRect(x: 240, y: 560, width: 544, height: 220), 60).fill()

    // Mesa 1, na frente: barra do ⌘+Tab com três apps.
    NSColor.white.withAlphaComponent(0.95).setFill()
    roundedRect(NSRect(x: 172, y: 250, width: 680, height: 280), 70).fill()

    let tiles: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.62, blue: 0.20, alpha: 1),
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.45, alpha: 1),
        NSColor(srgbRed: 0.95, green: 0.30, blue: 0.50, alpha: 1),
    ]
    NSColor(srgbRed: 0.30, green: 0.40, blue: 0.95, alpha: 0.22).setFill()
    roundedRect(NSRect(x: 412, y: 290, width: 200, height: 200), 50).fill()
    for (index, color) in tiles.enumerated() {
        color.setFill()
        roundedRect(NSRect(x: 222 + CGFloat(index) * 210, y: 310, width: 160, height: 160), 40).fill()
    }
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
