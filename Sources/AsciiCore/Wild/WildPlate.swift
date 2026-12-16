import Foundation

/// What a tool or a host that holds a `Plate` can ask of a V2 wild plate.
public protocol WildPlateProtocol: Plate {
    var scene: WildScene { get }
    var clockOverride: Clock? { get set }
}

/// Adapts a `WildScene` in the place `H` to Galley's `Plate`, so every front-end shows it unchanged.
public final class WildPlate<H: Habitat>: WildPlateProtocol {
    public static var id: String { H.place.key }
    public static var title: String { H.place.title }
    public static var subtitle: String { H.place.about }

    public private(set) var scene: WildScene
    public var clockOverride: Clock?
    private let seed: UInt64
    private var options = SceneOptions()
    private var lastTime: Double?
    private var lastGrid: Grid?
    private var debt: Double = 0
    private var hasDrawn = false

    public init(seed: UInt64) {
        self.seed = seed
        let g = Grid(cols: 200, rows: 60, cellAspect: 2)
        scene = WildScene(place: H.self, grid: g, seed: seed, options: options)
    }

    public var background: Backdrop { scene.place.backdrop }
    public var glowStrength: Float { scene.place.glowStrength }
    public var glyphRamp: GlyphRamp { .ascii }

    public func apply(options: SceneOptions) {
        self.options = options
        scene.apply(options)
    }

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let t = time.isFinite ? max(time, 0) : 0
        // Galley's canvas gives cell width / height (about 0.55); the engine's grid wants cell height / width (about
        // 1.8). Convert once here, falling back to the engine default when the canvas gives no usable value.
        let raw = canvas.cellAspect.isFinite && canvas.cellAspect > 0 ? Float(1 / canvas.cellAspect) : 2
        let grid = Grid(cols: canvas.cols, rows: canvas.rows, cellAspect: raw.isFinite && raw > 0 ? raw : 2)
        if lastGrid == nil || grid.cols != scene.cols || grid.rows != scene.rows || grid.cellAspect != scene.grid.cellAspect {
            if hasDrawn {
                scene.resize(grid)
            } else {
                scene = WildScene(place: H.self, grid: grid, seed: seed, options: options)
            }
        }
        lastGrid = grid
        scene.clock = clockOverride ?? WildPlate.currentClock()

        if !hasDrawn {
            hasDrawn = true
            lastTime = t
            debt = 0
            step(WildPlate.steps(for: t))
        } else if let last = lastTime {
            if t < last {
                // time went backwards: start over and catch up
                scene = WildScene(place: H.self, grid: grid, seed: seed, options: options)
                scene.clock = clockOverride ?? WildPlate.currentClock()
                lastGrid = grid
                debt = 0
                lastTime = t
                step(WildPlate.steps(for: t))
            } else {
                var delta = t - last
                // after a long pause only the last two seconds are lived through
                if delta > 5 { delta = 2 }
                debt += delta
                let n = WildPlate.steps(for: debt)
                debt -= Double(n) / 60.0
                if debt < 0 { debt = 0 }
                lastTime = t
                step(n)
            }
        }
        scene.render()
        write(to: &canvas)
    }

    private func step(_ n: Int) {
        guard n > 0 else { return }
        let h = 1.0 / 60.0
        for _ in 0..<n { scene.advance(Float(h)) }
    }

    /// whole steps of 1/60 s in this many seconds, with a hair of tolerance for the float sum
    static func steps(for seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let x = (seconds * 60.0 + 1e-6).rounded(.down)
        return x > 0 ? min(Int(x), 5_000_000) : 0
    }

    private func write(to canvas: inout GlyphCanvas) {
        let cols = min(canvas.cols, scene.cols)
        let rows = min(canvas.rows, scene.rows)
        let ascii = canvas.ramp == GlyphRamp.ascii.characters
        let n = scene.cols * scene.rows
        for i in 0..<n {
            let g = scene.glyphs[i]
            guard g != 0 else { continue }
            let col = i % scene.cols, row = i / scene.cols
            guard col < cols, row < rows else { continue }
            let idx: UInt8
            if ascii {
                idx = g >= 32 && g <= 126 ? g - 31 : 0
            } else {
                idx = canvas.glyphIndex(of: Character(UnicodeScalar(g)))
            }
            guard idx > 0 else { continue }
            let c = scene.colors[i]
            canvas.put(x: col, y: row, glyph: idx, ink: Ink(r: c.x, g: c.y, b: c.z), density: scene.ink[i])
            let e = scene.glows[i]
            if e.x > 0 || e.y > 0 || e.z > 0 {
                canvas.cells[row * canvas.cols + col].glow = Ink(r: e.x, g: e.y, b: e.z)
            }
        }
    }

    /// The hour and day outside: the one place in V2 that reads the system clock.
    static func currentClock() -> Clock {
        let now = Date()
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let hour = Float(comps.hour ?? 12) + Float(comps.minute ?? 0) / 60
        let day = cal.ordinality(of: .day, in: .year, for: now) ?? 172
        return Clock(hour: hour, day: day)
    }
}

public extension Habitat {
    /// The catalog entry for a place: makes a `WildPlate` of it.
    static func plateInfo() -> PlateInfo {
        let p = Self.place
        return PlateInfo(id: p.key, title: p.title, subtitle: p.about, listed: p.listed) { WildPlate<Self>(seed: $0) }
    }
}
