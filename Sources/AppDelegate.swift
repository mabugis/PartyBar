import AppKit
import ServiceManagement

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    // Kept in statics so they live as long as the app (NSApplication holds its delegate weakly).
    private static var shared: AppDelegate?
    private static var termSource: DispatchSourceSignal?

    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export-frames"), i + 1 < args.count {
            ParrotArt.exportFrames(to: URL(fileURLWithPath: args[i + 1]))
            return
        }
        // --export-iconset <dir> [<gif>]: app icon from the drawn parrot, or from a party parrot GIF
        if let i = args.firstIndex(of: "--export-iconset"), i + 1 < args.count {
            var parrot: CGImage?
            if i + 2 < args.count,
               let frame = GifParrots.load(url: URL(fileURLWithPath: args[i + 2]), maxHeight: 4096)?.frames.first {
                // Trim this one frame to its own outline so the parrot sits centred on the tile.
                parrot = GifParrots.visibleBounds(of: [frame]).flatMap { frame.cropping(to: $0) } ?? frame
            }
            ParrotArt.exportIconset(to: URL(fileURLWithPath: args[i + 1]), parrot: parrot)
            return
        }
        // --render-demo <dir> <capture.png> <segment min px> <segment max px> <crop from px>: README GIFs
        if let i = args.firstIndex(of: "--render-demo"), i + 5 < args.count,
           let low = Int(args[i + 3]), let high = Int(args[i + 4]), let crop = Int(args[i + 5]) {
            DemoRenderer.renderAll(to: URL(fileURLWithPath: args[i + 1]), capture: URL(fileURLWithPath: args[i + 2]),
                                   segment: low...high, cropFrom: crop)
            return
        }
        // --download-parrots <dir>: fetch the parrots without starting the app (for testing)
        if let i = args.firstIndex(of: "--download-parrots"), i + 1 < args.count {
            let folder = URL(fileURLWithPath: args[i + 1])
            let finished = DispatchSemaphore(value: 0)
            Task.detached {
                do {
                    let result = try await ParrotDownloader.download(into: folder) { done, total in print("\(done)/\(total)") }
                    print("Added \(result.added), failed \(result.failed), of \(result.total) missing")
                } catch {
                    print("Download failed: \(error.localizedDescription)")
                }
                finished.signal()
            }
            finished.wait()
            return
        }
        // --export-white <gif> <png>: preview the white tray parrot on a Control Strip-grey background
        if let i = args.firstIndex(of: "--export-white"), i + 2 < args.count {
            if let gif = GifParrots.load(url: URL(fileURLWithPath: args[i + 1])) {
                ParrotArt.exportStrip(ParrotTint.whiteGlyph(gif), background: CGColor(gray: 0.22, alpha: 1),
                                      to: URL(fileURLWithPath: args[i + 2]))
            }
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)

        // Quit cleanly on `pkill PartyBar` too, so the Control Strip button is removed.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { Task { @MainActor in NSApp.terminate(nil) } }
        source.resume()
        termSource = source

        app.run()
    }

    // MARK: Settings

    private enum Style: String { case builtIn, gifs }

    private let defaults = UserDefaults.standard
    private let touchBar = TouchBarController()
    private let builtIn = ParrotArt.builtInAnimation()
    private var statusItem: NSStatusItem?

    private var style: Style {
        get {
            if let raw = defaults.string(forKey: "style"), let chosen = Style(rawValue: raw) { return chosen }
            // Until a style is picked from the menu, use the user's GIFs whenever there are any.
            return GifParrots.fileURLs().isEmpty ? .builtIn : .gifs
        }
        set { defaults.set(newValue.rawValue, forKey: "style") }
    }

    /// 0 means "fill the bar".
    private var parrotCount: Int {
        get { defaults.object(forKey: "count") as? Int ?? 0 }
        set { defaults.set(newValue, forKey: "count") }
    }

    private var speed: Double {
        get { defaults.object(forKey: "speed") as? Double ?? 1.0 }
        set { defaults.set(newValue, forKey: "speed") }
    }

    /// Seconds between automatic reshuffles while the party is open (0 = off).
    private var autoShuffle: Double {
        get { defaults.object(forKey: "autoShuffle") as? Double ?? 10 }
        set { defaults.set(newValue, forKey: "autoShuffle") }
    }

    /// Chance that each random spot in the parade is the original party parrot.
    private var classicChance: Double {
        get { defaults.object(forKey: "classicChance") as? Double ?? 0.5 }
        set { defaults.set(newValue, forKey: "classicChance") }
    }

    /// Hold a parrot in the party to pick it up and drag it.
    private var dragParrots: Bool {
        get { defaults.object(forKey: "dragParrots") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "dragParrots") }
    }

    // MARK: Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        GifParrots.ensureFolder()
        setUpStatusItem()
        touchBar.start()
        touchBar.debugLogging = CommandLine.arguments.contains("--debug-touchbar")
        applySettings()

        if !TouchBarPrivate.isAvailable {
            NSLog("PartyBar: Touch Bar API unavailable, missing: %@", TouchBarPrivate.missingPieces.joined(separator: ", "))
        }
        if CommandLine.arguments.contains("--party") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self.touchBar.party()
            }
        }
        offerFirstDownload()
    }

    // MARK: Downloading the parrots

    /// Progress text while a download runs (shown in the menu), nil otherwise.
    private var downloadStatus: String?

    /// On the very first launch without any parrots (e.g. installed from the DMG), offer to
    /// download them. Asked once; the menu item stays available afterwards.
    private func offerFirstDownload() {
        guard GifParrots.fileURLs().isEmpty, !defaults.bool(forKey: "offeredDownload") else { return }
        defaults.set(true, forKey: "offeredDownload")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Download the party parrots?"
            alert.informativeText = "Party Bar can download about 280 party parrot GIFs (about 8 MB) from cultofthepartyparrot.com. You can also do this later from the parrot in the menu bar."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Not Now")
            if alert.runModal() == .alertFirstButtonReturn { self.downloadParrots() }
        }
    }

    @objc private func downloadParrots() {
        guard downloadStatus == nil else { return }
        downloadStatus = "Downloading parrots…"
        Task { @MainActor in
            do {
                let result = try await ParrotDownloader.download(into: GifParrots.folder) { done, total in
                    Task { @MainActor in self.downloadStatus = "Downloading parrots… \(done) of \(total)" }
                }
                self.downloadStatus = nil
                self.applySettings()
                if result.failed > 0 {
                    NSLog("PartyBar: %d of %d parrots failed to download", result.failed, result.total)
                }
            } catch {
                self.downloadStatus = nil
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Couldn't download the parrots"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        touchBar.stop()
    }

    private func applySettings() {
        var source = ParadeSource.builtIn(builtIn)
        if style == .gifs, !GifParrots.fileURLs().isEmpty {
            source = .random(classicChance: classicChance)
        }
        // The tray (Control Strip button and menu bar icon) is always the white party parrot.
        let classic = GifParrots.url(named: GifParrots.classicName).flatMap { GifParrots.load(url: $0) }
        let tray = ParrotTint.whiteGlyph(classic ?? builtIn)
        touchBar.apply(strip: tray, source: source,
                       count: parrotCount == 0 ? .fill : .fixed(parrotCount),
                       speed: speed)
        touchBar.autoShuffleInterval = autoShuffle
        touchBar.dragEnabled = dragParrots
        animateMenuBarIcon(with: tray)
    }

    // MARK: Animated menu bar icon

    /// The parrot's box in the menu bar. Its head bobs a lot, so the box is a little taller than
    /// the system's 16 pt icons; it stands on the same baseline as its neighbours.
    private static let menuBarIconHeight: CGFloat = 20
    private static let menuBarBaseline: CGFloat = 2     // gap below the parrot inside the button
    private static let menuBarPadding: CGFloat = 0      // macOS already spaces status items apart

    private let menuBarParrot = MenuBarParrotView()
    private var menuBarParrotWidth: NSLayoutConstraint?

    private func animateMenuBarIcon(with animation: ParrotAnimation) {
        let width = (Self.menuBarIconHeight * animation.aspect).rounded()
        menuBarParrotWidth?.constant = width
        statusItem?.length = width + Self.menuBarPadding
        menuBarParrot.show(animation, speed: speed)
    }

    /// partybar://party and partybar://calm, handy for Shortcuts or a keyboard launcher.
    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        switch url.host?.lowercased() {
        case "party": touchBar.party()
        case "calm", "stop": touchBar.calmDown()
        case "shuffle": touchBar.shuffle()
        case "reload": applySettings()
        default: break
        }
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: Self.menuBarIconHeight + Self.menuBarPadding)
        if let button = item.button {
            button.toolTip = "Party Bar"
            button.setAccessibilityLabel("Party Bar")
            menuBarParrot.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(menuBarParrot)
            let width = menuBarParrot.widthAnchor.constraint(equalToConstant: Self.menuBarIconHeight)
            menuBarParrotWidth = width
            NSLayoutConstraint.activate([
                width,
                menuBarParrot.heightAnchor.constraint(equalToConstant: Self.menuBarIconHeight),
                menuBarParrot.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                menuBarParrot.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -Self.menuBarBaseline),
            ])
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !TouchBarPrivate.isAvailable {
            let warning = NSMenuItem(title: "Touch Bar API unavailable on this macOS", action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
            menu.addItem(.separator())
        }

        menu.addItem(item("Party!", #selector(startParty), key: "p"))
        menu.addItem(item("Shuffle Parrots", #selector(shuffleParty)))
        menu.addItem(item("Calm Down", #selector(stopParty)))
        menu.addItem(.separator())

        menu.addItem(choices("Parrots", [("5", 5), ("10", 10), ("Fill the Bar", 0)],
                             current: parrotCount, action: #selector(chooseCount(_:))))
        menu.addItem(choices("Speed", [("Chill", 0.6), ("Party", 1.0), ("Turbo", 1.8)],
                             current: speed, action: #selector(chooseSpeed(_:))))
        menu.addItem(choices("Original Parrot Chance", [("Sometimes (25%)", 0.25), ("Often (50%)", 0.5), ("Mostly (75%)", 0.75)],
                             current: classicChance, action: #selector(chooseClassicChance(_:))))
        menu.addItem(choices("Auto Shuffle", [("Off", 0.0), ("Every 5 Seconds", 5.0), ("Every 10 Seconds", 10.0),
                                              ("Every 30 Seconds", 30.0), ("Every Minute", 60.0)],
                             current: autoShuffle, action: #selector(chooseAutoShuffle(_:))))
        let drag = item("Hold & Drag Parrots", #selector(toggleDrag))
        drag.state = dragParrots ? .on : .off
        menu.addItem(drag)

        let gifCount = GifParrots.fileURLs().count
        let gifTitle = gifCount == 0 ? "Party Parrots (folder is empty)" : "Party Parrots (random mix of \(gifCount))"
        let styleMenu = NSMenu()
        for (title, value, enabled) in [(gifTitle, Style.gifs, gifCount > 0), ("Built-in Parrot", Style.builtIn, true)] {
            let entry = item(title, enabled ? #selector(chooseStyle(_:)) : nil)
            entry.representedObject = value.rawValue
            entry.state = style == value ? .on : .off
            styleMenu.addItem(entry)
        }
        let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)
        if let status = downloadStatus {
            let progress = NSMenuItem(title: status, action: nil, keyEquivalent: "")
            progress.isEnabled = false
            menu.addItem(progress)
        } else {
            menu.addItem(item(gifCount == 0 ? "Download Party Parrots…" : "Get New Party Parrots", #selector(downloadParrots)))
        }
        menu.addItem(item("Open My GIFs Folder…", #selector(openGifFolder)))
        menu.addItem(item("Reload Parrots", #selector(reloadGifs)))
        menu.addItem(.separator())

        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit Party Bar", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    private func choices<T: Equatable>(_ title: String, _ options: [(String, T)], current: T, action: Selector) -> NSMenuItem {
        let submenu = NSMenu()
        for (label, value) in options {
            let entry = item(label, action)
            entry.representedObject = value
            entry.state = value == current ? .on : .off
            submenu.addItem(entry)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func startParty() { touchBar.party() }
    @objc private func stopParty() { touchBar.calmDown() }
    @objc private func shuffleParty() { touchBar.shuffle() }

    @objc private func toggleDrag() {
        dragParrots.toggle()
        touchBar.dragEnabled = dragParrots
    }

    @objc private func chooseAutoShuffle(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        autoShuffle = value
        touchBar.autoShuffleInterval = value
    }

    @objc private func chooseClassicChance(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        classicChance = value
        applySettings()
    }

    @objc private func chooseCount(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Int else { return }
        parrotCount = value
        applySettings()
    }

    @objc private func chooseSpeed(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        speed = value
        applySettings()
    }

    @objc private func chooseStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let value = Style(rawValue: raw) else { return }
        style = value
        applySettings()
    }

    @objc private func openGifFolder() {
        GifParrots.ensureFolder()
        NSWorkspace.shared.open(GifParrots.folder)
    }

    @objc private func reloadGifs() { applySettings() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
