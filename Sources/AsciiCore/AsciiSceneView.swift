import Foundation
import MetalKit
import AppKit
import QuartzCore

/// The live plate. Hosts the Metal compositor and drives a scene from the clock.
public final class AsciiSceneView: MTKView, MTKViewDelegate {
    public private(set) var plate: Plate
    public private(set) var settings: LiveSettings

    private var renderer: LiveRenderer?
    private var startTime = CACurrentMediaTime()
    private var builtScale: CGFloat = 0
    private var builtCellPoints: Double = 0
    private var builtRamp: String = ""
    private var accumulated: TimeInterval = 0
    private var lastTick: CFTimeInterval = CACurrentMediaTime()

    public var isPausedForPower: Bool = false {
        didSet {
            guard isPausedForPower != oldValue else { return }
            lastTick = CACurrentMediaTime()
            // Stop the display link outright; a paused view should cost nothing.
            isPaused = isPausedForPower
        }
    }

    private var lastDrawn: TimeInterval = 0

    public init(frame: CGRect, plate: Plate, settings: LiveSettings) {
        self.plate = plate
        self.settings = settings
        let device = MTLCreateSystemDefaultDevice() ?? MTLCreateSystemDefaultDevice()
        super.init(frame: frame, device: device)
        commonInit()
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func commonInit() {
        delegate = self
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        preferredFramesPerSecond = 60
        enableSetNeedsDisplay = false
        isPaused = false
        autoResizeDrawable = true
        wantsLayer = true
        layer?.isOpaque = true
        rebuildRenderer()
    }

    public func apply(settings: LiveSettings) {
        let needsRebuild = settings.rampName != builtRamp
            || settings.cellPoints != builtCellPoints
        if settings.sceneID != self.settings.sceneID {
            if let info = PlateCatalog.named(settings.sceneID) {
                plate = info.make(0x5EED_0001)
                accumulated = 0
            }
        }
        self.settings = settings
        if needsRebuild {
            rebuildRenderer()
        }
    }

    private var currentScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func rebuildRenderer() {
        guard let windowDevice = MTLCreateSystemDefaultDevice() else { return }
        let ramp = GlyphRamp.named(settings.rampName) ?? .engraving
        let scale = currentScale
        if renderer != nil,
           builtRamp == settings.rampName,
           abs(builtCellPoints - settings.cellPoints) < 0.001,
           abs(builtScale - scale) < 0.001 {
            return
        }
        renderer = LiveRenderer(
            device: windowDevice,
            ramp: ramp,
            cellPoints: settings.cellPoints,
            scale: scale
        )
        builtScale = scale
        builtCellPoints = settings.cellPoints
        builtRamp = settings.rampName
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if abs(currentScale - builtScale) > 0.001 {
            rebuildRenderer()
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if abs(currentScale - builtScale) > 0.001 {
            rebuildRenderer()
        }
    }

    // MARK: - MTKViewDelegate

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // the next draw rebuilds its grid from the new drawable size
    }

    public func draw(in view: MTKView) {
        guard let renderer, !isPausedForPower else { return }
        let now = CACurrentMediaTime()
        let dt = now - lastTick
        lastTick = now
        accumulated += dt * settings.speed
        lastDrawn = accumulated
        renderer.draw(in: view, plate: plate, time: accumulated, glowScale: max(0.05, settings.glow))
    }

    /// One frame from the live Metal renderer, at the current drawable size.
    public func liveSnapshot() -> CGImage? {
        guard let renderer else { return nil }
        let size = drawableSize
        guard size.width > 1, size.height > 1 else { return nil }
        return renderer.snapshot(
            plate: plate,
            time: accumulated,
            glowScale: max(0.05, settings.glow),
            width: Int(size.width),
            height: Int(size.height)
        )
    }

    /// Render a still of the current scene at a given pixel size.
    public func snapshot(width: Int, height: Int, time: TimeInterval? = nil) -> CGImage? {
        let ramp = GlyphRamp.named(settings.rampName) ?? .engraving
        let scale = currentScale
        let still = StillRenderer(
            atlas: GlyphAtlas(ramp: ramp, pointSize: settings.cellPoints, scale: scale),
            ramp: ramp
        )
        return still.image(plate: plate, width: width, height: height, time: time ?? lastDrawn)
    }
}

