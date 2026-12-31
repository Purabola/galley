import Foundation

/// A black hole with a tilted accretion disk, one small planet, blinking stars and a few meteor streaks.
///
/// The light paths never change, so they are traced once per grid size: each cell keeps the places where its rays
/// cross the disk. A frame only turns the disk's texture and looks it up at those places. The whole plate repeats
/// exactly every `loop` seconds.
public final class BlackHoleScene: Plate {
    public static let id = "blackhole"
    public static let title = "Black Hole"
    public static let subtitle = "tilted disk · 1 planet"

    /// Seconds until the plate repeats.
    public static let loop: Double = 144
    /// The disk texture is carried along the orbits for this long, then replaced under a cross-fade. It divides `loop`.
    private static let carry: Double = 48

    public let background = Backdrop(top: Ink(0x070D10), bottom: Ink(0x040405),
                                     light: Ink(0x293037), lightCenter: SIMD2(0.78, 0.30),
                                     lightRadius: 0.43, vignette: 0.28)
    public let glowStrength: Float = 1.15

    // MARK: Geometry (units of the hole's mass: horizon 2, shadow edge 5.196, last stable orbit 6)

    private static let eye: Float = 40
    private static let elevation: Float = 5.0 * .pi / 180
    private static let roll: Float = 20 * .pi / 180
    private static let inner: Float = 4.42
    private static let outer: Float = 23
    /// Closer in than this the light and speed stop rising, so the inner edge does not burn out or race.
    private static let calm: Float = 6
    /// Seconds for one turn at `calm`. Orbits farther out are slower, by Kepler's law.
    private static let calmTurn: Float = 75
    private static let subsamples = 2

    /// One place where a ray meets the disk.
    private struct Hit {
        var row: Float          // texture row
        var column: Float       // texture column at time 0
        var turn: Float         // columns per second
        var light: Float
        var cover: Float        // how much of what is behind it this part of the disk hides
        var tint: Int32         // 0 = fire ... tints-1 = white
        var startsRay: Bool
    }

    private struct DiskCell {
        var index: Int32
        var first: Int32
        var end: Int32
        var rim: Float          // steady light of the thin ring round the shadow
        var stroke: UInt8       // glyph along the local flow, for thin gas
    }

    private struct Star {
        var x: Double, y: Double
        var light: Float
        var ink: Ink
        var cycles: Double      // blinks per loop
        var phase: Double
        var depth: Float        // how far a blink dims it
    }

    private struct Meteor {
        var start: Double, life: Double
        var x: Double, y: Double
        var dx: Double, dy: Double
        var tail: Double
        var light: Float
    }

    private let seed: UInt64
    private let texture: [Float]
    private let stars: [Star]
    private let meteors: [Meteor]
    private let palette: [SIMD3<Float>]

    // Rebuilt when the grid changes.
    private var tracedCols = 0
    private var tracedRows = 0
    private var tracedAspect = 0.0
    private var hits: [Hit] = []
    private var diskCells: [DiskCell] = []
    private var openSky: [Bool] = []
    private var toneGlyphs: [UInt8] = []

    public init(seed: UInt64) {
        self.seed = seed
        texture = Self.makeTexture(seed: seed)
        palette = Self.makePalette()

        var rng = Rand(seed: seed ^ 0xB1AC_401E)
        var stars: [Star] = []
        for _ in 0..<620 {
            let size = pow(rng.unit(), 5)
            let warmth = rng.unit()
            let ink = warmth < 0.3 ? Ink(0xFFD9B8) : (warmth < 0.75 ? Ink(0xF2EEF0) : Ink(0xC4D2F5))
            let blinks = rng.unit() < 0.6
            stars.append(Star(
                x: rng.range(0, 4), y: rng.unit(),
                light: Float(0.43 + 0.57 * size), ink: ink,
                cycles: rng.range(14, 46).rounded(), phase: rng.unit(),
                depth: Float(blinks ? rng.range(0.65, 1) : rng.range(0.05, 0.25))
            ))
        }
        self.stars = stars

        // Two loose showers per loop and a few loners. All fall roughly the same way, as from one radiant.
        var meteors: [Meteor] = []
        func add(at start: Double) {
            let angle = rng.range(0.50, 0.66)
            let speed = rng.range(0.40, 0.62)
            meteors.append(Meteor(
                start: start, life: rng.range(0.7, 1.2),
                x: rng.range(0.19, 0.58), y: rng.range(0.04, 0.39),
                dx: -cos(angle) * speed, dy: sin(angle) * speed,
                tail: rng.range(0.10, 0.18), light: Float(rng.range(0.8, 1))
            ))
        }
        for start in [9.0, 38, 64, 87, 131] { add(at: start + rng.range(0, 6)) }
        for shower in [24.0, 106] {
            for _ in 0..<5 { add(at: shower + rng.range(0, 5)) }
        }
        self.meteors = meteors
    }

    // MARK: - Frame

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        if canvas.cols != tracedCols || canvas.rows != tracedRows || canvas.cellAspect != tracedAspect {
            trace(canvas)
        }
        var t = time.truncatingRemainder(dividingBy: Self.loop)
        if t < 0 { t += Self.loop }

        drawStars(t, &canvas)
        drawMeteors(t, &canvas)
        drawDisk(t, &canvas)
        drawPlanet(&canvas)
    }

    private func drawDisk(_ t: Double, _ canvas: inout GlyphCanvas) {
        // Two copies of the texture, half a period apart. Each is swapped for a new patch while it is invisible.
        // Without this the faster inner orbits would wind the texture into ever finer spirals.
        struct Layer { var age: Float, weight: Float, base: Int }
        func layer(_ shift: Double) -> Layer {
            let p = t / Self.carry + shift
            let whole = floor(p)
            let f = p - whole
            let patch = Int(whole) % Self.patches
            return Layer(age: Float((f - 0.5) * Self.carry), weight: Float(sin(f * .pi)),
                         base: patch * Self.texRows * Self.texCols)
        }
        // sin and cos weights: their squares add to 1, so the contrast stays level through the fade.
        let a = layer(0), b = layer(0.5)
        let samples = Float(Self.subsamples * Self.subsamples)
        let rowStride = Self.texCols
        let mask = Self.texCols - 1
        let toneCount = Float(toneGlyphs.count - 1)

        texture.withUnsafeBufferPointer { tex in
        hits.withUnsafeBufferPointer { hits in
        palette.withUnsafeBufferPointer { palette in
        toneGlyphs.withUnsafeBufferPointer { glyphs in
        canvas.cells.withUnsafeMutableBufferPointer { cells in
            @inline(__always) func look(_ l: Layer, _ h: Hit) -> Float {
                let c = h.column + h.turn * l.age + Float(rowStride * 4)
                let ci = Int(c), ri = Int(h.row)
                let cf = c - Float(ci), rf = h.row - Float(ri)
                let c0 = ci & mask, c1 = (ci + 1) & mask
                let r0 = l.base + ri * rowStride, r1 = r0 + rowStride
                let top = tex[r0 + c0] + (tex[r0 + c1] - tex[r0 + c0]) * cf
                let low = tex[r1 + c0] + (tex[r1 + c1] - tex[r1 + c0]) * cf
                return top + (low - top) * rf
            }
            for cell in diskCells {
                var sum = SIMD3<Float>(repeating: 0)
                var through: Float = 1
                for k in Int(cell.first)..<Int(cell.end) {
                    let h = hits[k]
                    if h.startsRay { through = 1 }
                    let n = look(a, h) * a.weight + look(b, h) * b.weight
                    // Limit flares so a passing knot cannot wash out an entire arc.
                    let gas = min(2.6, exp(n))
                    let light = h.light * gas
                    let step = min(Float(Self.paletteSteps - 1), sqrt(light) * Self.paletteScale)
                    sum += palette[Int(h.tint) * Self.paletteSteps + Int(step)] * (light * through)
                    through *= 1 - min(1, h.cover * (0.45 + 0.55 * gas))
                }
                sum /= samples
                sum += Self.white * cell.rim
                let level = sum.max()
                if level < 0.022 { continue }
                let tone = 1 - exp(-(level - 0.02) * 1.9)
                let i = Int(cell.index)
                // Colour carries most of the light, because the heaviest glyph covers only a quarter of its cell.
                let lift = (0.30 + 0.70 * tone) / level * min(1, tone * 6)
                let ink = sum * lift
                cells[i].glyph = tone < 0.34 && tone > 0.15 ? cell.stroke : glyphs[Int(tone.squareRoot() * toneCount)]
                cells[i].ink = Ink(r: ink.x, g: ink.y, b: ink.z)
                cells[i].density = tone
                // The hottest gas also spills light around itself.
                let spill = min(2.35, max(0, level - 0.48) * 1.1) + cell.rim * 1.2
                cells[i].glow = Ink(r: ink.x * spill, g: ink.y * spill, b: ink.z * spill)
            }
        }}}}}
    }

    private func drawStars(_ t: Double, _ canvas: inout GlyphCanvas) {
        for s in stars where s.x < canvas.worldAspect {
            let x = Int(s.x / canvas.worldAspect * Double(canvas.cols))
            let y = Int(s.y * Double(canvas.rows))
            guard let i = canvas.cellIndex(x, y), openSky[i] else { continue }
            let wave = 0.5 + 0.5 * sin((t / Self.loop * s.cycles + s.phase) * 2 * .pi)
            let light = s.light * (1 - s.depth * Float(wave * wave * wave))
            guard light > 0.05 else { continue }
            let mark: Character = light > 0.57 ? "@" : (light > 0.36 ? "*" : (light > 0.21 ? "+" : "."))
            canvas.put(x: x, y: y, character: mark, ink: s.ink.scaled(min(1, 0.32 + light)), density: light)
            canvas.cells[i].glow = s.ink.scaled(6 * light * light)
            // At fine detail a single glyph is only a few pixels wide.
            if light > 0.55 && canvas.rows >= 120 {
                let ray = (light - 0.55) * 2
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    guard let j = canvas.cellIndex(x + dx, y + dy), openSky[j], canvas.cells[j].glyph == 0 else { continue }
                    canvas.put(x: x + dx, y: y + dy, character: dx == 0 ? "|" : "-",
                               ink: s.ink.scaled(ray), density: ray)
                }
            }
        }
    }

    private func drawMeteors(_ t: Double, _ canvas: inout GlyphCanvas) {
        for m in meteors {
            let age = t - m.start
            guard age > 0, age < m.life else { continue }
            let p = age / m.life
            let fade = Float(sin(p * .pi).squareRoot())
            let speed = (m.dx * m.dx + m.dy * m.dy).squareRoot()
            let ux = m.dx / speed, uy = m.dy / speed
            let hx = m.x * canvas.worldAspect + m.dx * age, hy = m.y + m.dy * age
            let tail = min(m.tail, speed * age)
            let glyph = canvas.glyphIndex(of: "/")  // all trails rise toward the right
            let core = canvas.glyphIndex(of: "#")
            let head = canvas.glyphIndex(of: "@")
            let steps = max(2, Int(tail / (canvas.cellW * 0.5)))
            for k in stride(from: steps, through: 0, by: -1) {
                let back = Double(k) / Double(steps)
                let wx = hx - ux * tail * back, wy = hy - uy * tail * back
                guard wx >= 0, wy >= 0 else { continue }
                let x = Int(wx / canvas.worldAspect * Double(canvas.cols)), y = Int(wy * Double(canvas.rows))
                guard let i = canvas.cellIndex(x, y), openSky[i] else { continue }
                let light = m.light * fade * Float(1 - back)
                guard light > 0.04 else { continue }
                let ink = Ink(0xFFF0DC).mix(Ink(0xAFCAFF), Float(back))
                canvas.put(x: x, y: y, glyph: k == 0 ? head : (back < 0.16 ? core : glyph),
                           ink: ink.scaled(light.squareRoot()), density: light)
                canvas.cells[i].glow = ink.scaled((k == 0 ? 28 : 5) * light)
            }
        }
    }

    /// The small dark world left of the hole, lit only on the side that faces it.
    private func drawPlanet(_ canvas: inout GlyphCanvas) {
        let view = Self.framing(canvas.worldAspect)
        let cx = view.x - 2.28 * view.size, cy = view.y + 0.14 * view.size
        let radius = max(0.07 * view.size, canvas.cellH * 1.7)
        let x0 = Int((cx - radius) / canvas.cellW), x1 = Int((cx + radius) / canvas.cellW)
        let y0 = Int((cy - radius) / canvas.cellH), y1 = Int((cy + radius) / canvas.cellH)
        for y in y0...y1 {
            for x in x0...x1 {
                guard let i = canvas.cellIndex(x, y) else { continue }
                let nx = ((Double(x) + 0.5) * canvas.cellW - cx) / radius
                let ny = ((Double(y) + 0.5) * canvas.cellH - cy) / radius
                let d = nx * nx + ny * ny
                guard d <= 1 else { continue }
                canvas.cells[i] = Cell()        // it hides the stars behind it
                let nz = (1 - d).squareRoot()
                let lit = max(0, nx * 0.92 + ny * 0.12 - nz * 0.22)
                let light = 0.05 + 0.95 * smoothstep(0, 0.75, lit)
                canvas.put(x: x, y: y, character: light > 0.5 ? "@" : (light > 0.15 ? "o" : ":"),
                           ink: Ink(0xF3DCC8).scaled(Float(0.12 + 0.88 * light)), density: Float(light))
                canvas.cells[i].glow = Ink(0xFFEADB).scaled(Float(light * light * 0.75))
            }
        }
    }

    // MARK: - Light paths

    /// Where the hole sits and the radius of its shadow, in world units: upper right, partly out of frame.
    private static func framing(_ worldAspect: Double) -> (x: Double, y: Double, size: Double) {
        let fit = min(1, worldAspect / 1.4)
        let size = 0.273 * fit
        return (worldAspect - size * 0.89, 0.43, size)
    }

    private func trace(_ canvas: GlyphCanvas) {
        let cols = canvas.cols, rows = canvas.rows
        tracedCols = cols
        tracedRows = rows
        tracedAspect = canvas.cellAspect

        // Glyphs in order of measured coverage, light to heavy.
        toneGlyphs = Array(" .:-~;+<vcrzxnu*oahkZCXwqdb#O&80%$WMQ").map { canvas.glyphIndex(of: $0) }
        let strokes: [UInt8] = Array("-/|\\").map { canvas.glyphIndex(of: $0) }

        let view = Self.framing(canvas.worldAspect)
        let shadow = 5.19615 * (1 - 2 / Self.eye).squareRoot() / Self.eye
        let focal = Float(view.size) * (1 - shadow * shadow).squareRoot() / shadow

        let ce = cos(Self.elevation), se = sin(Self.elevation)
        let eye = SIMD3<Float>(ce, 0, se) * Self.eye
        let forward = SIMD3<Float>(-ce, 0, -se)
        let right = SIMD3<Float>(0, 1, 0)
        let up = SIMD3<Float>(-se, 0, ce)
        let cr = cos(Self.roll), sr = sin(Self.roll)
        let n = Self.subsamples
        let aspect = Float(canvas.worldAspect)
        let cellAspect = Float(canvas.cellAspect)
        // Keep the photon ring at least one subpixel wide on coarse grids.
        let rimImpact: Float = 5.32
        let rimWidth = max(0.055, rimImpact / (Float(view.size) * Float(rows * n)))

        struct Row { var hits: [Hit] = []; var cells: [DiskCell] = []; var open: [Bool] = [] }
        var traced = [Row](repeating: Row(), count: rows)
        traced.withUnsafeMutableBufferPointer { out in
            let out = UncheckedRows(base: out.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: rows) { y in
                var row = Row()
                row.open.reserveCapacity(cols)
                // Let the light die away before it reaches the menu bar.
                let exposure = Float(0.13 + 0.87 * smoothstep(0, 0.21, Double(y) / Double(rows)))
                for x in 0..<cols {
                    let first = row.hits.count
                    var open = true
                    var flow = SIMD2<Float>(1, 0)
                    var flowLight: Float = 0
                    var rim: Float = 0
                    for s in 0..<(n * n) {
                        let sx = (Float(x) + (Float(s % n) + 0.5) / Float(n)) / Float(cols) * aspect - Float(view.x)
                        let sy = Float(view.y) - (Float(y) + (Float(s / n) + 0.5) / Float(n)) / Float(rows)
                        // Undo the roll, so the disk is level in the traced frame.
                        let px = sx * cr + sy * sr, py = -sx * sr + sy * cr
                        let ray = (forward * focal + right * px + up * py)
                        let dir = ray / (ray * ray).sum().squareRoot()
                        var starts = true
                        var clear: Float = 1
                        let escaped = Self.follow(from: eye, dir) { point, heading in
                            guard var hit = Self.shade(point, heading) else { return }
                            hit.light *= exposure
                            if point.x > 0 { clear *= 1 - hit.cover }
                            hit.startsRay = starts
                            starts = false
                            row.hits.append(hit)
                            if hit.light > flowLight {
                                flowLight = hit.light
                                // Orbit direction, seen on screen. Close to the hole the far side is bent
                                // into arcs round the shadow, so there it runs round the shadow too.
                                if point.x > 0 || abs(px) > 1.6 * Float(view.size) {
                                    let v = SIMD3<Float>(-point.y, point.x, 0)
                                    let vx = v.y, vy = v.x * -se
                                    flow = SIMD2(vx * cr - vy * sr, vx * sr + vy * cr)
                                } else {
                                    let q = SIMD2<Float>(-py, px)
                                    flow = SIMD2(q.x * cr - q.y * sr, q.x * sr + q.y * cr)
                                }
                            }
                        }
                        // Rays that only just escape circle the hole and pile up into one thin bright line.
                        let d = (Self.impact(eye, dir) - rimImpact) / rimWidth
                        // Horizontal arcs occupy fewer cells because the glyphs are tall.
                        let gain = 1 + (1 / cellAspect - 1) * abs(sy) / Float(view.size)
                        rim += exp(-d * d) * clear * 3.6 * gain
                        if !escaped || !starts { open = false }
                    }
                    row.open.append(open)
                    rim *= exposure / Float(n * n)
                    if row.hits.count > first || rim > 0.02 {
                        var angle = atan2(flow.y, flow.x) * 180 / .pi
                        if angle < 0 { angle += 180 }
                        let way = angle < 22.5 || angle > 157.5 ? 0 : (angle < 67.5 ? 1 : (angle < 112.5 ? 2 : 3))
                        row.cells.append(DiskCell(index: Int32(y * cols + x), first: Int32(first),
                                                  end: Int32(row.hits.count), rim: rim, stroke: strokes[way]))
                    }
                }
                out.base[y] = row
            }
        }

        hits.removeAll(keepingCapacity: true)
        diskCells.removeAll(keepingCapacity: true)
        openSky.removeAll(keepingCapacity: true)
        for row in traced {
            let base = Int32(hits.count)
            hits.append(contentsOf: row.hits)
            openSky.append(contentsOf: row.open)
            for var cell in row.cells {
                cell.first += base
                cell.end += base
                diskCells.append(cell)
            }
        }
    }

    /// Lets the row loop write to separate elements from several threads.
    private struct UncheckedRows<T>: @unchecked Sendable { let base: UnsafeMutablePointer<T> }

    /// How far from the hole's centre the ray would pass if space were flat, for an eye far away.
    private static func impact(_ p: SIMD3<Float>, _ v: SIMD3<Float>) -> Float {
        let h = SIMD3<Float>(p.y * v.z - p.z * v.y, p.z * v.x - p.x * v.z, p.x * v.y - p.y * v.x)
        return (h * h).sum().squareRoot() / (1 - 2 / eye).squareRoot()
    }

    /// Follows one ray backwards from the eye through the bent space round the hole. Calls `crossing` each time it
    /// passes through the disk's plane. Returns false when the hole swallows it.
    private static func follow(from eye: SIMD3<Float>, _ dir: SIMD3<Float>,
                               crossing: (SIMD3<Float>, SIMD3<Float>) -> Void) -> Bool {
        var p = eye, v = dir
        let h = SIMD3<Float>(p.y * v.z - p.z * v.y, p.z * v.x - p.x * v.z, p.x * v.y - p.y * v.x)
        let pull = -3 * (h * h).sum()
        @inline(__always) func bend(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let r2 = (p * p).sum()
            return p * (pull / (r2 * r2 * r2.squareRoot()))
        }
        for _ in 0..<600 {
            let r = (p * p).sum().squareRoot()
            if r < 2.02 { return false }
            if r > eye.x + 6, (p * v).sum() > 0 { return true }
            let step = min(1.5, max(0.02, 0.07 * (r - 1.2)))
            let half = v + bend(p) * (step * 0.5)
            let q = p + half * step
            if (p.z > 0) != (q.z > 0) {
                let f = p.z / (p.z - q.z)
                crossing(p + (q - p) * f, half)
            }
            v = half + bend(q) * (step * 0.5)
            p = q
        }
        return false
    }

    /// The fixed part of the light at one point of the disk, seen along `heading`.
    private static func shade(_ p: SIMD3<Float>, _ heading: SIMD3<Float>) -> Hit? {
        let r = (p.x * p.x + p.y * p.y).squareRoot()
        guard r > inner, r < outer else { return nil }

        // The left side comes towards us, so it is brighter. The true effect would leave the right side almost
        // black, so it is softened.
        let rc = max(r, calm)
        let beta = 1 / (rc - 2).squareRoot()
        let orbit = SIMD3<Float>(-p.y, p.x, 0) / r
        let speed = (heading * heading).sum().squareRoot()
        let towards = -(orbit * heading).sum() / speed
        let shift = (1 - 3 / rc).squareRoot() / (1 - beta * towards)
        let beam = pow(shift, 0.55)

        let near = Float(smoothstep(-5, 7, Double(p.x)))
        let edge = Float(smoothstep(Double(inner), Double(inner) + 0.9, Double(r)))
            * Float(1 - smoothstep(9, Double(outer), Double(r)))
        let heat = pow(calm / rc, 2.52)
        // The direct view of the inner disk makes the bright band across the shadow.
        let light = heat * beam * edge * (4.4 + 5.8 * near)
        guard light > 0.002 else { return nil }

        let white = (1 - near) * 0.36 + near * heat * 0.76
        let row = (r - inner) / (outer - inner)
        let phi = atan2(p.y, p.x) / (2 * .pi) + 0.5
        return Hit(
            row: row.squareRoot() * Float(texRows - 2),
            column: phi * Float(texCols),
            turn: -Float(texCols) / calmTurn * pow(calm / rc, 1.5),
            light: light,
            cover: edge * (0.55 + 0.4 * near),
            tint: Int32((white * Float(tints - 1)).rounded()),
            startsRay: false
        )
    }

    // MARK: - Tables

    private static let texRows = 160
    private static let texCols = 1024     // a power of two, so columns wrap with a mask
    private static let patches = 3
    private static let white = SIMD3<Float>(1, 0.91, 0.865)
    private static let tints = 8
    private static let paletteSteps = 256
    private static let paletteScale: Float = 100

    /// Colour (largest channel 1) by light and tint, from ember brown through orange to white.
    private static func makePalette() -> [SIMD3<Float>] {
        let fire: [(Float, SIMD3<Float>)] = [
            (0.00, SIMD3(1, 0.52, 0.38)), (0.25, SIMD3(1, 0.58, 0.39)), (0.55, SIMD3(1, 0.68, 0.50)),
            (1.10, SIMD3(1, 0.79, 0.68)), (2.00, SIMD3(1, 0.87, 0.79)), (6.60, SIMD3(1, 0.98, 0.97)),
        ]
        var table: [SIMD3<Float>] = []
        for tint in 0..<tints {
            let w = Float(tint) / Float(tints - 1)
            for i in 0..<paletteSteps {
                let root = Float(i) / paletteScale
                let light = root * root
                var c = fire[fire.count - 1].1
                for k in 1..<fire.count where light < fire[k].0 {
                    let f = (light - fire[k - 1].0) / (fire[k].0 - fire[k - 1].0)
                    c = fire[k - 1].1 + (fire[k].1 - fire[k - 1].1) * f
                    break
                }
                // Even white arcs cool to amber where they thin out.
                let k = w * min(1, 0.35 + light)
                table.append(c + (white - c) * k)
            }
        }
        return table
    }

    /// Log density of the gas, in rows of radius and columns of angle. Wraps in angle.
    private static func makeTexture(seed: UInt64) -> [Float] {
        let plane = texRows * texCols
        var out = [Float](repeating: 0, count: plane * patches)
        out.withUnsafeMutableBufferPointer { buffer in
            let out = UncheckedRows(base: buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: patches * texRows) { line in
                let patch = line / texRows, row = line % texRows
                let salt = seed &+ UInt64(patch * 101)
                let v = Double(row) / Double(texRows)
                for col in 0..<texCols {
                    let u = Double(col) / Double(texCols)
                    // Bend the lanes a little, so they braid and curl instead of lying as clean grooves.
                    let warp = noise(u * 14, v * 5, 14, salt &+ 7) - 0.5
                    let curl = noise(u * 40, v * 14, 40, salt &+ 8) - 0.5
                    let y = v + warp * 0.018 + curl * 0.008
                    var sum = 0.0
                    sum += (noise(u * 8, y * 12, 8, salt &+ 1) - 0.5) * 0.7
                    sum += (noise(u * 27, y * 43, 27, salt &+ 2) - 0.5) * 1.3
                    sum += (noise(u * 48, y * 72, 48, salt &+ 3) - 0.5) * 1.2
                    sum += (noise(u * 150, y * 105, 150, salt &+ 4) - 0.5) * 0.8
                    out.base[patch * plane + row * texCols + col] = Float(sum * 1.38 - 0.17)
                }
            }
        }
        return out
    }

    private static func noise(_ x: Double, _ y: Double, _ wrap: Int, _ salt: UInt64) -> Double {
        let xf = floor(x), yf = floor(y)
        let fx = x - xf, fy = y - yf
        let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
        let x0 = Int(xf) % wrap, x1 = (x0 + 1) % wrap, y0 = Int(yf)
        let a = lattice(x0, y0, salt), b = lattice(x1, y0, salt)
        let c = lattice(x0, y0 + 1, salt), d = lattice(x1, y0 + 1, salt)
        let top = a + (b - a) * ux, low = c + (d - c) * ux
        return top + (low - top) * uy
    }

    private static func lattice(_ x: Int, _ y: Int, _ salt: UInt64) -> Double {
        var z = UInt64(bitPattern: Int64(x)) &* 0x9E37_79B9_7F4A_7C15
            ^ UInt64(bitPattern: Int64(y)) &* 0xC2B2_AE3D_27D4_EB4F ^ (salt &* 0x1656_67B1_9E37_79F9)
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
}
