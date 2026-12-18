// Run on a logged-in Mac after ./build.sh:
// swiftc -I .build/release -L .build/release -lAsciiCore Tests/wallpaper-pause.swift -o .build/check-pause
// .build/check-pause
import AppKit
import AsciiCore

final class Counter: Plate {
    static let id = "counter", title = "Counter", subtitle = ""
    let background = Backdrop(top: .clear, bottom: .clear)
    let glowStrength: Float = 0
    var frames: [Double] = []
    init(seed: UInt64) {}
    func draw(time: Double, canvas: inout GlyphCanvas) { frames.append(time) }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let plate = Counter(seed: 0)
let rect = NSRect(x: 20, y: 20, width: 100, height: 80)
let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
window.ignoresMouseEvents = true
window.hasShadow = false
var settings = LiveSettings()
let view = AsciiSceneView(frame: rect, plate: plate, settings: settings)
view.isPausedForPower = true
window.contentView = view
window.orderFrontRegardless()
view.drawStillIfNeeded()
view.drawStillIfNeeded()
precondition(plate.frames == [0], "Expected exactly one still behind an existing window")
view.isPausedForPower = false
RunLoop.main.run(until: Date().addingTimeInterval(0.4))
let resumed = plate.frames.count
precondition(resumed > 1, "No frame after resuming")
view.isPausedForPower = true
view.drawStillIfNeeded()
view.draw()
RunLoop.main.run(until: Date().addingTimeInterval(0.15))
precondition(plate.frames.count == resumed, "Paused display kept drawing")
settings.glow = 0.8
view.apply(settings: settings)
view.drawStillIfNeeded()
view.drawStillIfNeeded()
precondition(plate.frames.count == resumed + 1 && plate.frames[resumed - 1] == plate.frames[resumed],
             "A paused settings change must redraw once at the same time")
print("ok   paused launch, resume, pause and settings refresh")
