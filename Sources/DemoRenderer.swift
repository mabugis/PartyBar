import AppKit
import ImageIO

/// Draws the animated previews in the README. macOS can only capture the Touch Bar as still
/// images, so the GIFs are drawn with the app's own frames, layout and timing; the Control
/// Strip ones use a real Touch Bar capture as the background.
///
///     PartyBar --render-demo <out dir> <touch bar capture.png> <segment min px> <segment max px> <crop from px>
///
/// `segment` is the parrot button's grey segment in the capture, and the Control Strip GIF
/// starts at `crop from`.
@MainActor
enum DemoRenderer {
    static let fps: Double = 20
    private static let grey = CGColor(srgbRed: 54 / 255, green: 54 / 255, blue: 54 / 255, alpha: 1)
    private static let pressedGrey = CGColor(srgbRed: 96 / 255, green: 96 / 255, blue: 96 / 255, alpha: 1)

    static func renderAll(to dir: URL, capture captureURL: URL, segment: ClosedRange<Int>, cropFrom: Int) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let source = CGImageSourceCreateWithURL(captureURL as CFURL, nil),
              let capture = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let classic = GifParrots.url(named: GifParrots.classicName).flatMap({ GifParrots.load(url: $0) })
        else { print("Missing capture or parrot.gif"); return }
        let tray = ParrotTint.whiteGlyph(classic)

        // 1. The party on its own.
        let party = partyFrames(seconds: 3)
        writeGIF(party, to: dir.appendingPathComponent("party.gif"))

        // 2. The Control Strip with the white parrot dancing.
        let strip = stripFrames(capture: capture, segment: segment, tray: tray, from: 0, seconds: 1.5)
        let cropped = strip.compactMap { $0.cropping(to: CGRect(x: cropFrom, y: 0, width: $0.width - cropFrom, height: $0.height)) }
        writeGIF(cropped, to: dir.appendingPathComponent("control-strip.gif"))

        // 3. Tap the parrot: the button lights up, then the party fills the bar.
        let idle = stripFrames(capture: capture, segment: segment, tray: tray, from: 0, seconds: 1.5)
        let tap = stripFrames(capture: capture, segment: segment, tray: tray, from: 1.5, seconds: 0.2, pressed: true)
        writeGIF(idle + tap + party, to: dir.appendingPathComponent("tap-to-party.gif"))
        print("Wrote party.gif, control-strip.gif and tap-to-party.gif to \(dir.path)")
    }

    /// A random parade with the ✕, as the full-width party bar shows it (2x pixels).
    static func partyFrames(seconds: Double) -> [CGImage] {
        let bar = CGSize(width: 1004, height: 30)
        let paradeOrigin: CGFloat = 4
        let parade = GifParrots.randomParade(slots: 40, classicChance: 0.5)
        let placements = ParrotView.placements(
            in: CGSize(width: TouchBarController.paradeWidthValue(), height: bar.height),
            parrots: parade.middle, pinnedFirst: parade.first, pinnedLast: parade.last,
            count: .fill, gap: 6, speed: 1)
        let close = TouchBarController.closeImage()

        return (0..<Int(seconds * fps)).compactMap { i in
            guard let ctx = context(width: Int(bar.width * 2), height: Int(bar.height * 2)) else { return nil }
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            ctx.scaleBy(x: 2, y: 2)
            let t = Double(i) / fps
            for placement in placements {
                let image = frame(of: placement.animation, at: t + placement.timeOffset, loop: placement.loopDuration)
                ctx.interpolationQuality = placement.animation.pixelated ? .none : .high
                ctx.draw(image, in: placement.rect.offsetBy(dx: paradeOrigin, dy: 0))
            }
            if let close {
                let size = close.size
                draw(close, in: CGRect(x: bar.width - 30.5 - size.width / 2, y: (bar.height - size.height) / 2,
                                       width: size.width, height: size.height), ctx: ctx)
            }
            return ctx.makeImage()
        }
    }

    /// The real capture with the white tray parrot dancing in its 34 x 20 pt box.
    static func stripFrames(capture: CGImage, segment: ClosedRange<Int>, tray: ParrotAnimation,
                            from start: Double, seconds: Double, pressed: Bool = false) -> [CGImage] {
        let width = capture.width, height = capture.height
        let segmentRect = CGRect(x: segment.lowerBound, y: 0, width: segment.count, height: height)
        let box = CGRect(x: segmentRect.midX - 34, y: CGFloat(height) / 2 - 20, width: 68, height: 40)
        return (0..<Int(seconds * fps)).compactMap { i in
            guard let ctx = context(width: width, height: height) else { return nil }
            ctx.draw(capture, in: CGRect(x: 0, y: 0, width: width, height: height))
            if pressed {
                ctx.setFillColor(pressedGrey)
                ctx.fill(segmentRect)
            } else {
                ctx.setFillColor(grey)
                ctx.fill(box)
            }
            let image = frame(of: tray, at: start + Double(i) / fps, loop: tray.duration)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: aspectFit(image, in: box))
            return ctx.makeImage()
        }
    }

    // MARK: Helpers

    /// The frame a looping animation shows `time` seconds in (same rule as Core Animation's
    /// discrete keyframes with a time offset).
    static func frame(of animation: ParrotAnimation, at time: Double, loop: Double) -> CGImage {
        var t = time.truncatingRemainder(dividingBy: loop)
        if t < 0 { t += loop }
        t *= animation.duration / loop
        var end = 0.0
        for (i, delay) in animation.delays.enumerated() {
            end += delay
            if t < end { return animation.frames[i] }
        }
        return animation.frames[animation.frames.count - 1]
    }

    private static func aspectFit(_ image: CGImage, in box: CGRect) -> CGRect {
        let aspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
        var w = box.width, h = w / aspect
        if h > box.height { h = box.height; w = h * aspect }
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    private static func draw(_ image: NSImage, in rect: CGRect, ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func writeGIF(_ frames: [CGImage], to url: URL) {
        guard !frames.isEmpty,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames.count, nil)
        else { return }
        let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(destination, loop)
        let delay = 1 / fps
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                           kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
        for frame in frames { CGImageDestinationAddImage(destination, frame, frameProps) }
        CGImageDestinationFinalize(destination)
    }
}
