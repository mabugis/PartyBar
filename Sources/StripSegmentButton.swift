import AppKit
import QuartzCore

/// A Control Strip button drawn like the system's own: a flat, square-cornered grey segment
/// (no rounded bezel) that lightens while pressed.
@MainActor
final class StripSegmentButton: NSButton {
    /// Grey of the system's Control Strip buttons, measured from a Touch Bar capture.
    private static let normal = CGColor(srgbRed: 54 / 255, green: 54 / 255, blue: 54 / 255, alpha: 1)
    private static let pressed = CGColor(srgbRed: 96 / 255, green: 96 / 255, blue: 96 / 255, alpha: 1)

    /// How far the grey stops short of each side, leaving a divider like the system's.
    var sideInset: CGFloat = 0 { didSet { needsLayout = true } }

    private let segment = CALayer()
    private var content: NSView?
    private var contentSize: NSSize = .zero
    private var contentLift: CGFloat = 0

    /// Shows `view` at `size`, centred in the button's bounds and raised by `lift` points.
    func setContent(_ view: NSView, size: NSSize, lift: CGFloat = 0) {
        content?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(view)
        content = view
        contentSize = size
        contentLift = lift
        needsLayout = true
    }

    convenience init(target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.target = target
        self.action = action
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title = ""
        // Bordered but transparent: AppKit draws no bezel, yet the whole button stays tappable.
        // (A borderless button with no title or image has nothing in it that accepts a press.)
        isBordered = true
        isTransparent = true
        wantsLayer = true
        segment.backgroundColor = Self.normal
        segment.cornerRadius = 0
        layer?.addSublayer(segment)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        segment.frame = bounds.insetBy(dx: sideInset, dy: 0)
        segment.zPosition = -1   // behind the parrot
        CATransaction.commit()
        let centredY = (bounds.height - contentSize.height) / 2
        content?.frame = NSRect(x: ((bounds.width - contentSize.width) / 2).rounded(),
                                y: centredY + (isFlipped ? -contentLift : contentLift),
                                width: contentSize.width, height: contentSize.height)
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        segment.backgroundColor = flag ? Self.pressed : Self.normal
        CATransaction.commit()
    }
}
