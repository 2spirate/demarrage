import AppKit
// Dessine les images de l'icône dans le dossier donné. Appelé par build.sh.
let dossier = CommandLine.arguments[1]
for (nom, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                  ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = CGFloat(px), cadre = NSRect(x: c * 0.1, y: c * 0.1, width: c * 0.8, height: c * 0.8)
    let fond = NSBezierPath(roundedRect: cadre, xRadius: c * 0.18, yRadius: c * 0.18)
    NSGradient(starting: NSColor(red: 0.10, green: 0.62, blue: 0.52, alpha: 1), ending: NSColor(red: 0.04, green: 0.36, blue: 0.42, alpha: 1))!.draw(in: fond, angle: -90)
    let config = NSImage.SymbolConfiguration(pointSize: c * 0.42, weight: .semibold).applying(.init(paletteColors: [.white]))
    let s = NSImage(systemSymbolName: "power", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    s.draw(in: NSRect(x: (c - s.size.width) / 2, y: (c - s.size.height) / 2, width: s.size.width, height: s.size.height))
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dossier)/icon_\(nom).png"))
}
