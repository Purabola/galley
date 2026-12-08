import AppKit
import AsciiCore

final class AgentDelegate: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private var views: [AsciiSceneView] = []
    private var statusItem: NSStatusItem?
    private var settings = LiveSettings.load()
    private var paused = false
    private var pidURL: URL { SettingsStore.directory.appendingPathComponent("agent.pid") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        try? FileManager.default.createDirectory(at: SettingsStore.directory, withIntermediateDirectories: true)
        try? "\(ProcessInfo.processInfo.processIdentifier)".write(to: pidURL, atomically: true, encoding: .utf8)

        buildWindows()
        buildStatusItem()
        observeSystem()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: pidURL)
    }

    // MARK: - Windows

    private func buildWindows() {
        for w in windows { w.orderOut(nil); w.close() }
        windows.removeAll()
        views.removeAll()

        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.level = level
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.setFrame(screen.frame, display: true)

            let info = PlateCatalog.named(settings.sceneID) ?? PlateCatalog.fallback
            let view = AsciiSceneView(frame: screen.frame, plate: info.make(0x5EED_0001), settings: settings)
            view.autoresizingMask = [.width, .height]
            view.preferredFramesPerSecond = 30

            NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak view] _ in
                let visible = window.occlusionState.contains(.visible)
                view?.isPausedForPower = !visible
            }
            window.contentView = view
            window.orderFrontRegardless()

            windows.append(window)
            views.append(view)
        }
    }

    @objc private func screensChanged() {
        buildWindows()
    }

    private func applySettings() {
        settings.save()
        for view in views {
            view.apply(settings: settings)
        }
        rebuildMenu()
    }

    private func setPaused(_ value: Bool) {
        paused = value
        for view in views { view.isPausedForPower = value }
        rebuildMenu()
    }

    // MARK: - Menu bar

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = statusImage()
            button.image?.isTemplate = true
            button.toolTip = "Galley wallpaper"
        }
        statusItem = item
        rebuildMenu()
    }

    private func statusImage() -> NSImage {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size)
        image.lockFocus()
        let text = "▚" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        text.draw(in: NSRect(x: 2, y: 0, width: 16, height: 15), withAttributes: attrs)
        image.unlockFocus()
        return image
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let header = NSMenuItem(title: "Galley wallpaper", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        for type in PlateCatalog.all {
            let item = NSMenuItem(title: type.title, action: #selector(selectScene(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = type.id
            item.state = type.id == settings.sceneID ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let pause = NSMenuItem(title: paused ? "Resume" : "Pause", action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)

        let still = NSMenuItem(title: "Freeze frame as wallpaper", action: #selector(freezeFrame), keyEquivalent: "")
        still.target = self
        menu.addItem(still)

        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open Galley", action: #selector(openApp), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let quit = NSMenuItem(title: "Stop wallpaper", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem?.menu = menu
    }

    @objc private func selectScene(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        settings.sceneID = id
        for view in views {
            view.apply(settings: settings)
        }
        rebuildMenu()
    }

    @objc private func togglePause() {
        setPaused(!paused)
    }

    @objc private func freezeFrame() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let scale = screen.backingScaleFactor
        let pixelW = Int(screen.frame.width * scale)
        let pixelH = Int(screen.frame.height * scale)
        let ramp = GlyphRamp.named(settings.rampName) ?? .engraving
        let renderer = StillRenderer(
            atlas: GlyphAtlas(ramp: ramp, pointSize: settings.cellPoints, scale: scale),
            ramp: ramp
        )
        let info = PlateCatalog.named(settings.sceneID) ?? PlateCatalog.fallback
        let url = SettingsStore.directory.appendingPathComponent("wallpaper.png")
        try? FileManager.default.createDirectory(at: SettingsStore.directory, withIntermediateDirectories: true)
        try? renderer.writePNG(plate: info.make(0x5EED_0001), width: pixelW, height: pixelH, time: 42, to: url)
        for s in NSScreen.screens {
            try? NSWorkspace.shared.setDesktopImageURL(url, for: s, options: [:])
        }
    }

    @objc private func openApp() {
        let candidate = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: candidate.path) {
            NSWorkspace.shared.open(candidate)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Power and session

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter

        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: .init("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(true)
        }
        distributed.addObserver(forName: .init("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(false)
        }
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(true)
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(false)
        }
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(true)
        }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setPaused(false)
        }
    }
}

let app = NSApplication.shared
let delegate = AgentDelegate()
app.delegate = delegate
app.run()
