import AppKit
import QuartzCore

/// A row of dancing parrots. Each parrot is a CALayer running a keyframe animation on its
/// `contents`, so Core Animation plays the frames and the app itself stays idle.
@MainActor
final class ParrotView: NSView {
    enum Count: Equatable {
        case fixed(Int)
        case fill
    }

    /// Fills the middle of the row, in order (cycled if more fit).
    var parrots: [ParrotAnimation] = [] { didSet { setNeedsRebuild() } }
    /// Always shown at the far left / far right, whatever else fits.
    var pinnedFirst: ParrotAnimation? { didSet { setNeedsRebuild() } }
    var pinnedLast: ParrotAnimation? { didSet { setNeedsRebuild() } }
    var count: Count = .fixed(1) { didSet { setNeedsRebuild() } }
    var speed: Double = 1 { didSet { setNeedsRebuild() } }
    var gap: CGFloat = 6

    private let root = CALayer()
    private var version = 0
    private var builtSize: CGSize = .zero
    private var builtVersion = -1

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = root          // layer-hosting view: we own the layer tree
        wantsLayer = true
        root.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Touches go to the button this view sits in.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        rebuildIfNeeded()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setNeedsRebuild()     // restart the dance whenever the bar is shown again
    }

    private func setNeedsRebuild() {
        version += 1
        needsLayout = true
    }

    private func rebuildIfNeeded() {
        let size = bounds.size
        guard size != builtSize || version != builtVersion else { return }
        builtSize = size
        builtVersion = version

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        root.frame = bounds
        root.sublayers?.forEach { $0.removeFromSuperlayer() }

        let scale = window?.backingScaleFactor ?? 2
        let placements = Self.placements(in: size, parrots: parrots, pinnedFirst: pinnedFirst,
                                         pinnedLast: pinnedLast, count: count, gap: gap, speed: speed)
        for placement in placements {
            let animation = placement.animation
            let parrot = CALayer()
            parrot.frame = placement.rect
            parrot.contentsGravity = .resizeAspect
            parrot.contentsScale = scale
            if animation.pixelated { parrot.magnificationFilter = .nearest }
            parrot.contents = animation.frames.first

            if animation.frames.count > 1, let last = animation.frames.last {
                let dance = CAKeyframeAnimation(keyPath: "contents")
                dance.values = animation.frames + [last]
                dance.keyTimes = animation.keyTimes
                dance.calculationMode = .discrete
                dance.duration = placement.loopDuration
                dance.repeatCount = .infinity
                dance.isRemovedOnCompletion = false
                dance.timeOffset = placement.timeOffset
                parrot.add(dance, forKey: "dance")
            }
            root.addSublayer(parrot)
        }
    }

    // MARK: Layout (shared with the README demo renderer)

    struct Placement {
        let animation: ParrotAnimation
        let rect: CGRect
        let loopDuration: Double   // seconds per dance loop at the chosen speed
        let timeOffset: Double     // how far into the loop this parrot starts
    }

    /// Where each parrot goes in a row of `size`: the pinned parrots always get their spots,
    /// the middle takes as many as still fit, and each parrot starts a little behind the one
    /// before it so a wave runs down the line.
    static func placements(in size: CGSize, parrots: [ParrotAnimation], pinnedFirst: ParrotAnimation?,
                           pinnedLast: ParrotAnimation?, count: Count, gap: CGFloat, speed: Double) -> [Placement] {
        let pins = [pinnedFirst, pinnedLast].compactMap { $0 }
        guard !(parrots.isEmpty && pins.isEmpty), size.width > 1, size.height > 1 else { return [] }

        let height = size.height
        let limit: Int
        switch count {
        case .fixed(let n): limit = max(n, 1)
        case .fill: limit = 400
        }

        var middle: [ParrotAnimation] = []
        var used = pins.reduce(CGFloat(0)) { $0 + height * $1.aspect } + gap * CGFloat(max(pins.count - 1, 0))
        while !parrots.isEmpty && pins.count + middle.count < limit {
            let next = parrots[middle.count % parrots.count]
            let needed = used + (pins.isEmpty && middle.isEmpty ? 0 : gap) + height * next.aspect
            if needed > size.width { break }
            used = needed
            middle.append(next)
        }
        var picked = middle
        if let first = pinnedFirst { picked.insert(first, at: 0) }
        if let last = pinnedLast { picked.append(last) }
        if picked.isEmpty { picked = [parrots[0]] }

        let widths = picked.map { min(height * $0.aspect, size.width) }
        let total = widths.reduce(0, +)
        var spacing = gap
        var x: CGFloat
        if count == .fill && picked.count > 1 {
            spacing = (size.width - total) / CGFloat(picked.count)   // spread evenly across the bar
            x = spacing / 2
        } else {
            x = (size.width - total - gap * CGFloat(picked.count - 1)) / 2
        }

        var result: [Placement] = []
        for (i, animation) in picked.enumerated() {
            let loop = animation.duration / max(speed, 0.1)
            let offset = (Double(i) * loop * 0.15).truncatingRemainder(dividingBy: loop)
            result.append(Placement(animation: animation, rect: CGRect(x: x, y: 0, width: widths[i], height: height),
                                    loopDuration: loop, timeOffset: offset))
            x += widths[i] + spacing
        }
        return result
    }
}
