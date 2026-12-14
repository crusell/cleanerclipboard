// CleanerClipboard app icon + logo. Regenerate with: swift design/icon/render.swift [output-dir]
// Copied from CleanerSnap's renderer: same squircle, lighting and white strokes; a raspberry field and one glossy lime card.
// Writes AppIcon.icns, preview.png, logo.png and logo@2x.png next to this script (or into output-dir).
// Draws in a 1024-unit space (y down), body 824x824 per Apple's macOS icon grid.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, a,
    ])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

func squircle(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

extension CGContext {
    func scoped(_ body: () -> Void) { saveGState(); body(); restoreGState() }

    func linear(_ g: CGGradient, _ a: CGPoint, _ b: CGPoint) {
        drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func radial(_ g: CGGradient, _ c: CGPoint, _ r: CGFloat) {
        drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
    }
}

func render(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: s, y: -s)
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -dy * s), blur: blur * s, color: rgb(0x000000, alpha))
    }

    let small = px <= 32       // 16 and 32 px: bolder glyph, no fine detail
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(body, 185.4)

    // Standard macOS icon drop shadow.
    ctx.scoped {
        shadow(10, 22, 0.32)
        ctx.addPath(shape); ctx.setFillColor(rgb(0x6E0B3A)); ctx.fillPath()
    }

    // Body: raspberry, lighter at the top left, with a soft glow and bottom shade.
    ctx.scoped {
        ctx.addPath(shape); ctx.clip()
        ctx.linear(gradient([(0, rgb(0xD8337E)), (0.5, rgb(0xBE1565)), (1, rgb(0x9C0F52))]),
                   CGPoint(x: 140, y: 100), CGPoint(x: 884, y: 924))
        ctx.radial(gradient([(0, rgb(0xFFFFFF, 0.30)), (1, rgb(0xFFFFFF, 0))]), CGPoint(x: 260, y: 130), 620)
        ctx.linear(gradient([(0, rgb(0x4A0626, 0)), (1, rgb(0x4A0626, 0.28))]),
                   CGPoint(x: 0, y: 560), CGPoint(x: 0, y: 924))
        // Glass rim light.
        ctx.addPath(shape); ctx.setLineWidth(small ? 20 : 9); ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.7)), (0.45, rgb(0xFFFFFF, 0.06)), (1, rgb(0xFFFFFF, 0.3))]),
                   CGPoint(x: 0, y: 100), CGPoint(x: 0, y: 924))
    }

    // Two white card outlines on a diagonal (the history) and a lime card in front (the next paste).
    // Drawn in the design's 320-unit tile, mapped onto the body. At 32 px and below: one white card and the lime one.
    let unit = body.width / 320
    func card(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: body.minX + x * unit, y: body.minY + y * unit, width: w * unit, height: h * unit)
    }
    let outlines = small ? [card(60, 70, 170, 120)] : [card(51, 66, 150, 104), card(85, 108, 150, 104)]
    let lime = small ? card(110, 130, 170, 120) : card(113, 144, 162, 116)
    let lw = (small ? 26 : 16) * unit
    let outlineRadius = (small ? 26 : 20) * unit
    let limeRadius = 26 * unit
    // The field shows between the lime card and the outlines it covers.
    let limeGap = 12 * unit

    /// Draws `body` with everything inside `hidden` cut away, so cards in front hide those behind on the gradient.
    func behind(_ hidden: [CGPath], _ body: () -> Void) {
        ctx.scoped {
            // One clip each: overlapping cut-outs in a single even-odd path would show again where they overlap.
            for path in hidden {
                ctx.addRect(CGRect(x: 0, y: 0, width: 1024, height: 1024)); ctx.addPath(path); ctx.clip(using: .evenOdd)
            }
            body()
        }
    }

    let limeShape = squircle(lime, limeRadius)
    let limeClearance = squircle(lime.insetBy(dx: -limeGap, dy: -limeGap), limeRadius + limeGap)
    for (i, rect) in outlines.enumerated() {
        // The card in front of this one hides its far edges, as does the lime card.
        var hidden = [limeClearance]
        if i + 1 < outlines.count { hidden.append(squircle(outlines[i + 1].insetBy(dx: lw / 2, dy: lw / 2), outlineRadius - lw / 2)) }
        behind(hidden) {
            shadow(small ? 0 : 10, small ? 0 : 22, 0.28)
            ctx.setStrokeColor(rgb(0xFFFFFF))
            ctx.addPath(squircle(rect, outlineRadius))
            ctx.setLineWidth(lw); ctx.strokePath()
        }
    }

    // The lime card: glossy, like the other apps' accents.
    ctx.scoped {
        shadow(small ? 0 : 12, small ? 0 : 24, 0.35)
        ctx.addPath(limeShape); ctx.setFillColor(rgb(0xC8F53C)); ctx.fillPath()
    }
    ctx.scoped {
        ctx.addPath(limeShape); ctx.clip()
        ctx.linear(gradient([(0, rgb(0xDDFF73)), (1, rgb(0xAEDC22))]),
                   CGPoint(x: 0, y: lime.minY), CGPoint(x: 0, y: lime.maxY))
        if !small {
            // Specular highlight + rim.
            ctx.scoped {
                let hl = lime.insetBy(dx: 14, dy: 12)
                ctx.addPath(squircle(CGRect(x: hl.minX, y: hl.minY, width: hl.width, height: 60), 26)); ctx.clip()
                ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.6)), (1, rgb(0xFFFFFF, 0))]),
                           CGPoint(x: 0, y: hl.minY), CGPoint(x: 0, y: hl.minY + 60))
            }
            ctx.addPath(limeShape); ctx.setLineWidth(8); ctx.replacePathWithStrokedPath(); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.55)), (0.5, rgb(0xFFFFFF, 0)), (1, rgb(0xFFFFFF, 0.25))]),
                       CGPoint(x: 0, y: lime.minY), CGPoint(x: 0, y: lime.maxY))
        }
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, _ url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
}

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let out = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) : here
let fm = FileManager.default
try fm.createDirectory(at: out, withIntermediateDirectories: true)

// The app has no asset catalog: build AppIcon.icns from a temporary iconset; scripts/bundle.sh copies it.
let iconset = fm.temporaryDirectory.appendingPathComponent("CleanerClipboard-\(getpid())/AppIcon.iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset.deletingLastPathComponent()) }
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        write(render(pt * scale), iconset.appendingPathComponent("icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
    }
}
let icns = out.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
precondition(iconutil.terminationStatus == 0, "iconutil failed")

write(render(1024), out.appendingPathComponent("preview.png"))
// In-app logo (README, About window): 256 pt at 1x and 2x.
write(render(256), out.appendingPathComponent("logo.png"))
write(render(512), out.appendingPathComponent("logo@2x.png"))
print("Wrote AppIcon.icns, preview.png, logo.png and logo@2x.png to \(out.path)")
