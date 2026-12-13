// Draws the app icon: white ferry on a deep blue squircle. Usage: swift scripts/make-icon.swift out.png
import AppKit

let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: rect, xRadius: 186, yRadius: 186)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor(red: 0.06, green: 0.16, blue: 0.48, alpha: 1).setFill()
squircle.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [NSColor(red: 0.22, green: 0.50, blue: 1.0, alpha: 1), NSColor(red: 0.05, green: 0.15, blue: 0.50, alpha: 1)])!
    .draw(in: squircle, angle: -90)
let name = NSImage(systemSymbolName: "ferry.fill", accessibilityDescription: nil) != nil ? "ferry.fill" : "shippingbox.fill"
let config = NSImage.SymbolConfiguration(pointSize: 400, weight: .semibold).applying(.init(paletteColors: [.white]))
if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let s = symbol.size
    let scale = min(560 / s.width, 560 / s.height)
    let w = s.width * scale, h = s.height * scale
    symbol.draw(in: NSRect(x: (1024 - w) / 2, y: (1024 - h) / 2 - 8, width: w, height: h))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("icon symbol:", name)
