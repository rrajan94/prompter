// Draws the app icon. Run `make icon` after changing it.
// Usage: swift make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

/// Drawn on a 1024-point canvas with the origin at the top left.
func draw(_ c: CGContext, small: Bool) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // Shadow offsets ignore the flipped transform, so negative is down.
    c.saveGState()
    let px = c.ctm.a
    c.setShadow(offset: CGSize(width: 0, height: -10 * px), blur: 24 * px, color: color(0x000000, 0.3))
    c.addPath(shape); c.setFillColor(color(0x8A8FD0)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(shape); c.clip()
    c.drawLinearGradient(gradient([color(0x3F7BEA), color(0x9A8FE0), color(0xF29DB8)]),
                         start: CGPoint(x: 100, y: 800), end: CGPoint(x: 924, y: 220), options: [
                            .drawsBeforeStartLocation, .drawsAfterEndLocation])

    // The panel hangs from the top edge and flares into it, like the notch.
    let l: CGFloat = small ? 212 : 284, r = 1024 - l, top: CGFloat = 100, bottom: CGFloat = small ? 760 : 748
    let flare: CGFloat = small ? 1 : 36, radius: CGFloat = 96
    let p = CGMutablePath()
    p.move(to: CGPoint(x: l - flare, y: top))
    p.addQuadCurve(to: CGPoint(x: l, y: top + flare), control: CGPoint(x: l, y: top))
    p.addArc(tangent1End: CGPoint(x: l, y: bottom), tangent2End: CGPoint(x: r, y: bottom), radius: radius)
    p.addArc(tangent1End: CGPoint(x: r, y: bottom), tangent2End: CGPoint(x: r, y: top), radius: radius)
    p.addLine(to: CGPoint(x: r, y: top + flare))
    p.addQuadCurve(to: CGPoint(x: r + flare, y: top), control: CGPoint(x: r, y: top))
    p.closeSubpath()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -18 * px), blur: 50 * px, color: color(0x1A1440, 0.45))
    c.addPath(p); c.setFillColor(color(0x0B0B0F)); c.fillPath()
    c.restoreGState()

    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: CGColor) {
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                         cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
        c.setFillColor(fill); c.fillPath()
    }
    let white: UInt32 = 0xFFFFFF, amber: UInt32 = 0xFFB53D
    if small {
        bar(300, 270, 424, 92, color(white, 0.4))
        bar(300, 430, 250, 108, color(white))
        bar(590, 430, 134, 108, color(amber))
        bar(300, 606, 300, 92, color(white, 0.4))
    } else {
        bar(344, 236, 270, 50, color(white, 0.28))
        c.addPath(CGPath(roundedRect: CGRect(x: 312, y: 342, width: 400, height: 132),
                         cornerWidth: 38, cornerHeight: 38, transform: nil))
        c.setFillColor(color(white, 0.16)); c.fillPath()
        bar(344, 376, 204, 64, color(white))
        bar(576, 376, 104, 64, color(amber))
        bar(344, 530, 336, 50, color(white, 0.5))
        bar(344, 632, 190, 50, color(white, 0.28))
    }
    c.restoreGState()
}

try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = points * scale
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(n))
        c.scaleBy(x: CGFloat(n) / 1024, y: -CGFloat(n) / 1024)
        draw(c, small: n <= 64)
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: out.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
