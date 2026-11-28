import AppKit
import QuartzCore

/// The animated menu bar icon. The parrot's frames act as a mask over a layer filled with the
/// menu bar's text colour (white on a dark menu bar, black on a light one), and Core Animation
/// plays the frames, so no timer runs in the app (swapping status item images costs ~5% CPU).
@MainActor
final class MenuBarParrotView: NSView {
    private let fill = CALayer()
    private let glyph = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = fill          // layer-hosting view
        wantsLayer = true
        glyph.contentsGravity = .resizeAspect
        fill.mask = glyph
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks go to the status item button underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ animation: ParrotAnimation, speed: Double) {
        glyph.removeAllAnimations()
        glyph.contents = animation.frames.first
        if animation.frames.count > 1, let last = animation.frames.last {
            let dance = CAKeyframeAnimation(keyPath: "contents")
            dance.values = animation.frames + [last]
            dance.keyTimes = animation.keyTimes
            dance.calculationMode = .discrete
            dance.duration = animation.duration / max(speed, 0.1)
            dance.repeatCount = .infinity
            dance.isRemovedOnCompletion = false
            glyph.add(dance, forKey: "dance")
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        glyph.frame = fill.bounds
        glyph.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        var color = NSColor.white.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.labelColor.withAlphaComponent(1).cgColor
        }
        fill.backgroundColor = color
    }
}
