// Turns a square logo on a plain light background into a macOS app icon PNG (1024×1024).
// Usage: swift scripts/make-icon-from-image.swift <logo.png|jpg|webp> <out-1024.png>
//
// - Removes the background around the rounded tile (flood fill from the corners), so the corners
//   become transparent.
// - Measures the logo's own corner radius and clips with a smooth rounded rectangle of that radius.
// - Places the tile on Apple's icon grid: 824×824 centred in 1024×1024, with a soft drop shadow.
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[1]),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("usage: swift make-icon-from-image.swift <logo> <out.png>"); exit(2)
}

// 1. Pixels
let w = cg.width, h = cg.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let space = CGColorSpaceCreateDeviceRGB()
let readCtx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
readCtx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
func isLight(_ i: Int) -> Bool { min(px[i * 4], px[i * 4 + 1], px[i * 4 + 2]) > 200 }

// 2. Background = light pixels connected to the image corners
var bg = [Bool](repeating: false, count: w * h)
var stack = [0, w - 1, (h - 1) * w, h * w - 1].filter(isLight)
for s in stack { bg[s] = true }
while let i = stack.popLast() {
    let x = i % w, y = i / w
    for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
        let j = ny * w + nx
        if !bg[j] && isLight(j) { bg[j] = true; stack.append(j) }
    }
}

// 3. Tile bounds (rows/columns containing tile pixels)
var minX = w, minY = h, maxX = -1, maxY = -1
for y in 0..<h { for x in 0..<w where !bg[y * w + x] {
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
} }
let tileW = maxX - minX + 1, tileH = maxY - minY + 1
guard tileW > 0 else { print("no tile found"); exit(1) }

// 4. Corner radius from the 45° inset of each corner (circle corner: inset = r·(1 − 1/√2))
func diagonalInset(_ cx: Int, _ cy: Int, _ dx: Int, _ dy: Int) -> Int {
    var k = 0
    while k < min(tileW, tileH) / 2 {
        let x = cx + dx * k, y = cy + dy * k
        if !bg[y * w + x] { return k }
        k += 1
    }
    return k
}
let insets = [diagonalInset(minX, minY, 1, 1), diagonalInset(maxX, minY, -1, 1),
              diagonalInset(minX, maxY, 1, -1), diagonalInset(maxX, maxY, -1, -1)]
let inset = Double(insets.sorted()[1...2].reduce(0, +)) / 2          // median of four
let radius = inset / (1 - 1 / 2.0.squareRoot())
print("tile \(tileW)×\(tileH) at (\(minX),\(minY)), corner radius ≈ \(Int(radius)) px (\(String(format: "%.1f", 100 * radius / Double(tileW)))% of width)")

// 5. Draw onto Apple's grid
let size = 1024, tileSide: CGFloat = 824
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
let ctx = NSGraphicsContext.current!.cgContext
ctx.interpolationQuality = .high
let tileRect = CGRect(x: (CGFloat(size) - tileSide) / 2, y: (CGFloat(size) - tileSide) / 2, width: tileSide, height: tileSide)
let r = CGFloat(radius) * tileSide / CGFloat(tileW) - 0.5     // a hair inside so no background fringe shows
let path = CGPath(roundedRect: tileRect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: r, cornerHeight: r, transform: nil)

ctx.saveGState()                                              // soft shadow under the tile
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.30).cgColor)
ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()

// CGImage cropping uses top-left origin; our bounds are in the same top-left pixel space as `px`.
let cropped = cg.cropping(to: CGRect(x: minX, y: minY, width: tileW, height: tileH))!
ctx.saveGState()
ctx.addPath(path); ctx.clip()
ctx.draw(cropped, in: tileRect)
ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()

try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("wrote \(args[2])")
