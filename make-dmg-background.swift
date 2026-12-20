// Draws the background for the DMG window: a paper airplane flying a dotted loop-the-loop from
// PushScan's icon to the Applications folder, in the app icon's blues and mint.
//
//   swift make-dmg-background.swift <out.png> [scale] [--preview]
//
// The window is 640 × 400 points. make-dmg.sh draws it at 1x and 2x and joins them into one TIFF.
// With --preview it also draws the two icons and their names where Finder will put them, to check
// the layout without building a DMG.

import AppKit

let args = CommandLine.arguments
guard args.count > 1 else { print("usage: swift make-dmg-background.swift <out.png> [scale] [--preview]"); exit(1) }
let out = args[1]
let scale = args.count > 2 ? Double(args[2]) ?? 1 : 1
let preview = args.contains("--preview")

let width = 640.0, height = 400.0
// Where make-dmg.sh tells Finder to put the icons (their centres), and the icon size.
let appCentre = CGPoint(x: 160, y: 175), applicationsCentre = CGPoint(x: 480, y: 175)
let iconSize = 128.0

let blue = NSColor(srgbRed: 0.18, green: 0.42, blue: 0.86, alpha: 1)
let lightBlue = NSColor(srgbRed: 0.30, green: 0.63, blue: 1.00, alpha: 1)
let mint = NSColor(srgbRed: 0.50, green: 0.94, blue: 0.85, alpha: 1)
let ink = NSColor(srgbRed: 0.12, green: 0.16, blue: 0.27, alpha: 1)
let grey = NSColor(srgbRed: 0.43, green: 0.46, blue: 0.52, alpha: 1)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: width, height: height)
NSGraphicsContext.saveGraphicsState()
let gc = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = gc
let cg = gc.cgContext
// Work top-down, like Finder's icon positions.
cg.translateBy(x: 0, y: height)
cg.scaleBy(x: 1, y: -1)

// Sky: pale blue at the top fading to white.
let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                     colors: [NSColor(srgbRed: 0.90, green: 0.95, blue: 1.0, alpha: 1).cgColor,
                              NSColor.white.cgColor] as CFArray, locations: [0, 0.75])!
cg.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: height), options: [.drawsAfterEndLocation])

// A couple of soft clouds.
func cloud(_ x: Double, _ y: Double, _ s: Double) {
    cg.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
    for (dx, dy, r) in [(0.0, 0.0, 14.0), (16, -6, 18), (34, 0, 13), (18, 4, 14)] {
        cg.fillEllipse(in: CGRect(x: x + dx * s - r * s, y: y + dy * s - r * s, width: 2 * r * s, height: 2 * r * s))
    }
}
cloud(70, 48, 0.9)
cloud(540, 36, 0.7)
cloud(410, 330, 0.6)

// The flight path: a gentle arc from the app to the folder with one loop-the-loop in the middle.
let start = CGPoint(x: 236, y: 190), end = CGPoint(x: 392, y: 132)
func smoothstep(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
func flight(_ u: Double) -> CGPoint {
    let x = start.x + (end.x - start.x) * u
    // Climbs, then levels off so it glides gently down into the folder.
    let y = start.y + (end.y - start.y) * u - 42 * sin(Double.pi * u)
    let theta = 2 * Double.pi * smoothstep((u - 0.30) / 0.36)
    let r = 25.0
    return CGPoint(x: x + r * sin(theta), y: y - r * (1 - cos(theta)))
}
let steps = 400
let trail = CGMutablePath()
trail.move(to: flight(0))
for i in 1...steps where Double(i) / Double(steps) <= 0.84 { trail.addLine(to: flight(Double(i) / Double(steps))) }
cg.saveGState()
cg.addPath(trail)
cg.setLineWidth(2.4)
cg.setLineCap(.round)
cg.setLineDash(phase: 0, lengths: [0.1, 7])
cg.setStrokeColor(lightBlue.withAlphaComponent(0.75).cgColor)
cg.strokePath()
cg.restoreGState()

// The paper airplane at the end of the path, nose along the direction of flight.
let tip = flight(1), before = flight(0.985)
let angle = atan2(tip.y - before.y, tip.x - before.x)
// Apple's paper plane symbol (as in Mail and Messages), solid blue like the app icon, so the fold
// shows as a white line. It's rendered at the full pixel size so it stays sharp, and turned a further
// 45° because the symbol itself points up and to the right.
let config = NSImage.SymbolConfiguration(pointSize: 46 * scale, weight: .semibold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [blue]))
let plane = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
let planeSize = CGSize(width: plane.size.width / scale, height: plane.size.height / scale)
var proposed = CGRect(origin: .zero, size: plane.size)
let planeImage = plane.cgImage(forProposedRect: &proposed, context: nil, hints: nil)!
let back = 19.0   // from the nose back to the middle of the plane
cg.saveGState()
cg.translateBy(x: tip.x - back * cos(angle), y: tip.y - back * sin(angle))
cg.rotate(by: angle + Double.pi / 4)
cg.scaleBy(x: 1, y: -1)   // images draw the right way up in an unflipped space
cg.setShadow(offset: CGSize(width: 0, height: -4), blur: 8, color: blue.withAlphaComponent(0.35).cgColor)
cg.interpolationQuality = .high
cg.draw(planeImage, in: CGRect(x: -planeSize.width / 2, y: -planeSize.height / 2, width: planeSize.width, height: planeSize.height))
cg.restoreGState()

// The words.
func centred(_ text: String, y: Double, font: NSFont, colour: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: style])
    // NSString drawing wants an unflipped context, so flip back around this line.
    cg.saveGState()
    cg.translateBy(x: 0, y: height)
    cg.scaleBy(x: 1, y: -1)
    attributed.draw(in: CGRect(x: 0, y: height - y - font.pointSize * 1.3, width: width, height: font.pointSize * 1.5))
    cg.restoreGState()
}
centred("Drag PushScan onto Applications", y: 302, font: .systemFont(ofSize: 17, weight: .semibold), colour: ink)
centred("The first time you open it, macOS may ask you to allow it in System Settings → Privacy & Security.",
        y: 334, font: .systemFont(ofSize: 11.5), colour: grey)

if preview {
    func icon(_ image: NSImage, _ name: String, at centre: CGPoint) {
        let rect = CGRect(x: centre.x - iconSize / 2, y: centre.y - iconSize / 2, width: iconSize, height: iconSize)
        cg.saveGState()
        cg.translateBy(x: 0, y: height)
        cg.scaleBy(x: 1, y: -1)
        image.draw(in: CGRect(x: rect.minX, y: height - rect.maxY, width: iconSize, height: iconSize))
        cg.restoreGState()
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let label = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: ink, .paragraphStyle: style])
        cg.saveGState()
        cg.translateBy(x: 0, y: height)
        cg.scaleBy(x: 1, y: -1)
        label.draw(in: CGRect(x: centre.x - 80, y: height - (rect.maxY + 22), width: 160, height: 18))
        cg.restoreGState()
    }
    let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    if let app = NSImage(contentsOf: here.appendingPathComponent("icon-1024.png")) { icon(app, "PushScan", at: appCentre) }
    let folder = NSWorkspace.shared.icon(forFile: "/Applications")
    icon(folder, "Applications", at: applicationsCentre)
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
