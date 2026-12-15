import Foundation
import AppKit
import SwiftUI
import AsciiCore

enum Actions {
    static var supportDirectory: URL {
        SettingsStore.directory
    }

    static var appBundle: URL {
        Bundle.main.bundleURL
    }

    static func bundledSaver() -> URL? {
        let url = appBundle.appendingPathComponent("Contents/Resources/Galley.saver")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func bundledAgent() -> URL? {
        let url = appBundle.appendingPathComponent("Contents/MacOS/GalleyAgent")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @discardableResult
    static func installSaver() throws -> URL {
        guard let source = bundledSaver() else {
            throw NSError(domain: "Galley", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Galley.saver is missing from the app bundle. Build it with build.sh first."
            ])
        }
        let fm = FileManager.default
        let dest = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Screen Savers/Galley.saver")
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: source, to: dest)

        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        kill.arguments = ["legacyScreenSaver"]
        try? kill.run()
        return dest
    }

    static func installSaverAndReport() {
        do {
            _ = try installSaver()
            alert(
                title: "Screen saver installed",
                message: "Galley is now in System Settings → Screen Saver. Choose Galley there. Settings come from this app."
            )
        } catch {
            alert(title: "Could not install", message: error.localizedDescription)
        }
    }

    static func startWallpaperAgent() {
        guard let agent = bundledAgent() else {
            alert(title: "Agent missing", message: "GalleyAgent is not inside the app bundle. Run build.sh.")
            return
        }
        let pidFile = supportDirectory.appendingPathComponent("agent.pid")
        if let text = try? String(contentsOf: pidFile, encoding: .utf8),
           let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
           pid > 0,
           kill(pid, 0) == 0 {
            alert(title: "Wallpaper already running", message: "The wallpaper agent is already drawing this scene. Use its menu bar item to change or stop it.")
            return
        }
        let process = Process()
        process.executableURL = agent
        process.arguments = []
        try? process.run()
    }

    static func exportStillAndSet() {
        let settings = LiveSettings.load()
        guard let info = PlateCatalog.named(settings.sceneID) else { return }
        let plate = info.make(0x5EED_0001)
        plate.apply(options: settings.wild[info.id] ?? SceneOptions())

        let screen = NSScreen.main ?? NSScreen.screens.first
        let scale = screen?.backingScaleFactor ?? 2
        let size = screen?.frame.size ?? CGSize(width: 1512, height: 982)
        let pixelW = Int(size.width * scale)
        let pixelH = Int(size.height * scale)

        let ramp = plate.glyphRamp
        let atlas = GlyphAtlas(ramp: ramp, pointSize: settings.cellPoints, scale: scale)
        let renderer = StillRenderer(atlas: atlas, ramp: ramp)

        let folder = supportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("wallpaper.png")

        do {
            try renderer.writePNG(plate: plate, width: pixelW, height: pixelH, time: 42, to: url)
            for s in NSScreen.screens {
                try? NSWorkspace.shared.setDesktopImageURL(url, for: s, options: [:])
            }
            alert(title: "Frame set", message: "A still from \(info.title) is now the desktop picture on every display.")
        } catch {
            alert(title: "Could not write the frame", message: error.localizedDescription)
        }
    }

    static func stopAgent() {
        let pidFile = supportDirectory.appendingPathComponent("agent.pid")
        if let text = try? String(contentsOf: pidFile, encoding: .utf8),
           let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            kill(pid, SIGTERM)
        }
    }

    static func alert(title: String, message: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.alertStyle = .informational
        a.addButton(withTitle: "OK")
        a.runModal()
    }
}
