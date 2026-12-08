import Foundation

// MARK: - Glyph tables

/// 4x4 ordered-dither thresholds. Shading picks between two neighbouring
/// ramp steps with these, so a gradient reads as an even, calm texture
/// instead of random grain.
fileprivate let bayer4: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }

/// Ramp indices resolved once per frame, so the per-cell loops never search
/// the ramp string.
fileprivate struct Glyphs {
    private var lut = [UInt8](repeating: 0, count: 128)
    /// Light to heavy, for solid shaded bodies (owl, bark, caps).
    var solid: [UInt8] = []
    /// Light to heavy, for lit air: fog, glow, beams.
    var air: [UInt8] = []
    /// Light to heavy, for leaf masses.
    var leaf: [UInt8] = []

    init(ramp: [Character]) {
        for (i, c) in ramp.enumerated() {
            if let a = c.asciiValue, Int(a) < 128 {
                lut[Int(a)] = UInt8(truncatingIfNeeded: i + 1)
            }
        }
        solid = Self.pack(".:;+*#%@", lut)
        air = Self.pack(".`':", lut)
        leaf = Self.pack(".,;*&%", lut)
        // A ramp without these characters must not leave a list empty:
        // fall back to the ramp's heaviest glyph so indexing stays valid.
        let heaviest = UInt8(truncatingIfNeeded: max(1, ramp.count))
        if solid.isEmpty { solid = [heaviest] }
        if air.isEmpty { air = [heaviest] }
        if leaf.isEmpty { leaf = [heaviest] }
    }

    private static func pack(_ s: String, _ lut: [UInt8]) -> [UInt8] {
        s.compactMap { c in
            guard let a = c.asciiValue, Int(a) < 128, lut[Int(a)] > 0 else { return nil }
            return lut[Int(a)]
        }
    }

    @inline(__always)
    func g(_ ch: Character) -> UInt8 {
        guard let a = ch.asciiValue, Int(a) < 128 else { return 0 }
        return lut[Int(a)]
    }
}

/// Pick a glyph for a level 0...1 from a ramp, dithered between neighbours.
/// `floor` keeps solid bodies free of holes; air passes 0 so the darkest
/// cells stay empty.
@inline(__always)
fileprivate func dithered(_ ramp: [UInt8], _ level: Double, _ c: Int, _ r: Int, floor minIndex: Int = 0) -> UInt8 {
    let n = ramp.count
    guard n > 0 else { return 0 }
    let f = max(0, min(1, level)) * Double(n)
    var i = Int(f + bayer4[(r & 3) << 2 | (c & 3)])
    i = max(i, minIndex)
    if i <= 0 { return 0 }
    return ramp[min(n, i) - 1]
}

/// Like `dithered`, but with a hashed threshold: irregular grain for sparse
/// texture (fog, loam), where an ordered pattern would show as a dot grid.
@inline(__always)
fileprivate func stippled(_ ramp: [UInt8], _ level: Double, _ c: Int, _ r: Int, _ s: UInt64) -> UInt8 {
    let n = ramp.count
    guard n > 0 else { return 0 }
    let f = max(0, min(1, level)) * Double(n)
    let i = Int(f + hash2(c, r, s))
    if i <= 0 { return 0 }
    return ramp[min(n, i) - 1]
}

// MARK: - Scene

/// The forest at 05:40. A tawny owl at the end of its night sits on a mossy
/// limb, rim-lit by the first pale glow coming through the fog. It dozes,
/// blinks, now and then opens its eyes wide and looks round. Everything else
/// (trunks in the fog, soft light shafts, foxfire caps, a few fireflies)
/// stays quiet texture around it.
public struct UnderstoryScene: Plate {
    public static let id = "understory"
    public static let title = "Understory"
    public static let subtitle = "05:40 · fog"

    public let seed: UInt64

    public init(seed: UInt64 = 0x5EED_0540) {
        self.seed = seed
    }

    // MARK: Surface

    public var background: Backdrop {
        Backdrop(
            top: Ink(0x0A1215),
            bottom: Ink(0x030606),
            light: Ink(r: 0.150, g: 0.112, b: 0.072),
            glowInk: Ink(0xE6B07A),
            lightCenter: SIMD2(0.48, 0.48),
            lightRadius: 0.34,
            vignette: 0.66
        )
    }

    public var glowStrength: Float { 1.6 }

    // MARK: Palette

    private static let fogCool = Ink(0x86A0A6)
    private static let fogDeep = Ink(0x41565C)
    private static let dawn = Ink(0xEDBF8A)
    private static let dawnHot = Ink(0xFFE4BE)

    private static let barkDark = Ink(0x1A2020)
    private static let barkFill = Ink(0x3F4A47)
    private static let barkRim = Ink(0xC89A68)
    private static let moss = Ink(0x6F8C50)
    private static let mossLit = Ink(0xB8CA88)
    private static let leafDark = Ink(0x1C2A1C)
    private static let leafMid = Ink(0x3F5A36)
    private static let leafLit = Ink(0x9DB27A)
    private static let soil = Ink(0x2A2620)

    private static let owlBody = Ink(0xB48A5C)
    private static let owlDark = Ink(0x5C4230)
    private static let owlPale = Ink(0xF4E2C0)
    private static let owlDisc = Ink(0xE6CDA2)
    private static let owlRim = Ink(0x3A2A1E)
    private static let iris = Ink(0xFFB040)
    private static let irisHot = Ink(0xFFE08A)
    private static let pupil = Ink(0x120A05)
    private static let beak = Ink(0xC8BBA2)
    private static let rimLight = Ink(0xFFD7A2)

    private static let foxfire = Ink(0x86F2CC)
    private static let foxStem = Ink(0xC4DCCF)
    private static let firefly = Ink(0xDDF28A)

    // MARK: - Layout

    /// Everything the passes share, worked out once per frame from the
    /// canvas width. The owl sits on the right third; the glow it is lit
    /// by sits just behind its left shoulder.
    fileprivate struct Stage {
        let w: Double
        let t: Double
        let owlX: Double
        let owlTop: Double
        let owlH: Double
        let footY: Double
        let glowX: Double
        let glowY: Double
        let trunkX: Double
        let trunkR: Double
        let frameX: Double
        let frameR: Double
        let tipX: Double
        let beamSrc: SIMD2<Double>

        init(w: Double, t: Double) {
            self.w = w
            self.t = t
            owlH = 0.60
            owlTop = 0.125
            owlX = w * 0.620
            footY = owlTop + owlH * 0.985
            glowX = owlX - 0.24
            glowY = 0.50
            trunkR = 0.072
            trunkX = max(owlX + 0.30, w * 0.925)
            frameR = 0.050
            frameX = w * 0.030
            tipX = owlX - 0.34
            beamSrc = SIMD2(owlX - 0.62, -0.18)
        }
    }

    // MARK: - Entry

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let st = Stage(w: canvas.worldAspect, t: time)
        let gs = Glyphs(ramp: canvas.ramp)
        drawWorld(st, canvas: &canvas, gs: gs)
        drawCanopy(st, canvas: &canvas, gs: gs)
        drawMotes(st, canvas: &canvas, gs: gs)
        drawBranch(st, canvas: &canvas, gs: gs)
        drawOwl(st, canvas: &canvas, gs: gs)
        drawMushrooms(st, canvas: &canvas, gs: gs)
        drawFerns(st, canvas: &canvas, gs: gs)
        drawFireflies(st, canvas: &canvas, gs: gs)
    }

    // MARK: - Shared fields

    /// The ground line: uneven, never level.
    @inline(__always)
    private func surfaceY(_ x: Double) -> Double {
        0.886 + 0.012 * sin(x * 2.3 + 1.1) + 0.006 * sin(x * 6.1 + 0.4)
    }

    /// Smooth 2D value noise: blobs, not grain.
    @inline(__always)
    private func blob(_ x: Double, _ y: Double, _ s: UInt64) -> Double {
        let xi = Int(floor(x)), yi = Int(floor(y))
        let fx = x - Double(xi), fy = y - Double(yi)
        let sx = fx * fx * (3 - 2 * fx)
        let sy = fy * fy * (3 - 2 * fy)
        let a = hash2(xi, yi, s)
        let b = hash2(xi + 1, yi, s)
        let c = hash2(xi, yi + 1, s)
        let d = hash2(xi + 1, yi + 1, s)
        let top = a + (b - a) * sx
        let bot = c + (d - c) * sx
        return top + (bot - top) * sy
    }

    /// Light shafts: angle from straight down (radians), half-width at the
    /// source, spread per unit length, strength, phase. They fan out of a
    /// gap in the canopy up and to the left of the owl.
    private static let beams: [(Double, Double, Double, Double, Double)] = [
        (0.34, 0.012, 0.055, 0.46, 0.0),
        (0.55, 0.010, 0.045, 0.30, 2.1),
        (0.17, 0.008, 0.038, 0.22, 4.0),
    ]

    /// Lit air at a point: brightness 0...1 and how warm it is 0...1.
    @inline(__always)
    private func air(_ st: Stage, _ x: Double, _ y: Double, _ fogN: Double) -> (Double, Double) {
        // The pale glow low behind the trees, behind the owl's left shoulder.
        let gx = (x - st.glowX) / 0.44
        let gy = (y - st.glowY) / 0.20
        let g = exp(-(gx * gx + gy * gy))
        let core = exp(-(gx * gx + gy * gy) * 4.0)

        // Shafts: soft-edged, only visible where there is fog to catch them.
        var b = 0.0
        let rx = x - st.beamSrc.x
        let ry = y - st.beamSrc.y
        for beam in Self.beams {
            let dx = sin(beam.0), dy = cos(beam.0)
            let along = rx * dx + ry * dy
            if along <= 0 { continue }
            let perp = rx * dy - ry * dx
            let half = beam.1 + along * beam.2
            let k = perp / half
            if abs(k) >= 1 { continue }
            let prof = (1 - k * k) * (1 - k * k)
            let breath = 0.75 + 0.25 * sin(st.t * 0.09 + beam.4)
            let fade = smoothstep(0.10, 0.40, along) * (1 - smoothstep(0.80, 1.20, along))
            b += beam.3 * breath * prof * fade
        }

        // Ground fog bank.
        let bank = smoothstep(0.60, 0.88, y)
        let dens = 0.55 + 0.80 * (fogN - 0.5)

        let lum = 0.020 + 0.24 * g * (0.6 + 0.6 * dens) + 0.22 * core + b * (0.45 + 0.55 * dens) + bank * 0.15 * (0.5 + 0.8 * dens)
        let warm = min(1, (0.24 * g + 0.22 * core + b * 0.6) / max(0.001, lum))
        return (lum, warm)
    }

    /// Ink for lit air at a brightness and warmth.
    @inline(__always)
    private func airInk(_ lum: Double, _ warm: Double, _ core: Double = 0) -> Ink {
        let base = Self.fogCool.mix(Self.dawn, Float(warm * 0.85))
        let hot = base.mix(Self.dawnHot, Float(core))
        return hot.scaled(Float(min(1.0, 0.30 + 1.10 * lum)))
    }

    // MARK: - World pass

    /// One pass over every cell: canopy, near trunks, far trunks in the fog,
    /// the lit air, the floor. Each cell takes whatever is nearest.
    private func drawWorld(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let ch = canvas.cellH
        let t = st.t

        // Far trunks: x, half-width, opacity, lean. Two depths.
        var far: [(Double, Double, Double, Double)] = []
        var rng = Rand(seed: seed &+ 3)
        let farCount = max(3, Int(st.w * 3.2))
        for i in 0..<farCount {
            let slot = (Double(i) + rng.range(0.15, 0.85)) / Double(farCount) * (st.trunkX - st.frameR * 2)
            let near = rng.unit() > 0.55
            far.append((
                st.frameX + slot,
                near ? rng.range(0.020, 0.030) : rng.range(0.009, 0.016),
                near ? rng.range(0.50, 0.62) : rng.range(0.24, 0.36),
                rng.range(-0.035, 0.035)
            ))
        }

        let sway = 0.006 * sin(t * 0.17)
        let drift = t * 0.010

        for c in 0..<cols {
            let x = (Double(c) + 0.5) * cw
            let floorY = surfaceY(x)
            // Near trunk geometry (cylinders, slight lean).
            for r in 0..<rows {
                let y = (Double(r) + 0.5) * ch
                let i = r * cols + c
                let fogN = blob(x * 2.4 + drift, y * 5.5, seed &+ 21) * 0.7
                    + blob(x * 6.0 - drift * 1.6, y * 13.0, seed &+ 22) * 0.3

                // Big right trunk.
                let tx = st.trunkX - 0.030 * (y - 0.5) + 0.006 * sin(y * 7.0)
                let tR = st.trunkR * (1 + 0.10 * smoothstep(0.70, 0.90, y) + 0.4 * smoothstep(0.84, 0.92, y))
                let tu = (x - tx) / tR
                if abs(tu) < 1 && y < floorY + 0.01 {
                    shadeTrunk(st, canvas: &canvas, gs: gs, i: i, c: c, r: r, u: tu, x: x, y: y,
                               fogN: fogN, rimSide: -1, rimK: 1.0, fillK: 1.0)
                    continue
                }
                // Thin frame trunk, half out of frame on the left.
                let fx = st.frameX + 0.020 * (y - 0.5)
                let fu = (x - fx) / (st.frameR * (1 + 0.25 * smoothstep(0.80, 0.92, y)))
                if abs(fu) < 1 && y < floorY + 0.01 {
                    shadeTrunk(st, canvas: &canvas, gs: gs, i: i, c: c, r: r, u: fu, x: x, y: y,
                               fogN: fogN, rimSide: 1, rimK: 0.45, fillK: 0.45)
                    continue
                }

                if y > floorY {
                    // Forest floor: dark loam under a mossy lip, ground fog over it.
                    let depth = y - floorY
                    let (al, aw) = air(st, x, floorY - 0.01, fogN)
                    let lip = 1 - smoothstep(0.0, 0.020, depth)
                    let n = hash2(c, r, seed &+ 41)
                    var lum = 0.04 + 0.05 * n + lip * (0.10 + 0.45 * al)
                    lum *= 1 - 0.5 * smoothstep(0.02, 0.12, depth)
                    var ink = Self.soil.mix(Self.moss, Float(lip * 0.8))
                    ink = ink.mix(airInk(al, aw), Float(lip * 0.35))
                    let g: UInt8
                    if lip > 0.6 {
                        g = n > 0.5 ? gs.g("~") : (n > 0.2 ? gs.g("-") : gs.g("_"))
                    } else {
                        g = stippled(gs.solid, lum, c, r, seed &+ 42)
                    }
                    if g > 0 {
                        canvas.cells[i].glyph = g
                        canvas.cells[i].ink = ink.scaled(Float(0.40 + 1.1 * lum))
                        canvas.cells[i].density = Float(0.02 + 0.10 * lip * al)
                    }
                    continue
                }

                // Lit air, with far trunks standing in it as silhouettes.
                var (lum, warm) = air(st, x, y, fogN)
                let gx = (x - st.glowX) / 0.44, gy = (y - st.glowY) / 0.20
                let core = exp(-(gx * gx + gy * gy) * 4.0)
                let bank = smoothstep(0.62, 0.88, y)
                for tr in far {
                    let cx = tr.0 + tr.3 * (y - 0.5)
                    let hw = tr.1 * (1 + 0.6 * smoothstep(0.80, 0.90, y))
                    let d = abs(x - cx) / hw
                    if d < 1 {
                        let edgeSoft = 1 - smoothstep(0.75, 1.0, d)
                        let op = tr.2 * edgeSoft * (1 - 0.75 * bank)
                        lum = lum * (1 - op) + 0.012 * op
                        warm *= 1 - op * 0.6
                    }
                }
                let g = stippled(gs.air, (lum - 0.15) * 2.2, c, r, seed &+ 23)
                if g > 0 {
                    canvas.cells[i].glyph = g
                    canvas.cells[i].ink = airInk(lum, warm, core * 0.6)
                    canvas.cells[i].density = Float(lum * lum * 0.7)
                }
            }
        }
    }

    /// A trunk cell: a cylinder of furrowed bark, lit softly from the front
    /// left, with a warm rim on the side that faces the glow. Bark texture
    /// comes from stretched noise, not dithering, so it reads as ridges
    /// rather than a dot grid. Its foot dissolves into the ground fog.
    @inline(__always)
    private func shadeTrunk(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs, i: Int, c: Int, r: Int,
                            u: Double, x: Double, y: Double, fogN: Double, rimSide: Double, rimK: Double,
                            fillK: Double) {
        let nz = (max(0, 1 - u * u)).squareRoot()
        // Furrows: stretched noise across the cylinder, so they wrap round it.
        let au = asin(max(-1, min(1, u)))
        let fur = blob(au * 3.4 + rimSide * 7, y * 5.0, seed &+ 51)
        let fine = blob(au * 8.0, y * 20.0, seed &+ 52)
        let ridge = 0.60 * fur + 0.40 * fine
        let side = u * rimSide
        let fill = nz * (0.55 + 0.45 * side) * fillK
        // Rim: the edge facing the glow, brightest where the glow is.
        let rim = pow(max(0, side), 6) * rimK
        let (al, _) = air(st, x - rimSide * 0.10, y, fogN)
        let rimL = rim * (0.30 + 1.6 * al)
        var level = smoothstep(0.30, 0.80, ridge) * (0.22 + 0.48 * fill) + rimL * (0.6 + 0.6 * ridge)
        // Ground fog over the foot.
        let bank = smoothstep(0.68, 0.92, y)
        let fogMix = bank * 0.6
        level = level * (1 - fogMix) + al * 0.8 * fogMix
        var ink = Self.barkFill.mix(Self.fogCool, Float(0.20 + 0.25 * ridge)).scaled(Float(0.55 + 0.75 * fill))
        ink = ink.mix(Self.barkRim, Float(min(1, rimL * 1.6)))
        ink = ink.mix(Self.fogCool.scaled(0.8), Float(fogMix))
        // Moss on the shaded side low down.
        if y > 0.60 && side < 0.3 && fine > 0.52 {
            ink = ink.mix(Self.moss, Float(0.65 * smoothstep(0.60, 0.80, y)))
            level += 0.06
        }
        let ramp = gs.solid
        let li = Int(level * Double(ramp.count) + hash2(c, r, seed &+ 53) * 0.6)
        guard li > 0 else { return }
        canvas.cells[i].glyph = ramp[min(ramp.count, li) - 1]
        canvas.cells[i].ink = ink
        canvas.cells[i].density = Float(rimL * 0.6)
    }

    // MARK: - Canopy

    /// A few leafy sprays hanging in from the top edge: dark, catching a
    /// little light on their upper faces. They frame the sky without
    /// closing it.
    private func drawCanopy(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        var rng = Rand(seed: seed &+ 121)
        let sprays: [(Double, Double, Double)] = [
            (0.02, 0.20, 0.8), (0.12, 0.12, 0.5), (0.26, 0.07, 0.3),
            (st.w - 0.30, 0.09, -0.4), (st.w - 0.16, 0.16, -0.7),
        ]
        for sp in sprays {
            let ph = rng.range(0, 6.28)
            let sway = 0.005 * sin(st.t * 0.15 + ph) + 0.002 * sin(st.t * 0.37 + ph)
            let steps = max(3, Int(sp.1 / 0.022))
            for k in 0...steps {
                let t = Double(k) / Double(steps)
                let x = sp.0 * (st.w > 0 ? 1 : 1) + sp.2 * 0.10 * t + sway * t * t
                let y = -0.02 + sp.1 * t
                leafClump(at: SIMD2(x, y), n: 3, rng: &rng, canvas: &canvas, gs: gs, st: st, sway: sway * t, dark: 1.0)
            }
        }
    }

    // MARK: - Motes

    /// Dust drifting down the shafts, very slowly.
    private func drawMotes(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        var rng = Rand(seed: seed &+ 71)
        let dot = gs.g("."), apos = gs.g("'")
        for (bi, beam) in Self.beams.enumerated() {
            let dx = sin(beam.0), dy = cos(beam.0)
            for _ in 0..<(bi == 0 ? 16 : 9) {
                let start = rng.unit()
                let rate = rng.range(0.006, 0.014)
                let side = rng.range(-0.8, 0.8)
                let wob = rng.range(0, 6.28)
                let a = (start + st.t * rate).truncatingRemainder(dividingBy: 1.0)
                let along = 0.25 + a * 0.85
                let half = beam.1 + along * beam.2
                let off = side * half * (0.8 + 0.2 * sin(st.t * 0.21 + wob))
                let x = st.beamSrc.x + dx * along + dy * off
                let y = st.beamSrc.y + dy * along - dx * off
                let vis = smoothstep(0.0, 0.15, a) * (1 - smoothstep(0.80, 1.0, a))
                let tw = 0.6 + 0.4 * sin(st.t * 0.6 + wob)
                let k = vis * tw * beam.3 * 2.2
                if k < 0.08 { continue }
                canvas.plot(x, y, glyph: k > 0.45 ? apos : dot,
                            ink: Self.dawnHot.scaled(Float(min(1, 0.35 + k))),
                            density: Float(0.35 * k))
            }
        }
    }

    // MARK: - Branch

    /// The limb the owl sits on: from the big trunk out to a leafy tip on
    /// the left. Thick and mossy near the trunk, thin at the end, a little
    /// drooped.
    private func branchGeom(_ st: Stage, _ x: Double) -> (Double, Double, Double)? {
        let x0 = st.trunkX - st.trunkR * 0.4
        guard x <= x0, x >= st.tipX else { return nil }
        let u = (x0 - x) / (x0 - st.tipX)
        let uo = (x0 - st.owlX) / (x0 - st.tipX)
        func th(_ u: Double) -> Double { 0.034 * (1 - u) + 0.0065 * u }
        func lift(_ u: Double) -> Double { 0.045 * u - 0.020 * sin(.pi * u) - 0.035 * (1 - u) * (1 - u) }
        let yA = st.footY + th(uo) - lift(uo)
        return (yA + lift(u), th(u), u)
    }

    private func drawBranch(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        let cols = canvas.cols, rows = canvas.rows
        let cw = canvas.cellW, ch = canvas.cellH
        let c0 = max(0, Int(st.tipX / cw)), c1 = min(cols - 1, Int((st.trunkX - st.trunkR * 0.4) / cw))
        guard c1 >= c0 else { return }
        for c in c0...c1 {
            let x = (Double(c) + 0.5) * cw
            guard let (yc, th, u) = branchGeom(st, x) else { continue }
            let r0 = max(0, Int((yc - th) / ch)), r1 = min(rows - 1, Int((yc + th) / ch))
            guard r1 >= r0 else { continue }
            for r in r0...r1 {
                let y = (Double(r) + 0.5) * ch
                var v = (y - yc) / th
                if abs(v) > 1 {
                    // A thin branch still gets one row.
                    if r0 != r1 { continue }
                    v = max(-1, min(1, v))
                }
                let nz = (max(0, 1 - v * v)).squareRoot()
                let fogN = 0.5
                let (al, _) = air(st, x, yc - 0.06, fogN)
                let bark = blob(x * 38, v * 1.5, seed &+ 61)
                let top = max(0, -v)
                let mossy = top > 0.35 && blob(x * 16, 0.5, seed &+ 62) > 0.38 - 0.25 * (1 - u)
                var lum = 0.14 + 0.26 * nz * (0.4 + 0.6 * bark) + top * top * (0.25 + 0.9 * al)
                lum *= 1 - 0.45 * max(0, v)
                var ink = Self.barkFill.mix(Self.fogCool, Float(0.25 * bark)).scaled(Float(0.75 + 0.6 * nz))
                if mossy {
                    ink = Self.moss.mix(Self.mossLit, Float(min(1, top * (0.3 + al * 1.6))))
                    lum += 0.08
                } else {
                    ink = ink.mix(Self.barkRim, Float(min(1, top * top * al * 2.4)))
                }
                let i = r * cols + c
                let li = Int(lum * Double(gs.solid.count) * 1.15 + hash2(c, r, seed &+ 64) * 0.7)
                let g = mossy && top > 0.75 ? gs.g("~") : gs.solid[max(0, min(gs.solid.count - 1, li - 1))]
                canvas.cells[i].glyph = g
                canvas.cells[i].ink = ink.scaled(Float(0.70 + 0.9 * lum))
                canvas.cells[i].density = Float(0.04 + top * top * al * 0.8)
            }
        }

        // Twigs and a small clump of leaves at the tip, swaying a little.
        var rng = Rand(seed: seed &+ 63)
        let sway = 0.004 * sin(st.t * 0.23) + 0.002 * sin(st.t * 0.41 + 1.0)
        guard let (yt, _, _) = branchGeom(st, st.tipX + 0.0001) else { return }
        let twigs: [(Double, Double, Double)] = [(-0.10, -0.055, 0.0), (-0.07, 0.045, 0.6), (0.06, -0.075, 0.25)]
        for tw in twigs {
            let bx = st.tipX + 0.035 + tw.2 * 0.08
            guard let (by, bth, _) = branchGeom(st, bx) else { continue }
            let start = SIMD2(bx, by + (tw.1 < 0 ? -bth : bth))
            let end = SIMD2(bx + tw.0 + sway, by + tw.1)
            twigLine(start, end, canvas: &canvas, gs: gs, st: st)
            leafClump(at: end, n: 4, rng: &rng, canvas: &canvas, gs: gs, st: st, sway: sway)
        }
        leafClump(at: SIMD2(st.tipX - 0.01 + sway, yt), n: 6, rng: &rng, canvas: &canvas, gs: gs, st: st, sway: sway)
    }

    private func twigLine(_ a: SIMD2<Double>, _ b: SIMD2<Double>, canvas: inout GlyphCanvas, gs: Glyphs, st: Stage) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = (dx * dx + dy * dy).squareRoot()
        let n = max(1, Int(len / (canvas.cellH * 0.5)))
        let ax = abs(dx) / canvas.worldAspect * Double(canvas.cols)
        let ay = abs(dy) * Double(canvas.rows)
        let g: UInt8 = ay > ax * 2 ? gs.g("|") : (ax > ay * 2 ? gs.g("-") : (dx * dy > 0 ? gs.g("\\") : gs.g("/")))
        for s in 0...n {
            let t = Double(s) / Double(n)
            canvas.plot(a.x + dx * t, a.y + dy * t, glyph: g, ink: Self.barkFill.mix(Self.barkRim, 0.25), density: 0.05)
        }
    }

    /// A few small leaves: lit on top, dark below.
    private func leafClump(at p: SIMD2<Double>, n: Int, rng: inout Rand, canvas: inout GlyphCanvas,
                           gs: Glyphs, st: Stage, sway: Double, dark: Double = 1.0) {
        let cw = canvas.cellW, ch = canvas.cellH
        for k in 0..<n {
            let ang = rng.range(0, 6.28)
            let dist = rng.range(0.008, 0.030)
            let cx = p.x + cos(ang) * dist * 1.4 + sway * Double(k % 2 == 0 ? 1 : 0.6)
            let cy = p.y + sin(ang) * dist
            let rx = rng.range(0.016, 0.024), ry = rng.range(0.008, 0.012)
            let tilt = rng.range(-0.6, 0.6)
            let ct = cos(tilt), sn = sin(tilt)
            let c0 = Int((cx - rx) / cw), c1 = Int((cx + rx) / cw)
            let r0 = Int((cy - rx) / ch), r1 = Int((cy + rx) / ch)
            guard c1 >= c0, r1 >= r0 else { continue }
            for r in r0...r1 {
                for c in c0...c1 {
                    guard let i = canvas.cellIndex(c, r) else { continue }
                    let x = (Double(c) + 0.5) * cw - cx
                    let y = (Double(r) + 0.5) * ch - cy
                    let lx = (x * ct + y * sn) / rx
                    let ly = (-x * sn + y * ct) / ry
                    let q = lx * lx + ly * ly
                    if q > 1 { continue }
                    let lit = max(0, -ly) * (1 - q * 0.5)
                    let (al, _) = air(st, cx, cy, 0.5)
                    let lum = 0.10 + 0.35 * lit + 0.3 * al * lit
                    canvas.cells[i].glyph = dithered(gs.leaf, lum * 1.8, c, r, floor: 2)
                    canvas.cells[i].ink = Self.leafMid.mix(Self.leafLit, Float(lit + al * 0.4)).scaled(Float((0.5 + lum) * dark))
                    canvas.cells[i].density = Float((0.10 * lit + 0.1 * al) * dark)
                }
            }
        }
    }

    // MARK: - Owl

    /// Eye closure 0 (wide) ... 1 (shut). Mostly heavy-lidded at this hour;
    /// slow blinks; about every 47 s it wakes up properly for a few seconds.
    private func owlState(_ t: Double) -> (close: Double, turn: Double, alert: Double) {
        let ap = (t + 20).truncatingRemainder(dividingBy: 47.0) / 47.0
        let ad = (ap - 0.5) / 0.065
        let alert = exp(-ad * ad * ad * ad)
        let bp = (t + 4).truncatingRemainder(dividingBy: 9.5) / 9.5
        let bd = (bp - 0.5) / 0.022
        let blink = exp(-bd * bd)
        let drowse = 0.50 + 0.14 * sin(t * 0.071) + 0.06 * sin(t * 0.19 + 1.3)
        let close = min(1, drowse * (1 - alert) + blink)
        // Head: drifts a little all the time, turns to look round when awake.
        let look = sin((ap - 0.5) * 2 * .pi * 7.5) * alert
        let turn = 0.018 * sin(t * 0.043) + 0.010 * sin(t * 0.097 + 2.0) + 0.040 * look
        return (close, turn, alert)
    }

    private func drawOwl(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        let cols = canvas.cols, rows = canvas.rows
        let cw = canvas.cellW, ch = canvas.cellH
        let H = st.owlH
        let (close, turn, alert) = owlState(st.t)
        let breathe = 1 + 0.010 * sin(st.t * 0.55)

        let c0 = max(0, Int((st.owlX - 0.36 * H) / cw)), c1 = min(cols - 1, Int((st.owlX + 0.36 * H) / cw))
        let r0 = max(0, Int((st.owlTop - 0.02 * H) / ch)), r1 = min(rows - 1, Int((st.owlTop + 1.04 * H) / ch))
        guard c1 >= c0, r1 >= r0 else { return }

        // Light: a cool soft fill from above and in front, a warm rim from
        // behind on the left (the glow).
        let fl = SIMD3<Double>(0.30, -0.50, 0.81)
        let fillDir = fl / (fl * fl).sum().squareRoot()
        let headCX = turn * 0.40
        let headCY = 0.268
        let faceCX = turn * 0.60
        // Head tilt: a slow drift, and a curious cock of the head when awake.
        let tilt = 0.045 * sin(st.t * 0.037) + 0.17 * alert * sin(st.t * 0.21 + 0.6)
        let ct = cos(tilt), sn = sin(tilt)
        let vee = gs.g("v"), dash = gs.g("-"), under = gs.g("_"), pipe = gs.g("|")
        let slash = gs.g("/"), back = gs.g("\\"), lpar = gs.g("("), rpar = gs.g(")")
        let at = gs.g("@"), oo = gs.g("o"), star = gs.g("*"), capV = gs.g("V")
        let eyeR = 0.068
        let eyeY = 0.017
        let discR = 0.116
        let discY = 0.024

        for r in r0...r1 {
            let y = (Double(r) + 0.5) * ch
            let py = (y - st.owlTop) / H
            for c in c0...c1 {
                let x = (Double(c) + 0.5) * cw
                let px = (x - st.owlX) / H

                // Body: an egg, narrow at the shoulders, full at the belly.
                let by = (py - 0.660) / (0.340 * breathe)
                let egg = 0.86 + 0.12 * by - 0.10 * max(0, by) * max(0, by)
                let bx = px / (0.330 * breathe * egg)
                let qb = bx * bx + by * by
                // Head, in its own tilted frame (lx, ly).
                let ox = px - headCX, oy = py - headCY
                let lx = ox * ct + oy * sn
                let ly = -ox * sn + oy * ct
                let hx = lx / 0.250, hy = ly / 0.196
                let qh = hx * hx + hy * hy
                // Ear tufts: short blunt triangles, leaning out.
                var tuft = false
                for s in [-1.0, 1.0] {
                    let ax = s * 0.160, ay = -0.236
                    let tx = (lx - ax) * s, ty = ly - ay
                    if ty > 0 && ty < 0.12 && tx > -0.065 * (ty / 0.12) - 0.004 && tx < 0.045 * (ty / 0.12) + 0.006 {
                        tuft = true
                    }
                }
                let inBody = qb < 1, inHead = qh < 1
                guard inBody || inHead || tuft else { continue }

                // Normal of whichever surface we are on.
                var n: SIMD3<Double>
                if inHead && (py < 0.43 || !inBody) {
                    n = SIMD3(hx, hy * 0.9, (max(0, 1 - qh)).squareRoot())
                } else if inBody {
                    n = SIMD3(bx, by * 0.8, (max(0, 1 - qb)).squareRoot())
                } else {
                    n = SIMD3(lx < 0 ? -0.5 : 0.5, -0.6, 0.5)
                }
                n /= max(1e-6, (n * n).sum().squareRoot())
                let fill = max(0, (n * fillDir).sum())
                let rimSide = max(0, -n.x * 0.92 - n.y * 0.38)
                let rim = pow(1 - n.z, 1.5) * rimSide
                var lum = 0.30 + 0.55 * fill

                // Defaults: mottled crown and back feathers.
                let mott = blob(px * 26, py * 30, seed &+ 101)
                var albedo = Self.owlBody.mix(Self.owlDark, Float(0.5 * mott))
                var glyph: UInt8 = 0
                var dens: Float = 0.12
                var bright = 1.0

                // Folded wings over the sides: dark, spotted coverts, barred tips.
                var onWing = false
                for s in [-1.0, 1.0] {
                    let wx = (px - s * 0.205) / 0.140, wy = (py - 0.675) / 0.305
                    let rot = wx + s * wy * 0.20
                    let q = rot * rot + wy * wy
                    if q < 1 && py > 0.43 && inBody {
                        onWing = true
                        albedo = Self.owlDark.mix(Self.owlBody, Float(0.35 * mott))
                        if q > 0.78 && rot * s < 0 {
                            // Inner edge of the wing: a darker seam against the breast.
                            albedo = Self.owlDark.scaled(0.75)
                        } else if py > 0.86 {
                            let band = py * 34 - floor(py * 34)
                            albedo = band < 0.5 ? Self.owlDark : Self.owlBody.mix(Self.owlPale, 0.3)
                        } else {
                            let fu = px * 20 + 0.5 * floor(py * 14)
                            let fv = py * 14
                            let su = fu - floor(fu), sv = fv - floor(fv)
                            if su > 0.32 && su < 0.68 && sv > 0.35 && sv < 0.75 {
                                albedo = Self.owlPale.mix(Self.owlBody, 0.45)
                            }
                        }
                    }
                }

                // Breast and belly: pale buff with rows of dark chevrons.
                if inBody && !onWing && py > 0.45 {
                    albedo = Self.owlBody.mix(Self.owlPale, 0.62)
                    bright = 1.08
                    let row = py * 16
                    let rowI = floor(row)
                    let off = rowI.truncatingRemainder(dividingBy: 2) == 0 ? 0.0 : 0.5
                    let colU = px / 0.058 + off
                    let fv = row - rowI
                    let fu = colU - floor(colU)
                    if fv > 0.40 && abs(fu - 0.5) < 0.30 {
                        albedo = Self.owlDark.mix(Self.owlBody, 0.4)
                        glyph = vee
                    }
                }

                // Facial disc: two pale rounds of feathers radiating from the
                // eyes, edged with a dark rim.
                let eLx = faceCX - 0.096, eRx = faceCX + 0.096
                let dLx = lx - eLx, dRx = lx - eRx, ddy = (ly - discY) * 1.05
                let dL = (dLx * dLx + ddy * ddy).squareRoot()
                let dR = (dRx * dRx + ddy * ddy).squareRoot()
                let nearL = dL < dR
                let dd = nearL ? dL : dR
                if inHead && dd < discR + 0.024 && ly > -0.135 {
                    let rx = nearL ? dLx : dRx
                    if dd > discR {
                        // Rim: an outline of brackets round the face.
                        let outer = (nearL && rx < 0) || (!nearL && rx > 0)
                        albedo = Self.owlRim.mix(Self.owlBody, 0.35)
                        glyph = outer ? (nearL ? lpar : rpar) : (ly < discY ? vee : dash)
                        bright = 1.1
                        dens = 0.08
                    } else {
                        let k = dd / discR
                        albedo = Self.owlPale.mix(Self.owlDisc, Float(0.3 + 0.7 * k))
                        let ang = atan2(ddy, rx)
                        let a = abs(ang)
                        let up = ang < 0
                        if a < 0.39 || a > 2.75 { glyph = dash }
                        else if a > 1.18 && a < 1.96 { glyph = pipe }
                        else { glyph = (up == (a < 1.57)) ? slash : back }
                        n = SIMD3(n.x * 0.4, n.y * 0.4, 1)
                        n /= (n * n).sum().squareRoot()
                        lum = 0.42 + 0.50 * max(0, (n * fillDir).sum())
                        bright = 1.0
                        dens = 0.30
                    }
                }
                // Pale brows meeting in a V above the beak.
                let browD = abs(abs(lx - faceCX) - (-0.098 - ly) * 0.55)
                if inHead && ly > -0.148 && ly < -0.058 && browD < 0.020 && abs(lx - faceCX) < 0.09 {
                    albedo = Self.owlPale
                    glyph = (lx - faceCX) < 0 ? back : slash
                    bright = 1.2
                    dens = 0.35
                }

                lum += rim * 0.85
                var ink = albedo.scaled(Float((0.70 + 0.80 * lum) * bright)).mix(Self.rimLight, Float(min(1, rim * 1.3)))
                dens += Float(0.55 * rim)

                // Eyes.
                for s in [-1.0, 1.0] {
                    let ex = faceCX + s * 0.096
                    let ux = (lx - ex) / eyeR, uy = (ly - eyeY) / (eyeR * 0.95)
                    let d2 = ux * ux + uy * uy
                    guard d2 < 1 else { continue }
                    let lidLine = -1 + 2 * close
                    if uy < lidLine {
                        // Lid: feathered, with a dark line along its edge.
                        let edge = lidLine - uy < 0.45
                        ink = edge ? Self.owlRim.mix(Self.owlBody, 0.4) : Self.owlDisc.scaled(Float(0.85 + 0.3 * fill))
                        glyph = edge ? under : dash
                        dens = 0.18
                    } else {
                        let d = d2.squareRoot()
                        let pupilR = 0.50 - 0.12 * alert
                        if d < pupilR {
                            ink = Self.pupil
                            glyph = at
                            dens = 0
                            // Catchlight, upper left.
                            if ux > -0.42 && ux < -0.02 && uy > -0.46 && uy < -0.02 && close < 0.80 {
                                ink = Self.dawnHot
                                glyph = star
                                dens = 0.7
                            }
                        } else {
                            let ring = (d - pupilR) / (1 - pupilR)
                            let glowK = 0.85 + 0.20 * uy + 0.25 * alert
                            ink = Self.irisHot.mix(Self.iris, Float(ring)).scaled(Float(min(1.15, glowK)))
                            glyph = d > 0.86 ? oo : at
                            dens = Float(0.62 + 0.18 * alert)
                        }
                    }
                }

                // Beak, between and below the eyes, hooked.
                let bkx = abs(lx - faceCX * 1.05), bky = ly - 0.050
                if bky > 0 && bky < 0.095 && bkx < 0.030 * (1 - bky / 0.095) + 0.004 {
                    ink = Self.beak.scaled(Float(0.75 + 0.45 * fill))
                    glyph = bky < 0.035 ? capV : vee
                    dens = 0.20
                }

                let i = r * cols + c
                canvas.cells[i].glyph = glyph > 0 ? glyph : dithered(gs.solid, 0.30 + 0.70 * lum, c, r, floor: 3)
                canvas.cells[i].ink = ink
                canvas.cells[i].density = dens
            }
        }

        // Talons gripping the branch.
        let footY = st.footY + 0.004
        for s in [-1.0, 1.0] {
            for k in 0..<3 {
                let x = st.owlX + s * 0.080 * H + (Double(k) - 1) * cw
                canvas.plot(x, footY, glyph: k == 1 ? capV : vee,
                            ink: Self.beak.scaled(0.85), density: 0.15)
            }
        }
    }

    // MARK: - Mushrooms

    /// Foxfire caps at the foot of the big trunk, and a pair by the frame
    /// trunk. They breathe slowly; their glow pools on the ground.
    private func drawMushrooms(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        let cw = canvas.cellW, ch = canvas.cellH
        var caps: [(Double, Double, Double)] = [
            (st.trunkX - st.trunkR - 0.030, 0.040, 0.0),
            (st.trunkX - st.trunkR - 0.092, 0.026, 1.7),
            (st.trunkX - st.trunkR - 0.135, 0.018, 3.1),
            (st.frameX + st.frameR + 0.040, 0.026, 4.4),
            (st.frameX + st.frameR + 0.085, 0.017, 5.2),
        ]
        if st.w > 1.9 { caps.append((st.w * 0.36, 0.020, 2.4)) }
        let stemG = gs.g("|"), dot = gs.g("."), comma = gs.g(","), lpar = gs.g("("), rpar = gs.g(")")
        for cap in caps {
            let (mx, rad, ph) = cap
            let ground = surfaceY(mx) + 0.006
            let stemH = rad * 1.1
            let capY = ground - stemH
            let capH = rad * 0.85
            let pulse = 0.80 + 0.20 * sin(st.t * 0.33 + ph)

            // Glow pooled on the moss round the foot.
            let pr0 = Int((ground - 0.012) / ch), pr1 = Int((ground + 0.010) / ch)
            let pc0 = Int((mx - rad * 2.6) / cw), pc1 = Int((mx + rad * 2.6) / cw)
            if pr1 >= pr0 && pc1 >= pc0 {
                for r in pr0...pr1 {
                    for c in pc0...pc1 {
                        guard let i = canvas.cellIndex(c, r) else { continue }
                        let u = ((Double(c) + 0.5) * cw - mx) / (rad * 2.6)
                        let k = (1 - u * u) * pulse
                        if k <= 0 || hash2(c, r, seed &+ 111) > k * 0.8 { continue }
                        canvas.cells[i].glyph = hash2(c, r, seed &+ 112) > 0.5 ? comma : dot
                        canvas.cells[i].ink = Self.foxfire.scaled(Float(0.35 + 0.45 * k))
                        canvas.cells[i].density = Float(0.30 * k)
                    }
                }
            }
            // Stem.
            let sc = Int(mx / cw)
            let sr0 = Int(capY / ch) + 1, sr1 = Int((ground - 0.002) / ch)
            if sr1 >= sr0 {
                for r in sr0...sr1 {
                    canvas.put(x: sc, y: r, glyph: stemG, ink: Self.foxStem.scaled(Float(0.75 * pulse)), density: 0.35 * Float(pulse))
                }
            }
            // Cap: a small stepped dome, two or three rows, lit from the
            // upper left, with bracket edges on its brim.
            let hw = max(1, Int((rad / cw).rounded()))
            let nRows = hw >= 4 ? 3 : 2
            let brimRow = Int(capY / ch)
            for k in 0..<nRows {
                let r = brimRow - (nRows - 1 - k)
                let wk = hw - (nRows - 1 - k)
                guard wk >= 1 else { continue }
                for j in -wk...wk {
                    guard let i = canvas.cellIndex(sc + j, r) else { continue }
                    let a = Double(j) / Double(wk)
                    let edge = abs(j) == wk
                    let lum = (0.62 + 0.25 * Double(k == 0 ? 1 : 0) - 0.30 * a * 0.5 - 0.25 * a * a) * pulse
                    let g: UInt8
                    if edge {
                        g = k == nRows - 1 ? (j < 0 ? lpar : rpar) : (j < 0 ? dot : dot)
                    } else {
                        g = dithered(gs.solid, lum, sc + j, r, floor: 4)
                    }
                    canvas.cells[i].glyph = g
                    canvas.cells[i].ink = Self.foxfire.mix(Self.dawnHot, Float(k == 0 ? 0.25 : 0)).scaled(Float(0.60 + 0.55 * lum))
                    canvas.cells[i].density = Float(0.95 * pulse)
                }
            }
        }
    }

    // MARK: - Ferns

    /// Feathery fronds in the near corners, framing the bottom of the plate:
    /// a dark stem with soft leaflets either side, catching a little fog light.
    private func drawFerns(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        var rng = Rand(seed: seed &+ 81)
        let bases: [(Double, Double)] = [
            (0.03, 1), (0.10, 1), (0.17, -1),
            (st.w - 0.015, -1),
        ]
        let comma = gs.g(","), apos = gs.g("'"), semi = gs.g(";"), tick = gs.g("`")
        for (bx, dir) in bases {
            for f in 0..<3 {
                let lean = dir * rng.range(0.45, 1.05) * (f == 1 ? 0.55 : 1.0)
                let len = rng.range(0.15, 0.25)
                let ph = rng.range(0, 6.28)
                let lit = rng.range(0.5, 1.0)
                let sway = 0.007 * sin(st.t * 0.19 + ph) + 0.003 * sin(st.t * 0.43 + ph * 2)
                let base = SIMD2(bx + rng.range(-0.02, 0.02), 0.985)
                let steps = 26
                var prev = base
                for s in 1...steps {
                    let t = Double(s) / Double(steps)
                    // Rachis: rises, then arches over and droops at the tip.
                    let x = base.x + lean * len * (t * t * 1.1) + sway * t * t
                    let y = base.y - len * (1.6 * t - 0.85 * t * t)
                    let d = SIMD2(x, y) - prev
                    prev = SIMD2(x, y)
                    let tip = 1 - t
                    let shade = Float((0.45 + 0.55 * t) * lit)
                    let ink = Self.leafMid.mix(Self.leafLit, shade * 0.8).scaled(0.80 + shade * 0.5)
                    canvas.plot(x, y, glyph: dirGlyph(gs, d.x, d.y, canvas), ink: ink.scaled(0.8), density: 0.02)
                    // Leaflets: a short run of soft marks each side, shorter
                    // towards the tip, hanging slightly.
                    if s % 2 == 0 && s < steps - 1 {
                        let pl = 0.040 * (0.35 + 0.65 * tip) * (t < 0.15 ? t / 0.15 : 1)
                        let dl = max(1e-9, (d.x * d.x + d.y * d.y).squareRoot())
                        let nx = -d.y / dl, ny = d.x / dl
                        for side in [-1.0, 1.0] {
                            let k = 3
                            for j in 1...k {
                                let a = Double(j) / Double(k)
                                let ex = x + side * nx * pl * a + d.x / dl * pl * 0.35 * a
                                let ey = y + side * ny * pl * a * 0.75 + pl * 0.30 * a * a
                                let g: UInt8 = ey > y + 0.004 ? comma : (j == k ? tick : (side > 0 ? apos : semi))
                                canvas.plot(ex, ey, glyph: g, ink: ink.scaled(Float(1.0 - 0.25 * a)), density: 0.03)
                            }
                        }
                    }
                }
            }
        }
    }

    @inline(__always)
    private func dirGlyph(_ gs: Glyphs, _ dx: Double, _ dy: Double, _ canvas: GlyphCanvas) -> UInt8 {
        let ax = abs(dx) / canvas.cellW
        let ay = abs(dy) / canvas.cellH
        if ay > ax * 2.2 { return gs.g("|") }
        if ax > ay * 2.2 { return gs.g("-") }
        return dx * dy > 0 ? gs.g("\\") : gs.g("/")
    }

    // MARK: - Fireflies

    private func drawFireflies(_ st: Stage, canvas: inout GlyphCanvas, gs: Glyphs) {
        var rng = Rand(seed: seed &+ 91)
        let count = 5 + Int(st.w * 2)
        for _ in 0..<count {
            let bx = rng.range(0.10, max(0.12, st.w - 0.10))
            let by = rng.range(0.58, 0.84)
            let ph = rng.range(0, 6.28)
            let sp = rng.range(0.7, 1.3)
            let on = pow(max(0, sin(st.t * 0.31 * sp + ph)), 6)
            if on < 0.03 { continue }
            let x = bx + 0.040 * sin(st.t * 0.050 * sp + ph) + 0.015 * sin(st.t * 0.13 + ph * 2)
            let y = by + 0.022 * sin(st.t * 0.061 * sp + ph * 1.7)
            if y > surfaceY(x) - 0.02 { continue }
            canvas.plot(x, y, glyph: on > 0.5 ? gs.g("*") : (on > 0.2 ? gs.g("+") : gs.g(".")),
                        ink: Self.firefly.scaled(Float(0.45 + 0.6 * on)),
                        density: Float(on))
        }
    }
}
