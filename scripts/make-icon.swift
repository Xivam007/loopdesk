// Draws Loopdesk's 1024×1024 app icon PNG. Usage: swift scripts/make-icon.swift out.png
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824×824 tile centred, corner radius ≈ 185.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Soft drop shadow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(tilePath); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()

// Gradient background: deep violet → magenta → warm orange.
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let colors = [NSColor(red: 0.20, green: 0.10, blue: 0.55, alpha: 1).cgColor,
              NSColor(red: 0.78, green: 0.18, blue: 0.62, alpha: 1).cgColor,
              NSColor(red: 1.00, green: 0.60, blue: 0.22, alpha: 1).cgColor] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 150, y: 924), end: CGPoint(x: 874, y: 100), options: [])

// Three stacked "screens" (back to front) suggesting desktops.
func screen(_ r: CGRect, alpha: CGFloat) {
    let p = CGPath(roundedRect: r, cornerWidth: 48, cornerHeight: 48, transform: nil)
    ctx.addPath(p); ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor); ctx.fillPath()
}
screen(CGRect(x: 300, y: 560, width: 460, height: 260), alpha: 0.16)
screen(CGRect(x: 250, y: 470, width: 520, height: 300), alpha: 0.24)
let front = CGRect(x: 200, y: 260, width: 624, height: 380)
screen(front, alpha: 0.95)

// Play triangle inside a circular loop arrow on the front screen.
let c = CGPoint(x: front.midX, y: front.midY)
ctx.setStrokeColor(NSColor(red: 0.62, green: 0.16, blue: 0.62, alpha: 1).cgColor)
ctx.setLineWidth(26); ctx.setLineCap(.round)
ctx.addArc(center: c, radius: 120, startAngle: .pi * 0.15, endAngle: .pi * 1.85, clockwise: false)
ctx.strokePath()
// Arrow head at the arc end.
let endAngle = CGFloat.pi * 1.85
let tip = CGPoint(x: c.x + 120 * cos(endAngle), y: c.y + 120 * sin(endAngle))
ctx.setFillColor(NSColor(red: 0.62, green: 0.16, blue: 0.62, alpha: 1).cgColor)
ctx.move(to: CGPoint(x: tip.x + 46, y: tip.y + 8))
ctx.addLine(to: CGPoint(x: tip.x - 20, y: tip.y + 44))
ctx.addLine(to: CGPoint(x: tip.x - 10, y: tip.y - 40))
ctx.closePath(); ctx.fillPath()
// Triangle.
ctx.setFillColor(NSColor(red: 0.95, green: 0.42, blue: 0.30, alpha: 1).cgColor)
ctx.move(to: CGPoint(x: c.x - 38, y: c.y - 62))
ctx.addLine(to: CGPoint(x: c.x - 38, y: c.y + 62))
ctx.addLine(to: CGPoint(x: c.x + 66, y: c.y))
ctx.closePath(); ctx.fillPath()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
