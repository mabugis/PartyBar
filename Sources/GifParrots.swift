import AppKit
import ImageIO

/// The party parrot GIF collection in ~/Library/Application Support/PartyBar/Parrots/
/// (filled by fetch-parrots.sh from cultofthepartyparrot.com, plus anything the user adds).
enum GifParrots {
    /// The original Party Parrot: always the rightmost parrot, and favoured in the random middle.
    static let classicName = "parrot.gif"
    /// The Bosnian flag parrot: always the leftmost parrot.
    static let leftName = "bosniaandherzegovinaparrot.gif"

    /// One line-up: two permanent parrots around a random middle.
    struct Parade {
        var first: ParrotAnimation?
        var middle: [ParrotAnimation]
        var last: ParrotAnimation?
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PartyBar/Parrots", isDirectory: true)
    }

    static func ensureFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private static let extensions: Set<String> = ["gif", "png", "apng", "webp"]

    static func fileURLs() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func url(named name: String) -> URL? {
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A fresh random parade. The Bosnian parrot is pinned first and the original parrot last.
    /// Each of the `slots` in between is the original parrot with probability `classicChance`,
    /// otherwise a random parrot from the rest of the collection (no repeats until all are used).
    static func randomParade(slots: Int, classicChance: Double) -> Parade {
        let classic = url(named: classicName)
        let left = url(named: leftName)
        let pinned: Set<String> = [classicName, leftName]
        let pool = fileURLs().filter { !pinned.contains($0.lastPathComponent) }.shuffled()

        var cache: [URL: ParrotAnimation] = [:]
        func animation(_ url: URL) -> ParrotAnimation? {
            if let hit = cache[url] { return hit }
            let loaded = load(url: url)
            cache[url] = loaded
            return loaded
        }

        var middle: [ParrotAnimation] = []
        var nextFromPool = 0
        for _ in 0..<max(slots, 0) {
            var pick: URL?
            if let classic, pool.isEmpty || Double.random(in: 0..<1) < classicChance {
                pick = classic
            } else if !pool.isEmpty {
                pick = pool[nextFromPool % pool.count]
                nextFromPool += 1
            }
            if let pick, let parrot = animation(pick) { middle.append(parrot) }
        }
        return Parade(first: left.flatMap(animation), middle: middle, last: classic.flatMap(animation))
    }

    /// One random parrot for a middle spot: the original with probability `classicChance`,
    /// otherwise any parrot except the two pinned ones.
    static func randomParrot(classicChance: Double) -> ParrotAnimation? {
        let classic = url(named: classicName)
        if let classic, Double.random(in: 0..<1) < classicChance { return load(url: classic) }
        let pinned: Set<String> = [classicName, leftName]
        guard let pick = fileURLs().filter({ !pinned.contains($0.lastPathComponent) }).randomElement()
        else { return classic.flatMap { load(url: $0) } }
        return load(url: pick)
    }

    /// Decodes every frame, trims the empty margins so the parrot fills the full bar height,
    /// and shrinks it to Touch Bar height so hundreds of parrots stay light.
    static func load(url: URL, maxHeight: Int = 60) -> ParrotAnimation? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var raw: [CGImage] = []
        var delays: [Double] = []
        for i in 0..<min(CGImageSourceGetCount(source), 300) {
            guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            raw.append(image)
            delays.append(delay(source, i))
        }
        guard !raw.isEmpty else { return nil }
        // One crop box for all frames, so the dance doesn't jitter.
        let box = visibleBounds(of: raw)
        let frames = raw.map { frame in
            shrink(box.flatMap { frame.cropping(to: $0) } ?? frame, toHeight: maxHeight)
        }
        return ParrotAnimation(frames: frames, delays: delays, pixelated: true)
    }

    /// Smallest rectangle (pixels, top-left origin) holding every visible pixel of every frame,
    /// or nil if there's nothing to trim.
    static func visibleBounds(of frames: [CGImage]) -> CGRect? {
        guard let first = frames.first, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = first.width, height = first.height
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data
        else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)

        var minX = width, minY = height, maxX = -1, maxY = -1
        for frame in frames {
            ctx.clear(canvas)
            ctx.draw(frame, in: canvas)
            for y in 0..<height {          // bitmap rows run top to bottom
                let row = y * width * 4
                for x in 0..<width where px[row + x * 4 + 3] > 16 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        if minX == 0 && minY == 0 && maxX == width - 1 && maxY == height - 1 { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    private static func shrink(_ image: CGImage, toHeight target: Int) -> CGImage {
        guard image.height > target else { return image }   // small GIFs are scaled up crisply by the layer
        let width = max(1, Int((Double(image.width) * Double(target) / Double(image.height)).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: target, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: target))
        return ctx.makeImage() ?? image
    }

    private static func delay(_ source: CGImageSource, _ i: Int) -> Double {
        let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
        let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let png = props?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let value = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
            ?? (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
            ?? (png?[kCGImagePropertyAPNGDelayTime] as? Double)
            ?? 0.1
        // Browsers treat tiny delays as 0.1 s; do the same so GIFs play at their usual speed.
        return value < 0.02 ? 0.1 : value
    }
}
