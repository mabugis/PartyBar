import AppKit

extension NSTouchBarItem.Identifier {
    static let partyStrip = NSTouchBarItem.Identifier("local.partybar.controlStrip")
    static let partyParade = NSTouchBarItem.Identifier("local.partybar.parade")
    static let partyClose = NSTouchBarItem.Identifier("local.partybar.close")
}

/// Where the parade's parrots come from.
enum ParadeSource {
    case builtIn(ParrotAnimation)            // the drawn parrot, repeated
    case random(classicChance: Double)       // GIF collection: Bosnia left, original right, random middle
}

/// Puts a small dancing parrot in the Control Strip. Tapping it fills the whole Touch Bar with
/// a fresh random parade; the ✕ on the right brings the normal Touch Bar back, and tapping the
/// parade itself reshuffles it.
@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {
    static let closeWidth: CGFloat = 44
    static let stripButtonWidth: CGFloat = 64

    private let stripItem = NSCustomTouchBarItem(identifier: .partyStrip)
    private let stripParrot = ParrotView()
    private let paradeParrots = ParrotView()
    private var paradeWidth: NSLayoutConstraint?
    private var started = false

    private var source: ParadeSource?
    private var count: ParrotView.Count = .fill
    private var nextParade: GifParrots.Parade?   // prepared in the background so taps are instant
    private var ticket = 0                       // bumps on settings changes to drop stale prefetches

    /// Seconds between automatic reshuffles while the party is showing (0 = off).
    var autoShuffleInterval: TimeInterval = 0 { didSet { restartAutoShuffle() } }
    private var autoShuffleTimer: Timer?
    private var isPartying = false

    private lazy var partyBar: NSTouchBar = {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [.partyParade, .partyClose]
        return bar
    }()

    func start() {
        guard TouchBarPrivate.isAvailable, !started else { return }
        started = true

        let button = StripSegmentButton(target: self, action: #selector(party))
        button.sideInset = 0.5   // makes the dividers 5 px wide, like the system's
        button.translatesAutoresizingMaskIntoConstraints = false
        stripParrot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(stripParrot)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.stripButtonWidth),
            button.heightAnchor.constraint(equalToConstant: 30),
            stripParrot.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            stripParrot.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            // About the size of the system's Control Strip glyphs, centred in the button.
            stripParrot.widthAnchor.constraint(equalToConstant: 34),
            stripParrot.heightAnchor.constraint(equalToConstant: 20),
        ])
        stripItem.view = button

        // Our own ✕ on the right replaces the system close box on the left.
        TouchBarPrivate.showCloseBoxWhenFrontmost(false)
        TouchBarPrivate.addSystemTrayItem(stripItem)
        TouchBarPrivate.setControlStripPresence(.partyStrip, true)

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(refreshPresence), name: name, object: nil)
        }
    }

    func stop() {
        guard started else { return }
        isPartying = false
        restartAutoShuffle()
        TouchBarPrivate.minimize(partyBar)
        TouchBarPrivate.setControlStripPresence(.partyStrip, false)
        TouchBarPrivate.removeSystemTrayItem(stripItem)
        started = false
    }

    func apply(strip: ParrotAnimation, source: ParadeSource, count: ParrotView.Count, speed: Double) {
        stripParrot.parrots = [strip]
        stripParrot.count = .fixed(1)
        stripParrot.speed = speed
        paradeParrots.count = count
        paradeParrots.speed = speed
        self.source = source
        self.count = count
        ticket += 1
        nextParade = nil
        showNewParade()
    }

    @objc func party() {
        guard started else { return }
        showNewParade()
        paradeWidth?.constant = Self.paradeWidthValue()
        TouchBarPrivate.present(partyBar, placement: 1, tray: .partyStrip)
        isPartying = true
        restartAutoShuffle()
    }

    @objc func calmDown() {
        guard started else { return }
        isPartying = false
        restartAutoShuffle()   // stops it
        TouchBarPrivate.minimize(partyBar)
        TouchBarPrivate.setControlStripPresence(.partyStrip, true)
    }

    /// New random line-up now; the auto-shuffle countdown starts over.
    @objc func shuffle() {
        showNewParade()
        restartAutoShuffle()
    }

    private func restartAutoShuffle() {
        autoShuffleTimer?.invalidate()
        autoShuffleTimer = nil
        guard isPartying, autoShuffleInterval > 0 else { return }
        let timer = Timer(timeInterval: autoShuffleInterval, target: self,
                          selector: #selector(shuffle), userInfo: nil, repeats: false)
        timer.tolerance = min(1, autoShuffleInterval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        autoShuffleTimer = timer
    }

    @objc private func refreshPresence() {
        guard started else { return }
        TouchBarPrivate.setControlStripPresence(.partyStrip, true)
    }

    // MARK: Parade

    /// How many random parrots go between the two permanent ones.
    private var randomSlots: Int {
        switch count {
        case .fixed(let n): return max(n - 2, 0)
        case .fill: return 40   // more than fit; the view uses as many as there's room for
        }
    }

    private func makeParade() -> GifParrots.Parade {
        switch source {
        case .builtIn(let parrot)?:
            return GifParrots.Parade(first: nil, middle: [parrot], last: nil)
        case .random(let chance)?:
            return GifParrots.randomParade(slots: randomSlots, classicChance: chance)
        case nil:
            return GifParrots.Parade(first: nil, middle: [], last: nil)
        }
    }

    private func showNewParade() {
        let parade = nextParade ?? makeParade()
        nextParade = nil
        paradeParrots.pinnedFirst = parade.first
        paradeParrots.pinnedLast = parade.last
        paradeParrots.parrots = parade.middle
        prefetchNextParade()
    }

    private func prefetchNextParade() {
        guard case .random(let chance)? = source else { return }
        let slots = randomSlots
        let myTicket = ticket
        Task.detached(priority: .utility) {
            let parade = GifParrots.randomParade(slots: slots, classicChance: chance)
            await MainActor.run {
                if myTicket == self.ticket { self.nextParade = parade }
            }
        }
    }

    /// Gap the Touch Bar leaves between items plus its edge margins.
    static let barChrome: CGFloat = 16

    /// Width for the parade: the whole bar minus the ✕ button, so together they fill it.
    static func paradeWidthValue() -> CGFloat {
        var width: CGFloat = 1004
        if let size = TouchBarPrivate.screenSize {
            width = size.width > 1400 ? size.width / 2 : size.width   // pixels vs points
        }
        return max(300, width - closeWidth - barChrome)
    }

    // MARK: NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .partyParade: return makeParadeItem()
        case .partyClose: return makeCloseItem()
        default: return nil
        }
    }

    private func makeParadeItem() -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: .partyParade)
        let button = NSButton(title: "", target: self, action: #selector(shuffle))
        // Bordered but transparent, so the whole parade is tappable without drawing a bezel.
        button.isBordered = true
        button.isTransparent = true
        button.translatesAutoresizingMaskIntoConstraints = false
        paradeParrots.translatesAutoresizingMaskIntoConstraints = false
        paradeParrots.removeFromSuperview()
        button.addSubview(paradeParrots)
        let width = button.widthAnchor.constraint(equalToConstant: Self.paradeWidthValue())
        paradeWidth = width
        NSLayoutConstraint.activate([
            width,
            // A borderless, title-less button has no natural height; the Touch Bar is 30 pt tall.
            button.heightAnchor.constraint(equalToConstant: 30),
            paradeParrots.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            paradeParrots.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            paradeParrots.topAnchor.constraint(equalTo: button.topAnchor),
            paradeParrots.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        item.view = button
        item.visibilityPriority = .normal
        return item
    }

    /// Grey circle with a black cross, like the system close button (also used by the demo renderer).
    static func closeImage() -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Back") else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black, NSColor(white: 0.62, alpha: 1)]))
        let image = symbol.withSymbolConfiguration(config) ?? symbol
        image.isTemplate = false
        return image
    }

    /// A ✕ like the system's close button for expanded Touch Bar controls, no button background.
    private func makeCloseItem() -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: .partyClose)
        let button: NSButton
        if let image = Self.closeImage() {
            button = NSButton(image: image, target: self, action: #selector(calmDown))
            button.imageScaling = .scaleNone
        } else {
            button = NSButton(title: "✕", target: self, action: #selector(calmDown))
        }
        button.isBordered = false
        button.widthAnchor.constraint(equalToConstant: Self.closeWidth).isActive = true
        item.view = button
        item.visibilityPriority = .high   // if anything has to go, it's never the way back
        return item
    }
}
