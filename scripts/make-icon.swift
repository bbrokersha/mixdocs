// Renders Mixdocs's app icon into Mixdocs/Resources/Assets.xcassets/AppIcon.appiconset.
// Usage: swift scripts/make-icon.swift
import AppKit

let outDir = URL(fileURLWithPath: "Mixdocs/Resources/Assets.xcassets/AppIcon.appiconset")

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 body, centered, continuous-ish corners.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.225
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()

    // Background gradient.
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let colors = [NSColor(srgbRed: 0.16, green: 0.20, blue: 0.42, alpha: 1).cgColor,
                  NSColor(srgbRed: 0.05, green: 0.06, blue: 0.13, alpha: 1).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])

    // Three mixer faders.
    let knobs: [CGFloat] = [0.68, 0.38, 0.55]
    let meterColors: [NSColor] = [.systemGreen, .systemYellow, .systemPink]
    let trackW = body.width * 0.07
    let trackH = body.height * 0.58
    let spacing = body.width * 0.22
    let y0 = body.midY - trackH / 2
    for (i, k) in knobs.enumerated() {
        let x = body.midX + CGFloat(i - 1) * spacing
        let track = CGRect(x: x - trackW / 2, y: y0, width: trackW, height: trackH)
        ctx.addPath(CGPath(roundedRect: track, cornerWidth: trackW / 2, cornerHeight: trackW / 2, transform: nil))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.16).cgColor); ctx.fillPath()
        // Filled part (level).
        let fill = CGRect(x: track.minX, y: track.minY, width: trackW, height: trackH * k)
        ctx.addPath(CGPath(roundedRect: fill, cornerWidth: trackW / 2, cornerHeight: trackW / 2, transform: nil))
        ctx.setFillColor(meterColors[i].cgColor); ctx.fillPath()
        // Knob.
        let kw = body.width * 0.17, kh = body.width * 0.085
        let knob = CGRect(x: x - kw / 2, y: y0 + trackH * k - kh / 2, width: kw, height: kh)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.015, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.addPath(CGPath(roundedRect: knob, cornerWidth: kh / 2, cornerHeight: kh / 2, transform: nil))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
        ctx.restoreGState()
    }
    // Subtle top highlight.
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
    ctx.setLineWidth(max(1, s * 0.004)); ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try! render(size: px).write(to: outDir.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(base)x\(base)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: outDir.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon images")
