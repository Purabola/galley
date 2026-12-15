import AppKit
import AsciiCore
import IOKit.ps

final class AgentDelegate: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private var views: [AsciiSceneView] = []
    private var occlusionObservers: [NSObjectProtocol] = []
    private var statusItem: NSStatusItem?
    private var settings = LiveSettings.load()

    // Reasons the wallpaper should not animate. Any one of them stops the
    // display links outright, so a hidden wallpaper costs no CPU at all.
    private var manualPause = false
    private var screenLocked = CGSessionCopyCurrentDictionary()
        .flatMap { ($0 as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool } ?? false
    private var displaysAsleep = false
    private var saverRunning = false
    private var sawVisibleWindow = false

    private var powerSourceRunLoop: CFRunLoopSource?

    private var pidURL: URL { SettingsStore.directory.appendingPathComponent("agent.pid") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        try? FileManager.default.createDirectory(at: SettingsStore.directory, withIntermediateDirectories: true)
        try? "\(ProcessInfo.processInfo.processIdentifier)".write(to: pidURL, atomically: true, encoding: .utf8)

        buildWindows()
        buildStatusItem()
        observeSystem()
        observePowerSource()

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
        for observer in occlusionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        occlusionObservers.removeAll()
        for w in windows { w.orderOut(nil); w.close() }
        windows.removeAll()
        views.removeAll()

        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        let fps = desiredFPS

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
            let plate = info.make(0x5EED_0001)
            plate.apply(options: settings.wild[info.id] ?? SceneOptions())
            let view = AsciiSceneView(frame: screen.frame, plate: plate, settings: settings)
            view.autoresizingMask = [.width, .height]
            view.preferredFramesPerSecond = fps

            let observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.refreshPauseState()
            }
            occlusionObservers.append(observer)

            window.contentView = view
            window.orderFrontRegardless()

            windows.append(window)
            views.append(view)
        }

        refreshPauseState()
        // The occlusion state settles just after the window is ordered in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshPauseState()
        }
    }

    @objc private func screensChanged() {
        buildWindows()
    }

    /// Pause every view whose window is hidden or occluded, and every view while
    /// the machine is locked, asleep or running the screen saver.
    private func refreshPauseState() {
        let stopped = manualPause || screenLocked || displaysAsleep || saverRunning
        for (index, view) in views.enumerated() {
            let visible = index < windows.count && windows[index].occlusionState.contains(.visible)
            if visible { sawVisibleWindow = true }
            // Until a window has been seen visible once, keep drawing: a black
            // desktop is worse than a little wasted work at launch.
            view.isPausedForPower = stopped || (!visible && sawVisibleWindow)
        }
    }

    private func applySettings() {
        settings.save()
        for view in views {
            view.apply(settings: settings)
        }
        updateFrameRate()
        rebuildMenu()
    }

    private func setPaused(_ value: Bool) {
        manualPause = value
        refreshPauseState()
        rebuildMenu()
    }

    // MARK: - Frame rate

    /// Wallpaper frame rate: the configured rate on power, 10 fps on battery or
    /// in Low Power Mode. The screen saver keeps its own 30 fps.
    private var desiredFPS: Int {
        if isOnBattery || ProcessInfo.processInfo.isLowPowerModeEnabled {
            return 10
        }
        let configured = Int(settings.wallpaperFPS.rounded())
        return max(1, min(120, configured))
    }

    private var isOnBattery: Bool {
        guard let type = IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() else { return false }
        return (type as String) == (kIOPSBatteryPowerValue as String)
    }

    private func updateFrameRate() {
        let fps = desiredFPS
        for view in views {
            view.preferredFramesPerSecond = fps
        }
    }

    private func observePowerSource() {
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateFrameRate()
        }

        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx else { return }
            let delegate = Unmanaged<AgentDelegate>.fromOpaque(ctx).takeUnretainedValue()
            delegate.updateFrameRate()
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSourceRunLoop = source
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

        let pause = NSMenuItem(title: manualPause ? "Resume" : "Pause", action: #selector(togglePause), keyEquivalent: "")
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
        setPaused(!manualPause)
    }

    @objc private func freezeFrame() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let scale = screen.backingScaleFactor
        let pixelW = Int(screen.frame.width * scale)
        let pixelH = Int(screen.frame.height * scale)
        let info = PlateCatalog.named(settings.sceneID) ?? PlateCatalog.fallback
        let plate = info.make(0x5EED_0001)
        plate.apply(options: settings.wild[info.id] ?? SceneOptions())
        let ramp = plate.glyphRamp
        let renderer = StillRenderer(
            atlas: GlyphAtlas(ramp: ramp, pointSize: settings.cellPoints, scale: scale),
            ramp: ramp
        )
        let url = SettingsStore.directory.appendingPathComponent("wallpaper.png")
        try? FileManager.default.createDirectory(at: SettingsStore.directory, withIntermediateDirectories: true)
        try? renderer.writePNG(plate: plate, width: pixelW, height: pixelH, time: 42, to: url)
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

        // Screen saver.
        let distributed = DistributedNotificationCenter.default()

        // Settings changed in the app (detail, glow, motion, scene).
        distributed.addObserver(forName: LiveSettings.changedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let fresh = LiveSettings.load()
            guard fresh != self.settings else { return }
            self.settings = fresh
            for view in self.views { view.apply(settings: fresh) }
            self.updateFrameRate()
            self.rebuildMenu()
        }
        distributed.addObserver(forName: .init("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            self?.saverRunning = true
            self?.refreshPauseState()
        }
        distributed.addObserver(forName: .init("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            self?.saverRunning = false
            self?.refreshPauseState()
        }

        // Screen lock.
        distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.screenLocked = true
            self?.refreshPauseState()
        }
        distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.screenLocked = false
            self?.refreshPauseState()
        }

        // Displays asleep.
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displaysAsleep = true
            self?.refreshPauseState()
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displaysAsleep = false
            self?.refreshPauseState()
        }

        // Whole machine asleep, or the user session switches away.
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displaysAsleep = true
            self?.refreshPauseState()
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displaysAsleep = false
            self?.refreshPauseState()
        }
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenLocked = true
            self?.refreshPauseState()
        }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenLocked = false
            self?.refreshPauseState()
        }
    }
}

let app = NSApplication.shared
let delegate = AgentDelegate()
app.delegate = delegate
app.run()
