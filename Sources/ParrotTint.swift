import CoreGraphics

/// Turns a colourful parrot into a white glyph that matches the system's white Touch Bar
/// icons: bright body → solid white, black outline and eye → see-through, mid-tones (the beak)
/// → half see-through. Only alpha carries the shape, so the frames also work as menu bar
/// template images.
enum ParrotTint {
    static func whiteGlyph(_ animation: ParrotAnimation) -> ParrotAnimation {
        var copy = animation
        let white = animation.frames.map { whiteGlyph($0) ?? $0 }
        // The see-through outline leaves an empty rim; trim it so the glyph sits snugly.
        let box = GifParrots.visibleBounds(of: white)
        copy.frames = white.map { frame in box.flatMap { frame.cropping(to: $0) } ?? frame }
        return copy
    }

    static func whiteGlyph(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = ctx.data else { return nil }

        let px = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            let alpha = Double(px[i + 3]) / 255
            guard alpha > 0 else { continue }
            // Brightest channel of the un-premultiplied colour: the party colours are all ~1,
            // the outline ~0, so the glyph doesn't flicker as the parrot cycles hues.
            let value = Double(max(px[i], px[i + 1], px[i + 2])) / 255 / alpha
            let coverage = min(max((value - 0.25) / 0.55, 0), 1)
            let out = UInt8((alpha * coverage * 255).rounded())
            px[i] = out; px[i + 1] = out; px[i + 2] = out; px[i + 3] = out   // premultiplied white
        }
        return ctx.makeImage()
    }
}
