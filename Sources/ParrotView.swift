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

    // MARK: Touches (the party parade only)

    /// Tapped quickly (the parade shuffles).
    var onTap: (() -> Void)?
    /// Hold a parrot to pick it up and drag it along the bar.
    var dragEnabled = true
    /// A new parrot for a middle spot after a drag; nil keeps the dragged one.
    var replacementParrot: (() -> ParrotAnimation?)?
    /// True when a drag starts, false when it ends.
    var onDragChanged: ((Bool) -> Void)?

    private let root = CALayer()
    private var version = 0
    private var builtSize: CGSize = .zero
    private var builtVersion = -1
    private var built: [(placement: Placement, layer: CALayer)] = []
    private var dragged: (index: Int, grabOffset: CGFloat)?
    private var handlesTouches = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = root          // layer-hosting view: we own the layer tree
        wantsLayer = true
        root.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Lets this view take Touch Bar touches itself: a quick tap calls `onTap`, holding a
    /// parrot picks it up for dragging.
    func enableTouches() {
        guard !handlesTouches else { return }
        handlesTouches = true
        allowedTouchTypes = [.direct]
        // One recogniser for both: it starts the moment a finger touches the bar, so a parrot
        // lifts and follows straight away; letting go without moving counts as a tap.
        let touch = NSPressGestureRecognizer(target: self, action: #selector(handleTouch(_:)))
        touch.minimumPressDuration = 0
        touch.allowedTouchTypes = [.direct]
        addGestureRecognizer(touch)
    }

    /// Without `enableTouches()`, touches go to the button this view sits in.
    override func hitTest(_ point: NSPoint) -> NSView? {
        handlesTouches ? super.hitTest(point) : nil
    }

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

        // AppKit keeps the hosted root layer's frame matched to the view; setting it to `bounds`
        // here would move the parrots to the corner of whatever the view sits in.
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        if dragged != nil {           // the parade changed under a held parrot
            dragged = nil
            onDragChanged?(false)
        }

        let placements = Self.placements(in: size, parrots: parrots, pinnedFirst: pinnedFirst,
                                         pinnedLast: pinnedLast, count: count, gap: gap, speed: speed)
        built = placements.map { placement in
            let parrot = CALayer()
            parrot.frame = placement.rect
            parrot.contentsGravity = .resizeAspect
            configure(parrot, with: placement)
            root.addSublayer(parrot)
            return (placement, parrot)
        }
    }

    /// Shows `placement`'s parrot in `layer` and starts its dance.
    private func configure(_ layer: CALayer, with placement: Placement) {
        let animation = placement.animation
        layer.contentsScale = window?.backingScaleFactor ?? 2
        layer.magnificationFilter = animation.pixelated ? .nearest : .linear
        layer.removeAnimation(forKey: "dance")
        layer.contents = animation.frames.first
        if animation.frames.count > 1, let last = animation.frames.last {
            let dance = CAKeyframeAnimation(keyPath: "contents")
            dance.values = animation.frames + [last]
            dance.keyTimes = animation.keyTimes
            dance.calculationMode = .discrete
            dance.duration = placement.loopDuration
            dance.repeatCount = .infinity
            dance.isRemovedOnCompletion = false
            dance.timeOffset = placement.timeOffset
            layer.add(dance, forKey: "dance")
        }
    }

    // MARK: Going dark with the Touch Bar

    /// Switches the parrots off at once and stops their dance (the Touch Bar has turned off),
    /// or brings them back with a fresh dance. No fade: the system stops drawing the Touch Bar
    /// right after it turns off, so the change has to land in the very next frame.
    func setDark(_ dark: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.opacity = dark ? 0 : 1
        root.speed = dark ? 0 : 1   // nothing moves while the bar is off
        CATransaction.commit()
        CATransaction.flush()       // send it now rather than at the end of this run loop pass
        if !dark { setNeedsRebuild() }   // restart the dance from the beginning
    }

    // MARK: Tap and hold-to-drag

    /// Where the current touch started, and whether it has moved far enough to be a drag.
    private var touchStart: CGPoint?
    private var touchMoved = false
    private static let tapSlop: CGFloat = 4   // points a tap may wander

    @objc private func handleTouch(_ recognizer: NSPressGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            touchStart = point
            touchMoved = false
            beginDrag(at: point)
        case .changed:
            if let start = touchStart, abs(point.x - start.x) > Self.tapSlop { touchMoved = true }
            moveDrag(to: point)
        case .ended:
            if touchMoved {
                endDrag(replace: true)    // dropped: a new random parrot in its spot
            } else {
                endDrag(replace: false)   // a tap: settle back, then shuffle the party
                onTap?()
            }
            touchStart = nil
        case .cancelled, .failed:
            endDrag(replace: false)
            touchStart = nil
        default: break
        }
    }

    private func beginDrag(at point: CGPoint) {
        guard dragEnabled, dragged == nil,
              let index = built.firstIndex(where: { abs($0.placement.rect.midX - point.x) <= $0.placement.rect.width / 2 + gap })
        else { return }
        let layer = built[index].layer
        dragged = (index, point.x - layer.position.x)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        layer.zPosition = 10                                    // above its neighbours
        layer.transform = CATransform3DMakeScale(1.15, 1.15, 1) // lifted
        CATransaction.commit()
        onDragChanged?(true)
    }

    private func moveDrag(to point: CGPoint) {
        guard let dragged else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        built[dragged.index].layer.position.x = min(max(point.x - dragged.grabOffset, 0), bounds.width)
        CATransaction.commit()
    }

    /// Lets go: the parrot springs back to its spot. After a drag (`replace`) it comes back as a
    /// new random parrot, unless it's one of the pinned ones (the Bosnian parrot on the left,
    /// the original on the right).
    private func endDrag(replace: Bool) {
        guard let dragged else { return }
        self.dragged = nil
        let index = dragged.index
        let layer = built[index].layer
        let isPinned = (index == 0 && pinnedFirst != nil) || (index == built.count - 1 && pinnedLast != nil)
        if replace, !isPinned, let replacement = replacementParrot?() {
            let old = built[index].placement
            let placement = Placement(animation: replacement, rect: old.rect,
                                      loopDuration: replacement.duration / max(speed, 0.1), timeOffset: 0)
            built[index].placement = placement
            configure(layer, with: placement)
        }
        let home = built[index].placement.rect
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer.position = CGPoint(x: home.midX, y: home.midY)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.zPosition = 0
        CATransaction.commit()
        onDragChanged?(false)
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
