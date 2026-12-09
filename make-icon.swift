// Draws PushScan's icon (1024×1024 PNG): a page with a glowing scan line on a blue tile.
// Usage: swift make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// Tile: macOS icon grid (824pt body, ~185pt corner), soft drop shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0x1F5FD1)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x4FA3FF), rgb(0x1E56C8)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
ctx.restoreGState()

// Page with a folded corner.
let page = CGRect(x: 282, y: 210, width: 460, height: 600)
let fold: CGFloat = 110
let pagePath = CGMutablePath()
pagePath.move(to: CGPoint(x: page.minX + 28, y: page.minY))
pagePath.addLine(to: CGPoint(x: page.maxX - 28, y: page.minY))
pagePath.addQuadCurve(to: CGPoint(x: page.maxX, y: page.minY + 28), control: CGPoint(x: page.maxX, y: page.minY))
pagePath.addLine(to: CGPoint(x: page.maxX, y: page.maxY - fold))
pagePath.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY))
pagePath.addLine(to: CGPoint(x: page.minX + 28, y: page.maxY))
pagePath.addQuadCurve(to: CGPoint(x: page.minX, y: page.maxY - 28), control: CGPoint(x: page.minX, y: page.maxY))
pagePath.addLine(to: CGPoint(x: page.minX, y: page.minY + 28))
pagePath.addQuadCurve(to: CGPoint(x: page.minX + 28, y: page.minY), control: CGPoint(x: page.minX, y: page.minY))
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x0A2A6B, 0.45))
ctx.addPath(pagePath); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()
// Folded corner flap.
let flap = CGMutablePath()
flap.move(to: CGPoint(x: page.maxX - fold, y: page.maxY))
flap.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY - fold + 16))
flap.addQuadCurve(to: CGPoint(x: page.maxX - fold + 16, y: page.maxY - fold), control: CGPoint(x: page.maxX - fold, y: page.maxY - fold))
flap.addLine(to: CGPoint(x: page.maxX, y: page.maxY - fold))
flap.closeSubpath()
ctx.addPath(flap); ctx.setFillColor(rgb(0xD5E3F7)); ctx.fillPath()

// Text lines: already-scanned (above the beam) are crisp blue, the rest pale.
let beamY: CGFloat = 470
let lineWidths: [CGFloat] = [250, 330, 300, 340, 220, 320, 280, 190]
for (i, w) in lineWidths.enumerated() {
    let y = page.maxY - 150 - CGFloat(i) * 56
    let r = CGRect(x: page.minX + 60, y: y, width: w, height: 22)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 11, cornerHeight: 11, transform: nil))
    ctx.setFillColor(y > beamY ? rgb(0x2D6FE0, 0.85) : rgb(0xB9C6D8, 0.7))
    ctx.fillPath()
}

// Scan beam: a wide soft glow plus a bright core, running a little past the page edges.
let beamX0 = page.minX - 40, beamX1 = page.maxX + 40
ctx.saveGState()
let glow = CGGradient(colorsSpace: cs, colors: [rgb(0x34F5C5, 0), rgb(0x34F5C5, 0.55), rgb(0x34F5C5, 0)] as CFArray, locations: [0, 0.5, 1])!
ctx.addPath(pagePath); ctx.clip()
ctx.drawLinearGradient(glow, start: CGPoint(x: 0, y: beamY - 70), end: CGPoint(x: 0, y: beamY + 70), options: [])
ctx.restoreGState()
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 30, color: rgb(0x34F5C5, 1))
let core = CGRect(x: beamX0, y: beamY - 9, width: beamX1 - beamX0, height: 18)
ctx.addPath(CGPath(roundedRect: core, cornerWidth: 9, cornerHeight: 9, transform: nil))
ctx.setFillColor(rgb(0xE9FFF8)); ctx.fillPath()
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
