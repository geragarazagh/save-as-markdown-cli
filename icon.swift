// Save as Markdown's icon: one sign, «#», the mark a Markdown heading starts with and the first character of every file
// the app saves («# Title»), its right leg carried on into an arrow down: the text set down into a file (his pick
// 2026-11-29, variant 1 of three drafts). Opus 5.5, 2026-11-29.
//
// Every number comes from somewhere:
// - The family grid of his apps (STT, HoldQ): drawn on the old 824 px plate (100..924) scaled to the 1024 canvas; the
//   mark 576 tall from ink to ink, the line 64 with round caps and joins; ink #1C1C1E on light, white on dark.
// - The hash itself is Apple's: San Francisco's «#» (SF Pro Regular outline, measured 2026-11-29 with CoreText): legs
//   leaning 10.6° (dx/dy 0.187), the bars at 32.15 % and 68.8 % of the glyph's height, the legs a third of the height
//   apart (0.334), the bars running 0.22 of the height past each leg.
// - The arrow: a chevron at ±45° to the leg, as SF Symbols draw arrows, the head as wide as the hash's legs are apart;
//   the right leg runs on below the left one until the gap between the arms' ends and the lower bar equals the counter
//   inside the hash; the hash is sized so hash + arrow fill the 576 (both solved in init, the values printed).
// - Centred by the ink's bounding box on both axes. Measured 2026-11-29 on the 1024 picture: the ink's centroid sits
//   5 px right of the centre and 20 px above it (the two bars weigh more than the arrow), i.e. 2 % high, where the
//   eye puts the optical centre anyway, so no correction.
// Usage: icon <dir> writes <dir>/light.png and <dir>/dark.png (1024, transparent; the plate is the system's own fill,
// written into icon.json by ./build); icon <dir> toolbar writes the Safari toolbar glyphs.

import AppKit

struct Mark {
    let w: CGFloat = 64                       // line
    let lean: CGFloat = 0.187                 // dx per dy of SF's legs
    var h: CGFloat = 0                        // hash height, ink to ink
    var segs: [(CGPoint, CGPoint)] = []
    var tip = CGPoint.zero
    var arms: [CGPoint] = []

    init(total: CGFloat = 576) {
        // Two unknowns, two conditions: the hash's height h and the arrow's drop d (how far the tip runs below the left
        // leg's end) are solved so that hash + drop fill the 576, and the gap between the arms' ends and the lower bar
        // equals the counter inside the hash (legs apart minus the line), so the arrow sits as far from the bars as the
        // bars sit from each other's legs. The head is as wide as the legs are apart.
        let L0 = 0.334 / (2 * sin(CGFloat.pi / 4))                 // arm length in h units
        var d: CGFloat = 0
        for _ in 0..<60 {
            h = total - d
            build(L: L0 * h, e: d)
            let armTop = arms.map(\.y).max()! + w / 2, barBottom = 0.3215 * h - w / 2
            let gap = barBottom - armTop, counter = 0.334 * h - w
            d += (counter - gap) * 0.5                               // a lower tip opens the gap
        }
    }

    mutating func build(L: CGFloat, e: CGFloat) {
        let r = w / 2
        let yTop = h - r, yBot = r                                  // leg centre lines, hash's own frame (0 = its bottom ink)
        let x0: CGFloat = 0                                         // left leg's bottom centre
        func legX(_ base: CGFloat, _ y: CGFloat) -> CGFloat { base + lean * (y - yBot) }
        let gapX = 0.334 * h
        let left = (CGPoint(x: legX(x0, yBot), y: yBot), CGPoint(x: legX(x0, yTop), y: yTop))
        // Right leg: from the top down past yBot by e, ending in the tip.
        let tipY = yBot - e
        let rTop = CGPoint(x: legX(x0 + gapX, yTop), y: yTop)
        tip = CGPoint(x: legX(x0 + gapX, tipY), y: tipY)
        let right = (tip, rTop)
        var bars: [(CGPoint, CGPoint)] = []
        for f in [0.3215, 0.688] as [CGFloat] {
            let y = f * h
            let over = 0.22 * h
            bars.append((CGPoint(x: legX(x0, y) - over, y: y), CGPoint(x: legX(x0 + gapX, y) + over, y: y)))
        }
        segs = [left, right] + bars
        // Chevron arms at ±45° to the leg, pointing back up the leg.
        let up = atan2(1, lean)                                     // direction up the leg
        arms = [up - .pi / 4, up + .pi / 4].map { CGPoint(x: tip.x + L * cos($0), y: tip.y + L * sin($0)) }
    }

    /// The ink's box in the mark's own frame.
    var box: CGRect {
        var pts = segs.flatMap { [$0.0, $0.1] } + arms + [tip]
        pts = pts.flatMap { p in [CGPoint(x: p.x - w / 2, y: p.y - w / 2), CGPoint(x: p.x + w / 2, y: p.y + w / 2)] }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    func stroke(_ c: CGContext) {
        c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round)
        for (a, b) in segs { c.move(to: a); c.addLine(to: b) }
        c.move(to: arms[0]); c.addLine(to: tip); c.addLine(to: arms[1])
        c.strokePath()
    }
}

/// Draws the mark into a square of `px` pixels, its 1024-canvas geometry scaled; plate units 824 -> canvas `px`.
func render(px: Int, ink: CGColor, plateScale: Bool = true, fill: CGFloat = 576) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let m = Mark()
    let b = m.box
    if plateScale {
        c.scaleBy(x: CGFloat(px) / 824, y: CGFloat(px) / 824); c.translateBy(x: -100, y: -100)
        c.translateBy(x: 512 - b.midX, y: 512 - b.midY)
    } else {
        // Toolbar glyph: the mark fills `fill` of the square's height.
        let k = CGFloat(px) * fill / b.height
        c.translateBy(x: CGFloat(px) / 2, y: CGFloat(px) / 2); c.scaleBy(x: k, y: k); c.translateBy(x: -b.midX, y: -b.midY)
    }
    c.setStrokeColor(ink)
    m.stroke(c)
    return rep
}

func save(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let out = CommandLine.arguments[1]
if CommandLine.arguments.count > 2, CommandLine.arguments[2] == "toolbar" {
    // Safari's own glyph greys (dark #DEDEDE on #272727, measured 2026-11-29), the blue channel a little above the
    // others so Safari does not read the picture as a template and tint it in the accent colour.
    for (t, ink) in [("dark", CGColor(srgbRed: 0xDE / 255, green: 0xDE / 255, blue: 0xE3 / 255, alpha: 1)),
                     ("light", CGColor(srgbRed: 0x3A / 255, green: 0x3A / 255, blue: 0x40 / 255, alpha: 1))] {
        // Safari draws toolbar items in a 16 pt box; SF Symbols of the bar stand about 14.5 pt tall in it.
        for px in [16, 19, 32, 38] { save(render(px: px, ink: ink, plateScale: false, fill: 0.86), "\(out)/toolbar-\(t)-\(px).png") }
    }
} else {
    let m = Mark()
    let counter = 0.334 * m.h - m.w
    let armTop = m.arms.map(\.y).max()! + m.w / 2, barBottom = 0.3215 * m.h - m.w / 2
    FileHandle.standardError.write("hash h \(m.h), box \(m.box), counter \(counter), arm-to-bar gap \(barBottom - armTop)\n".data(using: .utf8)!)
    save(render(px: 1024, ink: CGColor(srgbRed: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255, alpha: 1)), "\(out)/light.png")
    save(render(px: 1024, ink: CGColor(gray: 1, alpha: 1)), "\(out)/dark.png")
}
