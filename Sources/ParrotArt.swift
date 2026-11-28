import AppKit

/// One looping animation: the built-in parrot or a GIF the user dropped in.
struct ParrotAnimation {
    var frames: [CGImage]
    var delays: [Double]      // seconds each frame stays on screen
    var pixelated: Bool       // scale up with nearest-neighbour (keeps pixel-art GIFs crisp)

    var duration: Double { max(delays.reduce(0, +), 0.001) }

    var aspect: CGFloat {
        guard let first = frames.first, first.height > 0 else { return 1 }
        return CGFloat(first.width) / CGFloat(first.height)
    }

    /// Start time of each frame as a fraction of the loop, plus a final 1.0.
    var keyTimes: [NSNumber] {
        var t = 0.0
        var out: [NSNumber] = []
        for d in delays {
            out.append(NSNumber(value: t / duration))
            t += d
        }
        out.append(1)
        return out
    }
}

/// An original cartoon parrot drawn with Core Graphics. Each frame moves the head around a
/// small circle (the party dance), bounces the body and shifts the hue around the rainbow.
enum ParrotArt {
    /// Design units. The parrot is drawn in a 60 x 60 box, which is also the pixel size of a
    /// 30 pt Touch Bar image on its 2x screen.
    static let canvas: CGFloat = 60

    static func builtInAnimation(frameCount: Int = 10, pixels: Int = 60) -> ParrotAnimation {
        let frames = (0..<frameCount).compactMap { render(frame: $0, of: frameCount, pixels: pixels) }
        return ParrotAnimation(frames: frames, delays: Array(repeating: 0.05, count: frames.count), pixelated: false)
    }

    static func render(frame i: Int, of n: Int, pixels: Int) -> CGImage? {
        guard let ctx = makeContext(pixels) else { return nil }
        let k = CGFloat(pixels) / canvas
        ctx.scaleBy(x: k, y: k)
        draw(in: ctx, phase: Double(i) / Double(max(n, 1)))
        return ctx.makeImage()
    }

    /// App icon: a parrot on a rounded, dark party-purple tile. With `parrot` (a party parrot
    /// GIF frame) it rises from the bottom of the tile; otherwise the drawn parrot is used.
    static func renderIcon(pixels: Int, parrot: CGImage? = nil) -> CGImage? {
        guard let ctx = makeContext(pixels) else { return nil }
        let s = CGFloat(pixels)
        let inset = s * 0.09
        let tile = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
        ctx.addPath(CGPath(roundedRect: tile, cornerWidth: tile.width * 0.22, cornerHeight: tile.width * 0.22, transform: nil))
        ctx.clip()
        let colors = [rgb(0.24, 0.08, 0.40), rgb(0.06, 0.02, 0.14)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: .zero, options: [])
        }
        if let parrot {
            // The party parrot's bust is cut flat at the bottom, so it stands on the tile's edge.
            let aspect = CGFloat(parrot.width) / CGFloat(max(parrot.height, 1))
            var height = tile.height * 0.80
            var width = height * aspect
            if width > tile.width * 0.88 {
                width = tile.width * 0.88
                height = width / aspect
            }
            ctx.interpolationQuality = .high
            ctx.draw(parrot, in: CGRect(x: tile.midX - width / 2, y: tile.minY, width: width, height: height))
            return ctx.makeImage()
        }
        ctx.translateBy(x: tile.minX + tile.width * 0.07, y: tile.minY + tile.height * 0.06)
        let k = tile.width * 0.86 / canvas
        ctx.scaleBy(x: k, y: k)
        draw(in: ctx, phase: 0.3)
        return ctx.makeImage()
    }

    // MARK: Drawing

    static func draw(in ctx: CGContext, phase p: Double) {
        let t = p * 2 * .pi
        let hue = p

        let body = hsb(hue, 0.78, 1.0)
        let dark = hsb(hue + 0.04, 0.88, 0.70)
        let belly = hsb(hue + 0.10, 0.42, 1.0)
        let crest = hsb(hue + 0.20, 0.85, 1.0)
        let face = hsb(hue, 0.10, 1.0)
        let ink = rgb(0.09, 0.06, 0.12)
        let beakTop = rgb(1.0, 0.84, 0.40)
        let beakLow = rgb(0.85, 0.62, 0.24)
        let feet = rgb(0.98, 0.55, 0.32)

        let bx = 1.8 * CGFloat(cos(t))                 // body sway
        let squash = 1 + 0.05 * CGFloat(sin(2 * t))    // body bounce
        let head = CGPoint(x: 33 + 4.5 * CGFloat(cos(t)), y: 38 + 3.0 * CGFloat(sin(t)))  // head circles
        let hx = head.x, hy = head.y

        // Tail
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 16 + bx, y: 18))
        tail.addLine(to: CGPoint(x: 3 + bx * 0.4, y: 5))
        tail.addLine(to: CGPoint(x: 9 + bx * 0.4, y: 2.5))
        tail.addLine(to: CGPoint(x: 22 + bx, y: 12))
        tail.closeSubpath()
        fillStroke(ctx, tail, dark, ink)

        // Feet
        fillStroke(ctx, ellipse(23, 5.5, 7, 4), feet, ink, width: 1.2)
        fillStroke(ctx, ellipse(31, 5.5, 7, 4), feet, ink, width: 1.2)

        // Body, belly, wing
        let bodyH = 28 * squash
        fillStroke(ctx, CGPath(ellipseIn: CGRect(x: 10 + bx, y: 7, width: 30, height: bodyH), transform: nil), body, ink)
        fill(ctx, CGPath(ellipseIn: CGRect(x: 23 + bx, y: 9, width: 14, height: 19 * squash), transform: nil), belly)
        fillStroke(ctx, ellipse(19 + bx, 7 + bodyH * 0.55, 13, 21, rotation: -0.45), dark, ink, width: 1.3)

        // Crest, drawn before the head so the head covers the roots
        for (dx, dy, rot) in [(-7.0, 9.0, 0.75), (-3.0, 11.0, 0.35), (2.0, 11.5, 0.0)] as [(CGFloat, CGFloat, CGFloat)] {
            fillStroke(ctx, ellipse(hx + dx, hy + dy, 5, 11, rotation: rot), crest, ink, width: 1.3)
        }

        // Head, face patch, blush
        fillStroke(ctx, CGPath(ellipseIn: CGRect(x: hx - 12.5, y: hy - 12, width: 25, height: 24), transform: nil), body, ink)
        fill(ctx, ellipse(hx + 5, hy + 1.5, 11, 11), face)
        fill(ctx, ellipse(hx + 0.5, hy - 5, 6, 3.5), CGColor(srgbRed: 1, green: 0.45, blue: 0.6, alpha: 0.55))

        // Beak: lower half, then the hooked upper half
        let lower = CGMutablePath()
        lower.move(to: CGPoint(x: hx + 9, y: hy - 1))
        lower.addQuadCurve(to: CGPoint(x: hx + 14.5, y: hy - 4.5), control: CGPoint(x: hx + 13, y: hy - 1.5))
        lower.addQuadCurve(to: CGPoint(x: hx + 9, y: hy - 7), control: CGPoint(x: hx + 12, y: hy - 7.5))
        lower.closeSubpath()
        fillStroke(ctx, lower, beakLow, ink, width: 1.3)

        let upper = CGMutablePath()
        upper.move(to: CGPoint(x: hx + 8, y: hy + 6))
        upper.addQuadCurve(to: CGPoint(x: hx + 18, y: hy - 5), control: CGPoint(x: hx + 19, y: hy + 5))
        upper.addQuadCurve(to: CGPoint(x: hx + 12, y: hy - 1.5), control: CGPoint(x: hx + 15, y: hy - 1))
        upper.addLine(to: CGPoint(x: hx + 8, y: hy - 1))
        upper.closeSubpath()
        fillStroke(ctx, upper, beakTop, ink, width: 1.3)

        // Eye with a sparkle
        fill(ctx, ellipse(hx + 4.5, hy + 3, 5, 5.5), ink)
        fill(ctx, ellipse(hx + 5.5, hy + 4.2, 1.8, 1.8), rgb(1, 1, 1))
    }

    // MARK: Export (used by build.sh and for previewing the art)

    static func exportFrames(to dir: URL, frameCount: Int = 10, pixels: Int = 120) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let frames = (0..<frameCount).compactMap { render(frame: $0, of: frameCount, pixels: pixels) }
        for (i, frame) in frames.enumerated() {
            writePNG(frame, to: dir.appendingPathComponent(String(format: "frame_%02d.png", i)))
        }
        // One strip with every frame side by side on a Touch Bar-black background
        if let strip = makeContext(width: pixels * frames.count, height: pixels) {
            strip.setFillColor(rgb(0, 0, 0))
            strip.fill(CGRect(x: 0, y: 0, width: pixels * frames.count, height: pixels))
            for (i, frame) in frames.enumerated() {
                strip.draw(frame, in: CGRect(x: i * pixels, y: 0, width: pixels, height: pixels))
            }
            if let image = strip.makeImage() { writePNG(image, to: dir.appendingPathComponent("strip.png")) }
        }
    }

    /// Every frame of `animation` side by side on a solid background (for previewing).
    static func exportStrip(_ animation: ParrotAnimation, background: CGColor, to url: URL, pixels: Int = 60) {
        let frames = animation.frames
        guard !frames.isEmpty, let strip = makeContext(width: pixels * frames.count, height: pixels) else { return }
        strip.setFillColor(background)
        strip.fill(CGRect(x: 0, y: 0, width: pixels * frames.count, height: pixels))
        for (i, frame) in frames.enumerated() {
            strip.draw(frame, in: CGRect(x: i * pixels, y: 0, width: pixels, height: pixels))
        }
        if let image = strip.makeImage() { writePNG(image, to: url) }
    }

    static func exportIconset(to dir: URL, parrot: CGImage? = nil) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                if let image = renderIcon(pixels: base * scale, parrot: parrot) { writePNG(image, to: dir.appendingPathComponent(name)) }
            }
        }
    }

    // MARK: Helpers

    private static func makeContext(_ pixels: Int) -> CGContext? {
        makeContext(width: pixels, height: pixels)
    }

    private static func makeContext(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.setShouldAntialias(true)
        ctx?.interpolationQuality = .high
        return ctx
    }

    private static func writePNG(_ image: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    private static func hsb(_ h: Double, _ s: CGFloat, _ b: CGFloat) -> CGColor {
        var hue = h.truncatingRemainder(dividingBy: 1)
        if hue < 0 { hue += 1 }
        return NSColor(hue: CGFloat(hue), saturation: s, brightness: b, alpha: 1).cgColor
    }

    private static func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, rotation: CGFloat = 0) -> CGPath {
        var transform = CGAffineTransform(translationX: cx, y: cy).rotated(by: rotation)
        return CGPath(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), transform: &transform)
    }

    private static func fill(_ ctx: CGContext, _ path: CGPath, _ color: CGColor) {
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()
    }

    private static func fillStroke(_ ctx: CGContext, _ path: CGPath, _ color: CGColor, _ ink: CGColor, width: CGFloat = 1.6) {
        fill(ctx, path, color)
        ctx.addPath(path)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }
}
