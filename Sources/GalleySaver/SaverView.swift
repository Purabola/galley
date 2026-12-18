import Foundation
import ScreenSaver
import AppKit

@objc(GalleySaverView)
public final class GalleySaverView: ScreenSaverView {
    private var surface: AsciiSceneView?
    private var builtSettings: LiveSettings?
    // The macOS saver host can have a separate home directory with no
    // access to the app's settings. Keep the installed scene in that case.
    private static let fallback = LiveSettings(sceneID: "jungle", cellPoints: 4)

    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        animationTimeInterval = 1.0 / 30.0
        buildSurface()
    }

    private func buildSurface() {
        let settings = LiveSettings.load(fallback: Self.fallback)
        let info = PlateCatalog.named(settings.sceneID) ?? PlateCatalog.fallback
        let view = AsciiSceneView(frame: bounds, plate: info.make(0x5EED_0001), settings: settings)
        view.autoresizingMask = [.width, .height]
        view.preferredFramesPerSecond = 30
        addSubview(view)
        surface = view
        builtSettings = settings
    }

    public override func startAnimation() {
        super.startAnimation()
        reloadSettingsIfNeeded()
        surface?.isPausedForPower = false
    }

    public override func stopAnimation() {
        super.stopAnimation()
        surface?.isPausedForPower = true
    }

    public override func animateOneFrame() {
        reloadSettingsIfNeeded()
        needsDisplay = true
    }

    public override func draw(_ rect: NSRect) {
        super.draw(rect)
        layer?.backgroundColor = NSColor.black.cgColor
    }

    public override func layout() {
        super.layout()
        surface?.frame = bounds
    }

    private func reloadSettingsIfNeeded() {
        let settings = LiveSettings.load(fallback: Self.fallback)
        guard settings != builtSettings else { return }
        if let surface {
            surface.apply(settings: settings)
            builtSettings = settings
        }
    }

    public override var hasConfigureSheet: Bool { false }
}
