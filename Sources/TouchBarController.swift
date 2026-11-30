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
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.stripButtonWidth),
            button.heightAnchor.constraint(equalToConstant: 30),
        ])
        // About the size of the system's Control Strip glyphs, centred in the button and lifted
        // so the parrot's flat base lines up with the bottoms of the system icons.
        button.setContent(stripParrot, size: NSSize(width: 34, height: 20), lift: 1.5)
        stripItem.view = button

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(refreshPresence), name: name, object: nil)
        }

        // Add the Control Strip button once the Control Strip has settled, and again whenever
        // it restarts (it starts fresh at every login).
        controlStripPID = Self.controlStripProcess()?.pid
        registerWhenControlStripSettles()
        let watcher = Timer(timeInterval: 10, target: self, selector: #selector(checkControlStripRestart),
                            userInfo: nil, repeats: true)
        watcher.tolerance = 2
        RunLoop.main.add(watcher, forMode: .common)
        controlStripWatcher = watcher

        followTouchBarState()
    }

    func stop() {
        guard started else { return }
        isPartying = false
        restartAutoShuffle()
        readinessTimer?.invalidate()
        controlStripWatcher?.invalidate()
        touchBarStateTimer?.invalidate()
        TouchBarPrivate.minimize(partyBar)
        if registered {
            TouchBarPrivate.setControlStripPresence(.partyStrip, false)
            TouchBarPrivate.removeSystemTrayItem(stripItem)
            registered = false
        }
        started = false
    }

    // MARK: Control Strip button registration

    /// How long the Control Strip must have been running before we add our button. Right after
    /// login the Control Strip shows a button added too early but never passes it any taps.
    static let controlStripSettleTime: TimeInterval = 15

    private var registered = false
    private var readinessTimer: Timer?
    private var controlStripWatcher: Timer?
    private var controlStripPID: pid_t?

    private func registerWhenControlStripSettles() {
        readinessTimer?.invalidate()
        readinessTimer = nil
        // Not running yet (very early in login): look again in a second.
        let wait = Self.controlStripProcess().map { Self.controlStripSettleTime - $0.age } ?? 1
        guard wait > 0 else {
            registerTrayItem()
            return
        }
        let timer = Timer(timeInterval: wait, target: self, selector: #selector(readinessCheck), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        readinessTimer = timer
    }

    @objc private func readinessCheck() {
        registerWhenControlStripSettles()
    }

    /// Adds (or re-adds) our button to the Control Strip.
    private func registerTrayItem() {
        if registered {
            TouchBarPrivate.setControlStripPresence(.partyStrip, false)
            TouchBarPrivate.removeSystemTrayItem(stripItem)
        }
        // Our own ✕ on the right replaces the system close box on the left.
        TouchBarPrivate.showCloseBoxWhenFrontmost(false)
        TouchBarPrivate.addSystemTrayItem(stripItem)
        TouchBarPrivate.setControlStripPresence(.partyStrip, true)
        registered = true
    }

    /// The Control Strip restarted (new process): add the button again once it has settled.
    @objc private func checkControlStripRestart() {
        let pid = Self.controlStripProcess()?.pid
        guard pid != controlStripPID else { return }
        controlStripPID = pid
        if pid != nil { registerWhenControlStripSettles() }
    }

    /// The Control Strip's process and how many seconds it has been running.
    private static func controlStripProcess() -> (pid: pid_t, age: TimeInterval)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlstrip").first
        else { return nil }
        let pid = app.processIdentifier
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return (pid, 0) }
        let started = info.kp_proc.p_starttime
        let age = Date().timeIntervalSince1970 - (Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000)
        return (pid, age)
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
        replacementPool = []
        showNewParade()
        refillReplacementPool()
    }

    @objc func party() {
        guard started else { return }
        // Asked for from the menu bar before the Control Strip settled: add the button now.
        if !registered {
            readinessTimer?.invalidate()
            registerTrayItem()
        }
        showNewParade()
        paradeWidth?.constant = Self.paradeWidthValue()
        TouchBarPrivate.present(partyBar, placement: 1, tray: .partyStrip)
        isPartying = true
        restartAutoShuffle()
    }

    @objc func calmDown() {
        guard started, registered else { return }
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

    /// Logs Touch Bar on/off changes (`--debug-touchbar`).
    var debugLogging = false

    @objc private func refreshPresence() {
        guard started, registered else { return }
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

    /// The parade handles its own touches: a quick tap shuffles, holding a parrot drags it.
    private func makeParadeItem() -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: .partyParade)
        paradeParrots.removeFromSuperview()
        paradeParrots.translatesAutoresizingMaskIntoConstraints = false
        paradeParrots.enableTouches()
        paradeParrots.dragEnabled = dragEnabled
        paradeParrots.onTap = { [weak self] in self?.shuffle() }
        paradeParrots.replacementParrot = { [weak self] in self?.nextReplacement() }
        paradeParrots.onDragChanged = { [weak self] dragging in
            if dragging {
                self?.autoShuffleTimer?.invalidate()   // don't reshuffle under a held parrot
            } else {
                self?.restartAutoShuffle()
            }
        }
        let width = paradeParrots.widthAnchor.constraint(equalToConstant: Self.paradeWidthValue())
        paradeWidth = width
        NSLayoutConstraint.activate([width, paradeParrots.heightAnchor.constraint(equalToConstant: 30)])
        item.view = paradeParrots
        item.visibilityPriority = .normal
        return item
    }

    // MARK: Turning off with the Touch Bar

    /// When the Touch Bar turns itself off, the system blanks its own content and then stops
    /// drawing, but our Core Animation parrots aren't blanked: their last frame stays lit.
    /// macOS doesn't notify apps, so we follow the Touch Bar's own on/off state
    /// (`DFRGetStatus`, a 0.4 µs read) ten times a second and switch the parrots off with it.
    private var touchBarStateTimer: Timer?
    private var isDark = false

    private func followTouchBarState() {
        let timer = Timer(timeInterval: 0.1, target: self, selector: #selector(checkTouchBarState), userInfo: nil, repeats: true)
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        touchBarStateTimer = timer
    }

    @objc private func checkTouchBarState() {
        guard let dark = TouchBarPrivate.isTouchBarOff, dark != isDark else { return }
        if debugLogging { NSLog("PBDEBUG Touch Bar %@", dark ? "OFF" : "ON") }
        setDark(dark)
    }

    private func setDark(_ dark: Bool) {
        isDark = dark
        stripParrot.setDark(dark)
        paradeParrots.setDark(dark)
        if dark {
            autoShuffleTimer?.invalidate()
        } else {
            restartAutoShuffle()
        }
    }

    // MARK: Hold and drag

    /// Holding a parrot in the party picks it up so it can be dragged along the bar.
    var dragEnabled = true { didSet { paradeParrots.dragEnabled = dragEnabled } }

    /// A few random parrots loaded ahead, so a dropped parrot is replaced instantly.
    private var replacementPool: [ParrotAnimation] = []
    private var refillingPool = false

    private func nextReplacement() -> ParrotAnimation? {
        guard case .random(let chance)? = source else { return nil }
        defer { refillReplacementPool() }
        if !replacementPool.isEmpty { return replacementPool.removeFirst() }
        return GifParrots.randomParrot(classicChance: chance)
    }

    private func refillReplacementPool() {
        guard case .random(let chance)? = source, !refillingPool, replacementPool.count < 3 else { return }
        refillingPool = true
        let wanted = 3 - replacementPool.count
        let myTicket = ticket
        Task.detached(priority: .utility) {
            let fresh = (0..<wanted).compactMap { _ in GifParrots.randomParrot(classicChance: chance) }
            await MainActor.run {
                self.refillingPool = false
                if myTicket == self.ticket { self.replacementPool += fresh }
            }
        }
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
