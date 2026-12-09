// Auto-detect size: scan the whole glass, then crop to what's on it.
//
// Paper and the scanner lid are the same white, so a document's edge only shows as a faint shadow
// line, a few levels darker than the lid. Averaged down a whole column (or along a whole row) that
// line stands out clearly. Documents sit in the glass's corner guide (the top-left of the scan), so
// only their right and bottom edges need finding; the size found is then snapped to the nearest
// standard paper size. Photos can be anywhere and have strong edges, so they're cropped to the
// bounding box of everything that isn't lid.

import CoreGraphics
import Foundation
import ImageIO

enum AutoSizeMode { case document, photo }

/// The page cropped to what's on the glass (re-encoded as JPEG), with a description of the size,
/// or nil to keep the page as scanned (nothing found, or it already fills the glass).
func autoCropped(_ jpeg: Data, dpi: Int, mode: AutoSizeMode) -> (data: Data, size: String)? {
    guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let found = detectContent(in: image, dpi: dpi, mode: mode),
          let cropped = image.cropping(to: found.rect) else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cropped, [kCGImageDestinationLossyCompressionQuality: 0.92,
                                               kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return (data as Data, found.size)
}

/// The area to keep, in pixels with the origin at the top left, and a description such as "A5".
func detectContent(in image: CGImage, dpi: Int, mode: AutoSizeMode) -> (rect: CGRect, size: String)? {
    let w = image.width, h = image.height
    guard w > 100, h > 100,
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
          let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    // Memory row 0 is the top of the image.
    let pixels = UnsafeBufferPointer(start: base, count: w * h)
    let profiles = Profiles(pixels: pixels, width: w, height: h)
    let inch = Double(dpi)
    let glass = (w: Double(w) / inch, h: Double(h) / inch)

    switch mode {
    case .document:
        // Right edge, then bottom edge within that width, then the right edge again within that height.
        var right = w, bottom = h
        for _ in 0..<2 {
            right = profiles.lastDeparture(columns: true, span: 0..<bottom, drop: 2.5, minRun: 1) ?? w
            bottom = profiles.lastDeparture(columns: false, span: 0..<right, drop: 2.5, minRun: 1) ?? h
        }
        let found = (w: Double(right) / inch, h: Double(bottom) / inch)
        guard found.w > 1, found.h > 1 else { return nil }
        let (size, name) = snapToPaperSize(found, glass: glass)
        let cw = min(w, Int((size.w * inch).rounded())), ch = min(h, Int((size.h * inch).rounded()))
        // Already the whole glass (or within a millimetre or two of it): keep the scan as it is.
        if cw >= w - Int(inch * 0.05) && ch >= h - Int(inch * 0.05) { return nil }
        return (CGRect(x: 0, y: 0, width: cw, height: ch), name)

    case .photo:
        var box = (left: 0, top: 0, right: w, bottom: h)
        for _ in 0..<2 {
            let rows = box.top..<box.bottom, cols = box.left..<box.right
            box.right = profiles.lastDeparture(columns: true, span: rows, drop: 6, minRun: 4) ?? box.right
            box.left = profiles.firstDeparture(columns: true, span: rows, drop: 6, minRun: 4) ?? box.left
            box.bottom = profiles.lastDeparture(columns: false, span: cols, drop: 6, minRun: 4) ?? box.bottom
            box.top = profiles.firstDeparture(columns: false, span: cols, drop: 6, minRun: 4) ?? box.top
        }
        let pad = Int(inch * 0.02)
        let rect = CGRect(x: max(0, box.left - pad), y: max(0, box.top - pad),
                          width: min(w, box.right + pad) - max(0, box.left - pad),
                          height: min(h, box.bottom + pad) - max(0, box.top - pad))
        guard rect.width > inch * 0.75, rect.height > inch * 0.75,
              rect.width * rect.height < Double(w * h) * 0.97 else { return nil }
        return (rect, String(format: "%.1f × %.1f in", rect.width / inch, rect.height / inch))
    }
}

/// Average brightness down columns and along rows.
private struct Profiles {
    let pixels: UnsafeBufferPointer<UInt8>
    let width: Int, height: Int

    func column(_ x: Int, rows: Range<Int>) -> Double {
        var sum = 0, n = 0
        for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 2) { sum += Int(pixels[y * width + x]); n += 1 }
        return n == 0 ? 255 : Double(sum) / Double(n)
    }

    func row(_ y: Int, columns: Range<Int>) -> Double {
        var sum = 0, n = 0
        let start = y * width
        for x in stride(from: columns.lowerBound, to: columns.upperBound, by: 2) { sum += Int(pixels[start + x]); n += 1 }
        return n == 0 ? 255 : Double(sum) / Double(n)
    }

    func profile(columns: Bool, span: Range<Int>) -> [Double] {
        columns ? (0..<width).map { column($0, rows: span) } : (0..<height).map { row($0, columns: span) }
    }

    /// The lid's brightness: the brightest level that a good stretch of the profile reaches.
    private func lidLevel(_ p: [Double]) -> Double {
        let sorted = p.sorted()
        return sorted[Int(Double(sorted.count) * 0.9)]
    }

    /// One past the last index (counting from the far edge) that's darker than the lid by `drop`,
    /// for `minRun` indices in a row. Nil if the whole profile is lid.
    func lastDeparture(columns: Bool, span: Range<Int>, drop: Double, minRun: Int) -> Int? {
        guard !span.isEmpty else { return nil }
        let p = profile(columns: columns, span: span)
        let threshold = lidLevel(p) - drop
        var run = 0
        for i in stride(from: p.count - 1, through: 0, by: -1) {
            run = p[i] < threshold ? run + 1 : 0
            if run >= minRun { return min(p.count, i + minRun) }
        }
        return nil
    }

    /// The first index (from the near edge) that's darker than the lid by `drop` for `minRun` in a row.
    func firstDeparture(columns: Bool, span: Range<Int>, drop: Double, minRun: Int) -> Int? {
        guard !span.isEmpty else { return nil }
        let p = profile(columns: columns, span: span)
        let threshold = lidLevel(p) - drop
        var run = 0
        for i in 0..<p.count {
            run = p[i] < threshold ? run + 1 : 0
            if run >= minRun { return i - minRun + 1 }
        }
        return nil
    }
}

/// Picks the smallest standard paper size that holds what was found (allowing a little for the
/// edge being found slightly inside the paper), cut to the glass. If none fits within 0.6 inches,
/// keeps the size found with a small margin.
private func snapToPaperSize(_ found: (w: Double, h: Double), glass: (w: Double, h: Double))
    -> (size: (w: Double, h: Double), name: String) {
    let metric = Locale.current.measurementSystem != .us
    let sizes: [(String, Double, Double)] = (metric
        ? [("A4", 8.27, 11.69), ("B5", 6.93, 9.84), ("A5", 5.83, 8.27), ("A6", 4.13, 5.83)]
        : [("Letter", 8.5, 11.0), ("Legal", 8.5, 14.0), ("Statement", 5.5, 8.5)])
        + [("5 × 7 in", 5.0, 7.0), ("6 × 4 in", 4.0, 6.0), ("DL envelope", 4.33, 8.66)]
    let slack = 0.08, most = 0.6
    var best: (size: (w: Double, h: Double), name: String, area: Double)?
    for (name, a, b) in sizes {
        for (sw, sh) in [(a, b), (b, a)] {
            let size = (w: min(sw, glass.w), h: min(sh, glass.h))
            guard size.w >= found.w - slack, size.h >= found.h - slack,
                  size.w - found.w <= most, size.h - found.h <= most else { continue }
            let area = size.w * size.h
            if best == nil || area < best!.area { best = (size, name, area) }
        }
    }
    if let best { return (best.size, best.name) }
    let size = (w: min(glass.w, found.w + 0.05), h: min(glass.h, found.h + 0.05))
    return (size, String(format: "%.1f × %.1f in", size.w, size.h))
}
