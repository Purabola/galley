import Foundation

/// A rooftop at 01:30 in the rain. One ginger tabby sits on the parapet with
/// its back to us and watches the city. The open stairwell door behind us
/// lights its back warm; the MOJO sign across the street rims its left side
/// pink and the city haze rims the top of its head.
///
/// Layers, back to front: low cloud and the city's glow (an even field of fine
/// glyphs brightening toward the horizon), a slow plane, far rain, a hazy far
/// skyline, the near skyline cut out dark against the glow (window grids, a
/// spire with a slow red beacon, a water tower, the sign on its scaffold), the
/// cat, then the wet parapet and deck, whose puddles mirror the cat and the
/// sign's glow, and near rain.
///
/// Letters appear only in the sign. Pure function of (seed, time, canvas size).
public struct RooftopScene: Plate {
    public static let id = "rooftop"
    public static let title = "Rooftop"
    public static let subtitle = "01:30 · rain"

    public let seed: UInt64

    public init(seed: UInt64 = 0x5EED_0130) {
        self.seed = seed
    }

    public var background: Backdrop {
        Backdrop(
            top: Ink(0x05080F),
            bottom: Ink(0x080A12),
            light: Ink(r: 0.035, g: 0.050, b: 0.095),
            // The Metal path adds the halo at 0.25 × glowStrength in the cell's
            // own colour; a 0.25 grey glow ink makes the still renderer match.
            glowInk: Ink(r: 0.25, g: 0.25, b: 0.25),
            lightCenter: SIMD2(0.50, 0.70),
            lightRadius: 0.55,
            vignette: 0.50
        )
    }

    public var glowStrength: Float { 2.8 }

    // MARK: - Palette

    private static let hazeLow = Ink(0x1A2038)
    private static let hazeHigh = Ink(0xA88098)
    private static let cloudDark = Ink(0x1C2236)
    private static let cloudLit = Ink(0x606A94)

    private static let farMass = Ink(0x343A56)
    private static let farFog = Ink(0x7A7EA4)
    private static let farWin = Ink(0xD08A48)

    private static let nearMass = Ink(0x52608A)
    private static let nearSide = Ink(0x343E5E)
    private static let nearFog = Ink(0x5E6488)
    private static let roofRim = Ink(0xA8B2CA)

    private static let winAmber = Ink(0xFFB65C)
    private static let winGold = Ink(0xFFD896)
    private static let winDim = Ink(0xA8683A)
    private static let winCool = Ink(0x9CCCFF)

    private static let neonPink = Ink(0xFF4F9E)
    private static let neonCore = Ink(0xFFC4DE)
    private static let neonHalo = Ink(0x7A2048)
    private static let panel = Ink(0x0A0810)
    private static let strut = Ink(0x4A4C62)
    private static let beacon = Ink(0xFF3A2E)

    private static let tankBody = Ink(0x2C2836)
    private static let tankLit = Ink(0xC88E5C)
    private static let tankHoop = Ink(0x5A5A70)

    private static let gingerLit = Ink(0xFFD592)
    private static let gingerMid = Ink(0xFF963C)
    private static let gingerShade = Ink(0xA0461A)
    private static let gingerDark = Ink(0x2E1208)
    private static let stripeInk = Ink(0x5A1E06)
    private static let rimPink = Ink(0xFF86BE)
    private static let rimAmber = Ink(0xFFC27E)
    private static let rimCool = Ink(0x8EA4C8)

    private static let ledgeTop = Ink(0x3A4050)
    private static let ledgeFace = Ink(0x1E2232)
    private static let deck = Ink(0x181C2A)
    private static let stairWarm = Ink(0xB07444)
    private static let puddleSky = Ink(0x1E2638)

    private static let rainFar = Ink(0x34425A)
    private static let rainNear = Ink(0x9AAECA)

    // MARK: - Glyphs

    private struct Glyphs {
        /// Symbol tone ladder, light to heavy. Index 0 is unused.
        let ladder: [UInt8]
        let slash: UInt8
        let backslash: UInt8
        let bar: UInt8
        let dash: UInt8
        let tilde: UInt8
        let under: UInt8
        let dot: UInt8
        let colon: UInt8
        let hash: UInt8

        init(_ c: GlyphCanvas) {
            func g(_ ch: Character, _ fallback: Double) -> UInt8 {
                let i = c.glyphIndex(of: ch)
                return i > 0 ? i : c.glyphIndex(for: fallback)
            }
            ladder = [0, g(".", 0.05), g("'", 0.08), g(":", 0.12), g(";", 0.16),
                      g("+", 0.3), g("*", 0.8), g("#", 0.85), g("%", 0.9), g("@", 0.95)]
            slash = g("/", 0.5)
            backslash = g("\\", 0.5)
            bar = g("|", 0.5)
            dash = g("-", 0.3)
            tilde = g("~", 0.3)
            under = g("_", 0.3)
            dot = g(".", 0.05)
            colon = g(":", 0.12)
            hash = g("#", 0.85)
        }

        @inline(__always) func tone(_ v: Double) -> UInt8 {
            var i = Int(v * 9 + 0.5)
            if i < 1 { i = 1 }
            if i > 9 { i = 9 }
            return ladder[i]
        }
    }

    // MARK: - Layout

    private struct Building {
        var x0: Double
        var x1: Double
        var top: Double
        var lit: Double
        var salt: UInt64
        /// 0 plain, 1 carries the neon sign, 2 carries the water tower, 3 spire.
        var kind: Int
    }

    private struct Layout {
        var cols: Int
        var rows: Int
        var aspect: Double
        var cellW: Double
        var cellH: Double
        var ledgeY: Double
        var deckY: Double
        var far: [Building]
        var near: [Building]
        var farIdx: [Int]
        var nearIdx: [Int]
        var catX: Double
        var catS: Double
        var neonX: Double
        var neonBottom: Double
        var neonH: Double
        var neonW: Double
        var towerX: Double
        var towerRoof: Double
        var spireX: Double
        var spireTop: Double
    }

    private func makeLayout(_ canvas: GlyphCanvas) -> Layout {
        let aspect = canvas.worldAspect
        let cols = canvas.cols
        let rows = canvas.rows
        let cellW = canvas.cellW
        let cellH = canvas.cellH

        let catS = 0.56
        let catX = aspect * 0.64
        // One tube pixel per cell at the default size, so the letters stay crisp.
        let pxH = cellH * max(1, (0.0125 / cellH).rounded())
        let pxW = cellW * max(2, (pxH * 1.1 / cellW).rounded())
        let neonH = pxH * Double(Self.signH)
        let neonW = pxW * Double(Self.signW)
        var neonX = max(neonW * 0.5 + 0.04, catX - max(0.37, aspect * 0.25))
        // Snap the sign to the cell grid so each tube pixel lands on whole cells.
        neonX = ((neonX - neonW * 0.5) / cellW).rounded() * cellW + neonW * 0.5
        let neonRoof = 0.555
        let neonBottom = ((neonRoof - 0.035) / cellH).rounded() * cellH

        var spireX = catX + 0.27
        if spireX > aspect - 0.07 { spireX = -1 }
        var towerX = neonX - neonW * 0.5 - 0.13
        if towerX < 0.04 {
            towerX = spireX < 0 ? catX + 0.30 : -1
            if towerX > aspect - 0.05 { towerX = -1 }
        }
        let towerRoof = 0.575
        let spireTop = 0.315

        // Specials first, fillers around them.
        var specials: [Building] = []
        specials.append(Building(x0: neonX - neonW * 0.5 - 0.025, x1: neonX + neonW * 0.5 + 0.025,
                                 top: neonRoof, lit: 0.42, salt: seed &+ 11, kind: 1))
        if towerX > 0 {
            specials.append(Building(x0: towerX - 0.075, x1: towerX + 0.085,
                                     top: towerRoof, lit: 0.36, salt: seed &+ 12, kind: 2))
        }
        if spireX > 0 {
            specials.append(Building(x0: spireX - 0.052, x1: spireX + 0.052,
                                     top: spireTop, lit: 0.48, salt: seed &+ 13, kind: 3))
        }
        specials.sort { $0.x0 < $1.x0 }
        var kept: [Building] = []
        for s in specials where kept.last.map({ $0.x1 + 0.01 < s.x0 }) ?? true {
            kept.append(s)
        }

        var near: [Building] = []
        var rnd = Rand(seed: seed ^ 0xA11C_E5)
        var x = -0.04
        var si = 0
        while x < aspect + 0.04 {
            if si < kept.count, x >= kept[si].x0 - 0.02 {
                near.append(kept[si])
                x = kept[si].x1 + (rnd.unit() < 0.5 ? rnd.range(0.006, 0.02) : 0)
                si += 1
                continue
            }
            var w = rnd.range(0.065, 0.15)
            if si < kept.count, x + w > kept[si].x0 - 0.006 {
                w = kept[si].x0 - 0.006 - x
                if w < 0.035 {
                    x = kept[si].x0
                    continue
                }
            }
            let top = rnd.range(0.475, 0.615)
            near.append(Building(x0: x, x1: x + w, top: top, lit: rnd.range(0.3, 0.6),
                                 salt: rnd.next(), kind: 0))
            x += w + (rnd.unit() < 0.4 ? rnd.range(0.006, 0.026) : 0)
        }

        var far: [Building] = []
        var rf = Rand(seed: seed ^ 0xFA4)
        x = -0.03
        while x < aspect + 0.03 {
            let w = rf.range(0.03, 0.085)
            far.append(Building(x0: x, x1: x + w, top: rf.range(0.50, 0.645),
                                lit: rf.range(0.08, 0.26), salt: rf.next(), kind: 0))
            x += w
        }

        func index(_ list: [Building]) -> [Int] {
            var idx = [Int](repeating: -1, count: cols)
            for (i, b) in list.enumerated() {
                let c0 = max(0, Int((b.x0 / cellW).rounded()))
                let c1 = min(cols, Int((b.x1 / cellW).rounded()))
                if c0 < c1 { for c in c0..<c1 { idx[c] = i } }
            }
            return idx
        }

        return Layout(
            cols: cols, rows: rows, aspect: aspect, cellW: cellW, cellH: cellH,
            ledgeY: 0.80, deckY: 0.85,
            far: far, near: near, farIdx: index(far), nearIdx: index(near),
            catX: catX, catS: catS,
            neonX: neonX, neonBottom: neonBottom, neonH: neonH, neonW: neonW,
            towerX: towerX, towerRoof: towerRoof,
            spireX: spireX, spireTop: spireTop
        )
    }

    // MARK: - Draw

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        guard canvas.cols >= 24, canvas.rows >= 12 else { return }
        let g = Glyphs(canvas)
        let L = makeLayout(canvas)
        let dip = neonDip(time)

        clouds(g, L, time, &canvas)
        aircraft(g, L, time, &canvas)
        rain(g, L, time, near: false, &canvas)
        farCity(g, L, &canvas)
        nearCity(g, L, time, &canvas)
        spire(g, L, time, &canvas)
        waterTower(g, L, &canvas)
        neonSign(g, L, dip, &canvas)
        cat(g, L, time, &canvas)
        ledgeAndDeck(g, L, time, &canvas)
        rain(g, L, time, near: true, &canvas)
    }

    // MARK: - Helpers

    @inline(__always)
    private func noise2(_ x: Double, _ y: Double, _ s: UInt64) -> Double {
        let xi = Int(floor(x))
        let yi = Int(floor(y))
        let fx = x - Double(xi)
        let fy = y - Double(yi)
        let sx = fx * fx * (3 - 2 * fx)
        let sy = fy * fy * (3 - 2 * fy)
        let a = hash2(xi, yi, s)
        let b = hash2(xi + 1, yi, s)
        let c = hash2(xi, yi + 1, s)
        let d = hash2(xi + 1, yi + 1, s)
        let top = a + (b - a) * sx
        let bottom = c + (d - c) * sx
        return top + (bottom - top) * sy
    }

    /// A smooth bump that is 0 outside [0, len] and 1 at its middle.
    @inline(__always)
    private func bump(_ t: Double, _ len: Double) -> Double {
        guard t > 0, t < len else { return 0 }
        let s = sin(.pi * t / len)
        return s * s
    }

    /// How far the sign's J has sagged, 0...1. One soft dip every cycle.
    private func neonDip(_ time: Double) -> Double {
        let cycle = 31.0
        let n = Int(floor(time / cycle))
        let t0 = 6.0 + hash2(n, 7, seed) * 18.0
        let local = time - Double(n) * cycle - t0
        // Two overlapping soft dips read as a tired tube, never as a cut.
        return min(1, bump(local, 1.6) + 0.7 * bump(local - 1.2, 1.1))
    }

    // MARK: - Sky

    /// Low cloud lit from below, and under it the glow of the city: an even
    /// field of fine glyphs that brightens toward the horizon, so the near
    /// buildings read as dark shapes cut out of it.
    private func clouds(_ g: Glyphs, _ L: Layout, _ t: Double, _ canvas: inout GlyphCanvas) {
        let rEnd = Int(L.ledgeY * Double(L.rows))
        let drift = t * 0.0045
        for r in 0..<rEnd {
            let y = (Double(r) + 0.5) * L.cellH
            let band = smoothstep(0.02, 0.22, y) * (1 - smoothstep(0.50, 0.63, y))
            let haze = smoothstep(0.24, 0.74, y)
            if band < 0.02 && haze < 0.05 { continue }
            let lit = smoothstep(0.08, 0.58, y)
            let hazeInk = Self.hazeLow.mix(Self.hazeHigh, Float(haze))
            for c in 0..<L.cols {
                let x = (Double(c) + 0.5) * L.cellW
                var v = 0.0
                if band >= 0.02 {
                    let n = noise2(x * 2.4 + drift, y * 6.5, seed &+ 3) * 0.62
                        + noise2(x * 6.1 + drift * 1.7, y * 16 + 3, seed &+ 4) * 0.38
                    v = smoothstep(0.46, 0.80, n) * band
                }
                if v < 0.06 {
                    guard haze >= 0.05 else { continue }
                    var ink = hazeInk
                    let nearSign = exp(-pow((x - L.neonX) / (L.neonW * 0.9), 2)) * haze
                    if nearSign > 0.05 { ink = ink.mix(Self.neonHalo, Float(nearSign * 0.7)) }
                    canvas.put(x: c, y: r, glyph: g.tone(0.05 + 0.31 * haze), ink: ink, density: 0)
                    continue
                }
                let dither = (hash2(c, r, seed &+ 5) - 0.5) * 0.05
                var ink = Self.cloudDark.mix(Self.cloudLit, Float(lit * 0.75 + v * 0.25))
                let overSign = exp(-pow((x - L.neonX) / (L.neonW * 0.8), 2)) * lit
                if overSign > 0.05 { ink = ink.mix(Self.neonHalo, Float(overSign * 0.6)) }
                canvas.put(x: c, y: r, glyph: g.tone(0.08 + v * 0.34 + dither), ink: ink,
                           density: Float(0.03 * v * lit))
            }
        }
    }

    /// A plane on approach, very high and very slow: a steady red light and
    /// a soft white strobe. It crosses, then the sky is empty for a while.
    private func aircraft(_ g: Glyphs, _ L: Layout, _ t: Double, _ canvas: inout GlyphCanvas) {
        let period = 170.0
        let cross = 110.0
        let n = floor(t / period)
        let local = t - n * period
        guard local < cross else { return }
        let u = local / cross
        let x = -0.05 + u * (L.aspect + 0.10)
        let y = 0.085 + 0.05 * hash2(Int(n), 3, seed) + 0.025 * u
        // Fade in and out at the ends so it never pops.
        let edge = min(1, min(u, 1 - u) * 12)
        let c = Int(x / L.cellW)
        let r = Int(y / L.cellH)
        canvas.put(x: c, y: r, glyph: g.dot, ink: Self.beacon.scaled(Float(0.75 * edge)), density: Float(0.35 * edge))
        let strobe = pow(max(0, sin(t * 2 * .pi / 1.7)), 12) * edge
        if strobe > 0.03 {
            canvas.put(x: c + 1, y: r, glyph: g.tone(0.35 + 0.4 * strobe), ink: Self.rainNear.mix(Ink(0xFFFFFF), Float(strobe)).scaled(Float(strobe)),
                       density: Float(0.6 * strobe))
        }
    }

    // MARK: - Rain

    private func rain(_ g: Glyphs, _ L: Layout, _ t: Double, near: Bool, _ canvas: inout GlyphCanvas) {
        let count = near ? max(4, L.cols / 11) : max(10, L.cols * 2 / 3)
        let salt: UInt64 = near ? seed &+ 77 : seed &+ 66
        let bottomRow = near ? L.rows : Int(L.ledgeY * Double(L.rows))
        let rowsD = Double(L.rows)
        for i in 0..<count {
            let h0 = hash2(i, 1, salt)
            let h1 = hash2(i, 2, salt)
            let h2 = hash2(i, 3, salt)
            let speed = near ? 0.50 + 0.18 * h1 : 0.26 + 0.10 * h1
            let len = near ? 4 + Int(h2 * 4) : 2 + Int(h2 * 3)
            let span = 1.25
            let headY = (h2 * 7.3 + t * speed / span).truncatingRemainder(dividingBy: 1) * span - 0.12
            let headRow = Int(floor(headY * rowsD))
            // Columns slant one cell per row: the `/` glyph's own angle.
            let baseCol = Int(h0 * Double(L.cols + L.rows)) + 0
            for k in 0..<len {
                let r = headRow - k
                guard r >= 0, r < bottomRow else { continue }
                let c = baseCol - r
                guard c >= 0, c < L.cols else { continue }
                let fade = 1 - Double(k) / Double(len)
                let ink = near
                    ? Self.rainNear.scaled(Float(0.45 + 0.55 * fade))
                    : Self.rainFar.scaled(Float(0.55 + 0.45 * fade))
                canvas.put(x: c, y: r, glyph: g.slash, ink: ink, density: near ? Float(0.05 * fade) : 0)
            }
        }
    }

    // MARK: - City

    private func farCity(_ g: Glyphs, _ L: Layout, _ canvas: inout GlyphCanvas) {
        let ledgeRow = Int(L.ledgeY * Double(L.rows))
        for c in 0..<L.cols {
            let bi = L.farIdx[c]
            guard bi >= 0 else { continue }
            let b = L.far[bi]
            let top = Int((b.top * Double(L.rows)).rounded())
            let lc = c - Int((b.x0 / L.cellW).rounded())
            let wc = Int(((b.x1 - b.x0) / L.cellW).rounded())
            for r in max(0, top)..<ledgeRow {
                let y = (Double(r) + 0.5) * L.cellH
                let fog = 0.30 + 0.55 * smoothstep(0.52, 0.78, y)
                var ink = Self.farMass.mix(Self.farFog, Float(fog))
                var tone = 0.14
                ink = ink.scaled(Float(0.62 + 0.10 * hash2(c, r, b.salt)))
                var dens: Float = 0
                if r == top {
                    ink = ink.mix(Self.roofRim, 0.25)
                    tone = 0.40
                } else if lc >= 1, lc < wc - 1, (lc & 1) == 1, ((r - top) & 1) == 0 {
                    let h = hash2(lc, r, b.salt &+ 9)
                    if h < b.lit {
                        let br = 0.45 + 0.4 * hash2(lc, r, b.salt &+ 10)
                        ink = Self.farWin.mix(Self.farFog, Float(fog * 0.55)).scaled(Float(br))
                        tone = 0.55 + 0.2 * br
                        dens = Float(0.12 * br)
                    }
                }
                canvas.put(x: c, y: r, glyph: g.tone(tone), ink: ink, density: dens)
            }
        }
    }

    /// Brightness of one window, 0...1, with slow fades as people come and go.
    @inline(__always)
    private func windowLight(_ wc: Int, _ wr: Int, _ b: Building, _ t: Double) -> (Double, Int) {
        let h0 = hash2(wc, wr, b.salt)
        let h1 = hash2(wc, wr, b.salt &+ 1)
        // Whole floors tend to be awake or asleep together.
        let floor = hash2(wr, 0, b.salt &+ 6)
        let baseLit = h0 < b.lit * (0.25 + 1.5 * floor * floor)
        var on: Double = baseLit ? 1 : 0
        if h1 < 0.35 {
            let period = 80 + 220 * hash2(wc, wr, b.salt &+ 2)
            let s = sin(t * 2 * .pi / period + h1 * 40)
            let flip = smoothstep(0.90, 0.975, s)
            on = baseLit ? 1 - flip : flip
        }
        let h2 = hash2(wc, wr, b.salt &+ 3)
        let kind = h2 < 0.10 ? 2 : (h2 < 0.24 ? 1 : 0)   // 2 TV, 1 dim lamp, 0 room light
        if kind == 2 {
            on *= 0.78 + 0.22 * sin(t * 1.3 + h2 * 90) * sin(t * 0.47 + h1 * 30)
        }
        return (on * (0.65 + 0.35 * hash2(wc, wr, b.salt &+ 4)), kind)
    }

    private func nearCity(_ g: Glyphs, _ L: Layout, _ t: Double, _ canvas: inout GlyphCanvas) {
        let ledgeRow = Int(L.ledgeY * Double(L.rows))
        let pitchC = max(2, Int((0.021 / L.cellW).rounded()))
        let pitchR = max(2, Int((0.033 / L.cellH).rounded()))
        let mid = L.aspect * 0.5
        for c in 0..<L.cols {
            let bi = L.nearIdx[c]
            guard bi >= 0 else { continue }
            let b = L.near[bi]
            let x = (Double(c) + 0.5) * L.cellW
            let bw = b.x1 - b.x0
            var topY = b.top
            if b.kind == 3 {
                // Stepped crown: the outer thirds start lower.
                let u = abs((x - (b.x0 + b.x1) * 0.5) / (bw * 0.5))
                if u > 0.62 { topY += 0.07 } else if u > 0.34 { topY += 0.03 }
            }
            let top = Int((topY * Double(L.rows)).rounded())
            // The face turned toward the middle of the view is the side face.
            let sideW = bw * 0.2
            let isSide = (b.x0 + b.x1) * 0.5 < mid ? x > b.x1 - sideW : x < b.x0 + sideW
            let edgeLit = (b.x0 + b.x1) * 0.5 < mid ? x < b.x0 + L.cellW : x > b.x1 - L.cellW
            let frontX0 = (b.x0 + b.x1) * 0.5 < mid ? b.x0 : b.x0 + sideW
            let lc = Int(((x - frontX0) / L.cellW).rounded(.down))
            let frontCols = Int(((bw - sideW) / L.cellW).rounded(.down))
            let neonNear = b.kind == 1 ? 1.0 : exp(-pow((x - L.neonX) / 0.22, 2)) * 0.6
            let tint = Float(0.72 + 0.45 * hash2(bi, 5, seed &+ 8))

            for r in max(0, top)..<ledgeRow {
                let y = (Double(r) + 0.5) * L.cellH
                let fog = smoothstep(0.58, 0.80, y) * 0.62
                var ink = (isSide ? Self.nearSide : Self.nearMass).scaled(tint).mix(Self.nearFog, Float(fog))
                // Sign light spills down the facades under it.
                let spill = neonNear * exp(-pow((y - L.neonBottom) / 0.07, 2)) * 0.5
                if spill > 0.02 { ink = ink.mix(Self.neonHalo, Float(spill)) }
                var tone = isSide ? 0.0 : 0.06
                ink = ink.scaled(Float(0.55 + 0.1 * hash2(c, r, b.salt &+ 7)))
                var dens: Float = 0

                if r == top {
                    ink = ink.mix(Self.roofRim, isSide ? 0.45 : 0.75)
                    tone = 0.35
                } else if edgeLit && r > top {
                    ink = ink.mix(Self.roofRim, 0.5)
                    tone = 0.30
                } else if !isSide, r >= top + 2, r < ledgeRow - 1, lc >= 1, lc < frontCols - 1,
                          lc % pitchC < pitchC - 1, (r - top - 2) % pitchR == 0 {
                    let wc = lc / pitchC
                    let wr = (r - top - 2) / pitchR
                    let (br, kind) = windowLight(wc, wr, b, t)
                    if br > 0.03 {
                        let lamp: Ink = kind == 2 ? Self.winCool : (kind == 1 ? Self.winDim : Self.winAmber.mix(Self.winGold, Float(hash2(wc, wr, b.salt &+ 5))))
                        ink = ink.mix(lamp.mix(Self.nearFog, Float(fog * 0.5)), Float(min(1, br * 1.1)))
                        tone = 0.55 + 0.30 * br
                        dens = Float(0.30 * br)
                    }
                } else if isSide, r >= top + 2, (r - top - 2) % pitchR == 0, hash2(c, r, b.salt &+ 8) < b.lit * 0.5 {
                    ink = ink.mix(Self.winDim, 0.55)
                    tone = 0.45
                    dens = 0.08
                }
                if tone <= 0.001 {
                    let i = r * L.cols + c
                    canvas.cells[i].glyph = 0
                    canvas.cells[i].density = 0
                    continue
                }
                canvas.put(x: c, y: r, glyph: g.tone(tone), ink: ink, density: dens)
            }
        }
    }

    private func spire(_ g: Glyphs, _ L: Layout, _ t: Double, _ canvas: inout GlyphCanvas) {
        guard L.spireX > 0 else { return }
        let c = Int(L.spireX / L.cellW)
        let topRow = Int(((L.spireTop - 0.13) * Double(L.rows)).rounded())
        let baseRow = Int((L.spireTop * Double(L.rows)).rounded())
        for r in topRow..<baseRow {
            canvas.put(x: c, y: r, glyph: g.bar, ink: Self.strut.mix(Self.roofRim, 0.3), density: 0)
        }
        // Slow, eased beacon: brightens and fades, never snaps.
        let s = max(0, sin(t * 2 * .pi / 3.2))
        let p = pow(s, 5)
        let ink = Self.beacon.scaled(Float(0.3 + 0.7 * p))
        canvas.put(x: c, y: topRow - 1, glyph: g.tone(0.6 + 0.35 * p), ink: ink, density: Float(0.15 + 0.85 * p))
        if p > 0.2 {
            let halo = Self.beacon.scaled(Float(0.35 * p))
            canvas.put(x: c - 1, y: topRow - 1, glyph: g.dot, ink: halo, density: Float(0.3 * p))
            canvas.put(x: c + 1, y: topRow - 1, glyph: g.dot, ink: halo, density: Float(0.3 * p))
        }
    }

    private func waterTower(_ g: Glyphs, _ L: Layout, _ canvas: inout GlyphCanvas) {
        guard L.towerX > 0 else { return }
        let rowsD = Double(L.rows)
        let roof = L.towerRoof
        let tankBottom = roof - 0.055
        let tankTop = tankBottom - 0.115
        let coneTop = tankTop - 0.045
        let half = 0.045
        let c0 = Int((L.towerX - half - 0.01) / L.cellW)
        let c1 = Int((L.towerX + half + 0.01) / L.cellW)
        let r0 = Int(coneTop * rowsD)
        let r1 = Int(roof * rowsD)
        for r in r0..<r1 {
            let y = (Double(r) + 0.5) * L.cellH
            for c in c0...c1 {
                let x = (Double(c) + 0.5) * L.cellW
                let u = (x - L.towerX) / half          // -1...1 across the tank
                if y < tankTop {
                    // Conical roof.
                    let k = (y - coneTop) / (tankTop - coneTop)
                    guard abs(u) <= k * 1.08 + 0.05 else { continue }
                    let lit = smoothstep(-0.2, 1.0, u) * 0.6 + 0.15
                    let ink = Self.tankBody.mix(Self.tankLit, Float(lit * 0.7))
                    canvas.put(x: c, y: r, glyph: g.tone(0.5 + lit * 0.3), ink: ink, density: Float(0.04 * lit))
                } else if y < tankBottom {
                    guard abs(u) <= 1 else { continue }
                    // A cylinder lit from the street on the right.
                    let shade = smoothstep(-0.6, 1.0, u)
                    let rim = smoothstep(0.72, 0.98, u)
                    let hoop = Int((y - tankTop) / L.cellH) % 3 == 1
                    var ink = Self.tankBody.mix(Self.tankLit, Float(0.12 + shade * 0.35 + rim * 0.5))
                    if hoop { ink = ink.mix(Self.tankHoop, 0.45) }
                    let tone = hoop ? 0.62 : 0.56 + 0.15 * shade + 0.12 * rim
                    canvas.put(x: c, y: r, glyph: hoop ? g.dash : g.tone(tone), ink: ink,
                               density: Float(0.12 * rim))
                } else {
                    // Legs and one cross brace.
                    let legL = abs(u + 0.75) < 0.16
                    let legR = abs(u - 0.75) < 0.16
                    if legL || legR {
                        canvas.put(x: c, y: r, glyph: g.bar, ink: Self.strut, density: 0)
                    } else if abs(u) < 0.62 {
                        let k = (y - tankBottom) / (roof - tankBottom)
                        if abs(u - (k * 1.5 - 0.75)) < 0.14 {
                            canvas.put(x: c, y: r, glyph: g.backslash, ink: Self.strut.scaled(0.8), density: 0)
                        } else if abs(u + (k * 1.5 - 0.75)) < 0.14 {
                            canvas.put(x: c, y: r, glyph: g.slash, ink: Self.strut.scaled(0.8), density: 0)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Neon

    private static let signW = 25
    private static let signH = 9

    /// Tube mask for the sign: the word MOJO in a 5×7 face, one pixel margin.
    private static let signMask: [Float] = {
        let letters: [[String]] = [
            ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
            [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
            ["..###", "...#.", "...#.", "...#.", "...#.", "#..#.", ".##.."],
            [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        ]
        var m = [Float](repeating: 0, count: signW * signH)
        for (li, rowsOfLetter) in letters.enumerated() {
            let ox = 1 + li * 6
            for (y, row) in rowsOfLetter.enumerated() {
                for (x, ch) in row.enumerated() where ch == "#" {
                    m[(y + 1) * signW + ox + x] = 1
                }
            }
        }
        return m
    }()

    /// The same mask, blurred, for the panel's pink wash.
    private static let signHalo: [Float] = {
        var a = signMask
        for _ in 0..<2 {
            var b = a
            for y in 0..<signH {
                for x in 0..<signW {
                    var s: Float = 0
                    var n: Float = 0
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let xx = x + dx
                            let yy = y + dy
                            if xx >= 0, yy >= 0, xx < signW, yy < signH {
                                s += a[yy * signW + xx]
                            }
                            n += 1
                        }
                    }
                    b[y * signW + x] = s / n
                }
            }
            a = b
        }
        return a
    }()

    @inline(__always)
    private func sampleSign(_ m: [Float], _ fx: Double, _ fy: Double) -> Double {
        let x0 = Int(floor(fx))
        let y0 = Int(floor(fy))
        let tx = Float(fx - Double(x0))
        let ty = Float(fy - Double(y0))
        @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
            guard x >= 0, y >= 0, x < Self.signW, y < Self.signH else { return 0 }
            return m[y * Self.signW + x]
        }
        let a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * tx
        let b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * tx
        return Double(a + (b - a) * ty)
    }

    private func neonSign(_ g: Glyphs, _ L: Layout, _ dip: Double, _ canvas: inout GlyphCanvas) {
        let sx0 = L.neonX - L.neonW * 0.5
        let sy0 = L.neonBottom - L.neonH
        let px = L.neonW / Double(Self.signW)
        let py = L.neonH / Double(Self.signH)
        let c0 = max(0, Int(sx0 / L.cellW) - 1)
        let c1 = min(L.cols - 1, Int((sx0 + L.neonW) / L.cellW) + 1)
        let r0 = max(0, Int(sy0 / L.cellH) - 1)
        let r1 = min(L.rows - 1, Int(L.neonBottom / L.cellH))
        let jLevel = 1 - 0.62 * dip

        // Scaffold first, so the panel sits on it.
        let roofRow = Int((L.near.first(where: { $0.kind == 1 })?.top ?? 0.555) * Double(L.rows))
        for leg in [0.18, 0.82] {
            let c = Int((sx0 + L.neonW * leg) / L.cellW)
            if r1 + 1 < roofRow {
                for r in (r1 + 1)..<roofRow {
                    canvas.put(x: c, y: r, glyph: g.bar, ink: Self.strut, density: 0)
                }
            }
        }

        for r in r0...r1 {
            let y = (Double(r) + 0.5) * L.cellH
            let fy = (y - sy0) / py - 0.5
            for c in c0...c1 {
                let x = (Double(c) + 0.5) * L.cellW
                let fx = (x - sx0) / px - 0.5
                var v = sampleSign(Self.signMask, fx, fy)
                var h = sampleSign(Self.signHalo, fx, fy)
                if fx > 12.4, fx < 17.6, fy > 0.4, fy < 7.6 {
                    v *= jLevel
                    h *= 0.5 + 0.5 * jLevel
                }
                let inside = fx > -0.5 && fx < Double(Self.signW) - 0.5 && fy > -0.5 && fy < Double(Self.signH) - 0.5
                if v > 0.30 {
                    let core = smoothstep(0.55, 1.0, v)
                    let ink = Self.neonPink.mix(Self.neonCore, Float(core * 0.65))
                    canvas.put(x: c, y: r, glyph: v > 0.7 ? g.hash : g.tone(0.6), ink: ink,
                               density: Float(0.45 + 0.4 * v))
                } else if inside {
                    let wash = min(1, h * 1.6)
                    let ink = Self.panel.mix(Self.neonHalo, Float(wash))
                    canvas.put(x: c, y: r, glyph: g.tone(0.22 + 0.25 * wash), ink: ink,
                               density: Float(0.15 * wash))
                } else if h > 0.08 {
                    canvas.put(x: c, y: r, glyph: g.dot, ink: Self.neonHalo, density: Float(0.2 * h))
                }
            }
        }
    }

    // MARK: - Parapet, deck, puddles

    /// Warm light from the open stairwell door behind the viewer: strongest
    /// near the bottom of the frame, centred a little left of the cat.
    @inline(__always)
    private func stairLight(_ x: Double, _ y: Double, _ L: Layout) -> Double {
        let dx = (x - (L.catX - 0.05)) / max(0.45, L.aspect * 0.32)
        let fall = smoothstep(L.ledgeY, 1.05, y)
        return exp(-dx * dx) * (0.35 + 0.65 * fall)
    }

    private struct Puddle {
        var x: Double
        var y: Double
        var rx: Double
        var ry: Double
    }

    private func puddles(_ L: Layout) -> [Puddle] {
        let depth = 1 - L.deckY
        var p = [Puddle(x: L.neonX + 0.03, y: L.deckY + depth * 0.60, rx: max(0.16, L.neonW * 0.5), ry: depth * 0.34)]
        // One under the cat, so it sits over its own reflection.
        p.append(Puddle(x: L.catX + 0.03, y: L.deckY + depth * 0.52, rx: 0.17, ry: depth * 0.30))
        let x3 = L.neonX - L.neonW * 0.5 - 0.25
        if x3 > 0.06 {
            p.append(Puddle(x: x3, y: L.deckY + depth * 0.75, rx: 0.12, ry: depth * 0.18))
        }
        return p
    }

    private func ledgeAndDeck(_ g: Glyphs, _ L: Layout, _ t: Double, _ canvas: inout GlyphCanvas) {
        let rowsD = Double(L.rows)
        let ledgeRow = Int(L.ledgeY * rowsD)
        let deckRow = Int(L.deckY * rowsD)
        let pools = puddles(L)

        // Lip of the parapet: wet concrete catching the city and the sign.
        for c in 0..<L.cols {
            let x = (Double(c) + 0.5) * L.cellW
            let pink = exp(-pow((x - L.neonX) / 0.20, 2)) * 0.75
            let amber = 0.25 + 0.15 * noise2(x * 9, 1, seed &+ 21)
            let shadow = abs(x - L.catX) < L.catS * 0.26 ? 0.75 : 0
            var ink = Self.ledgeTop.mix(Self.rimAmber.scaled(0.55), Float(amber * 0.5))
            ink = ink.mix(Self.neonPink.scaled(0.8), Float(pink))
            ink = ink.scaled(Float(1 - shadow))
            let sheen = (pink + amber) * (1 - shadow)
            canvas.put(x: c, y: ledgeRow, glyph: g.dash, ink: ink, density: Float(0.12 * sheen))
            if ledgeRow + 1 < L.rows {
                canvas.put(x: c, y: ledgeRow + 1, glyph: g.under, ink: Self.ledgeTop.scaled(0.45), density: 0)
            }
        }
        // Face of the parapet: dark block with faint drip stains.
        if ledgeRow + 2 < deckRow {
            for r in (ledgeRow + 2)..<deckRow {
                for c in 0..<L.cols {
                    let x = (Double(c) + 0.5) * L.cellW
                    let stain = hash2(c, 3, seed &+ 22) < 0.12 ? 0.08 : 0
                    let course = (r - ledgeRow) % 3 == 0
                    let tone = course ? 0.30 : 0.30 + 0.06 * hash2(c, r, seed &+ 23) + stain
                    // The face looks at us, so it catches the stairwell light.
                    let warm = stairLight(x, (Double(r) + 0.5) * L.cellH, L)
                    let ink = Self.ledgeFace.mix(Self.nearFog, Float(0.12 + stain)).mix(Self.stairWarm, Float(warm * 0.7))
                    canvas.put(x: c, y: r, glyph: course ? g.under : g.tone(tone), ink: ink, density: 0)
                }
            }
        }

        // Deck: wet tar that mirrors the parapet, the cat and the city above
        // it, faintly everywhere and clearly in the puddles. Read from the
        // canvas, so it has to run after everything it reflects.
        let lipRow = ledgeRow - 1
        for r in deckRow..<L.rows {
            let y = (Double(r) + 0.5) * L.cellH
            let depthK = (y - L.deckY) / (1 - L.deckY)
            let src = lipRow - Int((Double(r - deckRow) * 1.45).rounded())
            let cool = Self.deck.mix(Self.nearFog, Float(0.30 - 0.18 * depthK))
            for c in 0..<L.cols {
                let x = (Double(c) + 0.5) * L.cellW
                let base = cool.mix(Self.stairWarm, Float(stairLight(x, y, L)))
                var wet = 0.0
                for p in pools {
                    let dx = (x - p.x) / p.rx
                    let dy = (y - p.y) / p.ry
                    guard abs(dx) < 1.4, abs(dy) < 1.6 else { continue }
                    let e = dx * dx + dy * dy + 0.45 * (noise2(x * 14, y * 22, seed &+ 24) - 0.5)
                    wet = max(wet, 1 - smoothstep(0.85, 1.0, e))
                }
                let pool = wet > 0.5
                let strength = pool ? 0.62 - 0.22 * depthK : 0.24 - 0.12 * depthK
                // Ripples bend the reflection sideways a cell or so.
                let wob = sin(Double(r) * 1.9 + t * 0.8 + Double(c) * 0.07) * (pool ? 0.9 : 0.5)
                    + sin(t * 0.37 + Double(r) * 0.6) * 0.5
                let sc = c + Int(wob.rounded())
                var ink = pool ? Self.puddleSky : base
                let lightHere = stairLight(x, y, L)
                var glyph: UInt8 = pool ? 0 : g.tone(0.30 + 0.22 * lightHere)
                var dens: Float = 0
                if pool, wet < 0.8 { glyph = g.dot }          // the puddle's lip
                if src >= 0, sc >= 0, sc < L.cols {
                    let cell = canvas.cells[src * L.cols + sc]
                    if cell.glyph > 0 {
                        let k = strength * min(1, 0.45 + Double(cell.density) * 1.5)
                        if pool {
                            if cell.density > 0.06 {
                                ink = Self.puddleSky.mix(cell.ink, Float(k))
                                glyph = cell.density > 0.25 ? cell.glyph : g.tilde
                            }
                        } else {
                            ink = ink.mix(cell.ink, Float(k))
                        }
                        dens = cell.density * Float(strength * 0.5)
                    }
                }
                // The sign smears down the wet roof in vertical streaks.
                let under = exp(-pow((x - L.neonX) / (L.neonW * 0.42), 2))
                if under > 0.05 {
                    let streak = under * (0.35 + 0.65 * noise2(Double(c) * 0.55, Double(r) * 0.22 - t * 0.15, seed &+ 26))
                    let k = streak * (pool ? 0.75 : 0.35) * (1 - 0.5 * depthK)
                    ink = ink.mix(Self.neonPink, Float(k))
                    dens = max(dens, Float(0.30 * k))
                    if pool {
                        if glyph == 0, k > 0.15 { glyph = k > 0.45 ? g.colon : g.dot }
                    } else if k > 0.3 {
                        glyph = g.tone(0.5)
                    }
                }
                if glyph == 0 {
                    // Still water: clear whatever was here, show the sky colour.
                    let i = r * L.cols + c
                    canvas.cells[i].glyph = 0
                    canvas.cells[i].density = 0
                    continue
                }
                canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: dens)
            }
        }

        // Rings where drops land.
        for (pi, p) in pools.enumerated() {
            let n = p.rx > 0.15 ? 6 : 3
            for k in 0..<n {
                let period = 2.4 + 1.6 * hash2(pi, k, seed &+ 31)
                let phase = hash2(pi, k, seed &+ 32) * period
                let cyc = (t + phase) / period
                let ci = Int(floor(cyc))
                let lt = (cyc - Double(ci)) * period
                let life = 1.5
                guard lt < life else { continue }
                let a = hash2(ci, k &+ pi * 17, seed &+ 33) * 2 * .pi
                let d = sqrt(hash2(ci, k &+ pi * 17, seed &+ 34)) * 0.7
                let cx = p.x + cos(a) * d * p.rx
                let cy = p.y + sin(a) * d * p.ry
                let rad = 0.008 + lt * 0.022
                let fade = 1 - lt / life
                let ringRY = rad * 0.38
                let cA = Int((cx - rad) / L.cellW) - 1
                let cB = Int((cx + rad) / L.cellW) + 1
                let rA = Int((cy - ringRY) / L.cellH) - 1
                let rB = Int((cy + ringRY) / L.cellH) + 1
                for r in max(deckRow, rA)...min(L.rows - 1, max(rA, rB)) {
                    for c in max(0, cA)...min(L.cols - 1, max(cA, cB)) {
                        let x = (Double(c) + 0.5) * L.cellW
                        let y = (Double(r) + 0.5) * L.cellH
                        let dx = (x - cx) / rad
                        let dy = (y - cy) / ringRY
                        let e = sqrt(dx * dx + dy * dy)
                        let band = (L.cellW / rad) * 0.9
                        guard abs(e - 1) < band else { continue }
                        let ink = Self.rainNear.scaled(Float(0.25 + 0.45 * fade))
                        canvas.put(x: c, y: r, glyph: abs(dy) > 0.6 ? g.dash : g.dot, ink: ink,
                                   density: Float(0.06 * fade))
                    }
                }
            }
        }
    }

    // MARK: - Cat

    private struct Pose {
        var breath: Double
        var headX: Double
        var headY: Double
        var earL: Double
        var earR: Double
        var sway: Double
    }

    private func pose(_ t: Double) -> Pose {
        let breath = 1 + 0.014 * sin(t * 2 * .pi / 4.6)
        // The cat turns its head a little toward the sign when the J sags.
        let look = neonDip(t - 0.5)
        // A slow, idle glance to the other side now and then.
        let glance = bump((t + 9).truncatingRemainder(dividingBy: 47), 7.0)
        let headX = -0.030 * look + 0.022 * glance
        // Ear flicks: short but eased.
        let flickCycle = 19.0
        let fn = Int(floor(t / flickCycle))
        let ft = t - Double(fn) * flickCycle - hash2(fn, 41, seed) * 12
        let flick = bump(ft, 0.55)
        let earL = 0.035 * look + (hash2(fn, 42, seed) < 0.5 ? flick * 0.05 : 0)
        let earR = -0.01 * look + (hash2(fn, 42, seed) >= 0.5 ? flick * 0.05 : 0)
        let sway = sin(t * 0.42) * 0.65 + sin(t * 0.153 + 1.1) * 0.35
        return Pose(breath: breath, headX: headX, headY: 0.012 * look, earL: earL, earR: earR, sway: sway)
    }

    @inline(__always)
    private func smin(_ a: Double, _ b: Double, _ k: Double) -> Double {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    @inline(__always)
    private func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> Double {
        let k = ((x / rx) * (x / rx) + (y / ry) * (y / ry)).squareRoot()
        return (k - 1) * min(rx, ry)
    }

    @inline(__always)
    private func triangle(_ px: Double, _ py: Double,
                          _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ cx: Double, _ cy: Double) -> Double {
        let e0x = bx - ax, e0y = by - ay
        let e1x = cx - bx, e1y = cy - by
        let e2x = ax - cx, e2y = ay - cy
        let v0x = px - ax, v0y = py - ay
        let v1x = px - bx, v1y = py - by
        let v2x = px - cx, v2y = py - cy
        let h0 = max(0, min(1, (v0x * e0x + v0y * e0y) / (e0x * e0x + e0y * e0y)))
        let h1 = max(0, min(1, (v1x * e1x + v1y * e1y) / (e1x * e1x + e1y * e1y)))
        let h2 = max(0, min(1, (v2x * e2x + v2y * e2y) / (e2x * e2x + e2y * e2y)))
        let q0x = v0x - e0x * h0, q0y = v0y - e0y * h0
        let q1x = v1x - e1x * h1, q1y = v1y - e1y * h1
        let q2x = v2x - e2x * h2, q2y = v2y - e2y * h2
        let s: Double = (e0x * e2y - e0y * e2x) < 0 ? -1 : 1
        let d = min(q0x * q0x + q0y * q0y, min(q1x * q1x + q1y * q1y, q2x * q2x + q2y * q2y))
        let w0 = s * (v0x * e0y - v0y * e0x)
        let w1 = s * (v1x * e1y - v1y * e1x)
        let w2 = s * (v2x * e2y - v2y * e2x)
        let inside = w0 >= 0 && w1 >= 0 && w2 >= 0
        return inside ? -d.squareRoot() : d.squareRoot()
    }

    @inline(__always)
    private func segment(_ px: Double, _ py: Double, _ ax: Double, _ ay: Double,
                         _ bx: Double, _ by: Double, _ ra: Double, _ rb: Double) -> Double {
        let bax = bx - ax, bay = by - ay
        let pax = px - ax, pay = py - ay
        let h = max(0, min(1, (pax * bax + pay * bay) / (bax * bax + bay * bay)))
        let dx = pax - bax * h, dy = pay - bay * h
        return (dx * dx + dy * dy).squareRoot() - (ra + (rb - ra) * h)
    }

    /// Signed distance to the cat, in cat units (1 = ear-tip height), y up,
    /// origin on the ledge under its spine.
    private func catSDF(_ x: Double, _ y: Double, _ p: Pose) -> Double {
        let b = p.breath
        var d = ellipse(x, y - 0.17, 0.245, 0.185 * b)                // haunches
        d = smin(d, ellipse(x, y - 0.40, 0.140 * b, 0.215), 0.12)      // back and shoulders
        let hx = p.headX
        let hy = 0.700 + p.headY
        let head = ellipse(x - hx, y - hy, 0.158, 0.132)
        d = smin(d, head, 0.035)
        // Ears, a little outward, tips moved by the pose.
        let earLd = triangle(x, y, hx - 0.140, hy + 0.050, hx - 0.012, hy + 0.124,
                             hx - 0.108 - p.earL, hy + 0.228)
        let earRd = triangle(x, y, hx + 0.140, hy + 0.050, hx + 0.108 + p.earR, hy + 0.228,
                             hx + 0.012, hy + 0.124)
        d = smin(d, min(earLd, earRd), 0.02)
        // Tail: along the ledge to the right, tip curling up and swaying.
        let s = p.sway
        let t0 = segment(x, y, 0.17, 0.06, 0.33, 0.022, 0.050, 0.044)
        let t1 = segment(x, y, 0.33, 0.022, 0.46, 0.035, 0.044, 0.040)
        let t2 = segment(x, y, 0.46, 0.035, 0.52 + 0.02 * s, 0.12, 0.040, 0.036)
        let t3 = segment(x, y, 0.52 + 0.02 * s, 0.12, 0.49 + 0.06 * s, 0.20 - 0.01 * abs(s), 0.036, 0.030)
        d = smin(d, min(min(t0, t1), min(t2, t3)), 0.04)
        return max(d, -y)
    }

    /// The cat is a ginger tabby, lit from behind us by the open stairwell
    /// door, so its back is a warm shaded form; the sign rims its left side
    /// pink and the city haze rims its top.
    private func cat(_ g: Glyphs, _ L: Layout, _ t: Double, _ canvas: inout GlyphCanvas) {
        let p = pose(t)
        let S = L.catS
        let baseY = L.ledgeY + 0.5 * L.cellH   // sits on the lip row
        let c0 = max(0, Int((L.catX - 0.36 * S) / L.cellW))
        let c1 = min(L.cols - 1, Int((L.catX + 0.66 * S) / L.cellW))
        let r0 = max(0, Int((baseY - 0.98 * S) / L.cellH))
        let r1 = min(L.rows - 1, Int(baseY / L.cellH))
        let cellQ = L.cellH / S          // one row, in cat units
        let eps = 0.5 * cellQ
        let roundness = 0.10             // how far in from the edge the form turns to face us
        // Light from the stairwell: behind the viewer, up and to the left.
        let lx = -0.38, ly = 0.42, lz = 0.82
        guard r0 <= r1, c0 <= c1 else { return }

        for r in r0...r1 {
            let wy = (Double(r) + 0.5) * L.cellH
            let qy = (baseY - wy) / S
            for c in c0...c1 {
                let wx = (Double(c) + 0.5) * L.cellW
                let qx = (wx - L.catX) / S
                let d = catSDF(qx, qy, p)
                if d > 0.6 * cellQ { continue }
                if d > 0 {
                    // Soft fringe just outside the fur: the light wrapping round.
                    let k = 1 - d / (0.6 * cellQ)
                    let ink = qx < -0.04 ? Self.rimPink : Self.rimAmber
                    canvas.put(x: c, y: r, glyph: g.dot, ink: ink.scaled(Float(0.35 * k)), density: Float(0.15 * k))
                    continue
                }
                let depth = smoothstep(0, roundness, -d)
                var nx = 0.0, ny = 0.0, nz = 1.0
                if depth < 0.999 {
                    let gx = catSDF(qx + eps, qy, p) - catSDF(qx - eps, qy, p)
                    let gy = catSDF(qx, qy + eps, p) - catSDF(qx, qy - eps, p)
                    let gl = max(1e-6, (gx * gx + gy * gy).squareRoot())
                    // A rounded profile: flat-on in the middle, edge-on at the rim.
                    nz = (depth * (2 - depth)).squareRoot()
                    let side = (1 - nz * nz).squareRoot()
                    nx = gx / gl * side
                    ny = gy / gl * side
                }
                let lambert = max(0, nx * lx + ny * ly + nz * lz)

                // Tabby stripes wrap round the body, so they bow downward at the sides.
                let onHead = qy > 0.585
                let onTail = qx > 0.20 && qy < 0.24
                var phase: Double
                if onHead {
                    phase = (qx - p.headX) * 34 + 0.6 * sin((qy - 0.7) * 12)
                } else if onTail {
                    phase = qx * 52 - qy * 18
                } else {
                    phase = (qy + 1.1 * qx * qx) * 30 + 0.7 * noise2(qx * 6, qy * 4, seed &+ 53)
                }
                let fuzz = noise2(qx * 30, qy * 30, seed &+ 54)
                var stripe = smoothstep(0.25, 0.85, sin(phase) + 0.35 * (fuzz - 0.5))
                if onHead { stripe *= smoothstep(0.62, 0.72, qy) * (1 - smoothstep(0.80, 0.84, qy)) }
                stripe *= 0.35 + 0.65 * depth

                var lum = 0.30 + 0.72 * lambert
                lum *= 1 - 0.55 * stripe
                // The head throws a soft shadow onto the neck, which sets it apart.
                let neck = (qy - 0.555) / 0.045
                lum *= 1 - 0.55 * exp(-neck * neck)
                lum += 0.06 * (fuzz - 0.5)
                lum = max(0, min(1, lum))

                var ink: Ink
                if lum < 0.35 {
                    ink = Self.gingerDark.mix(Self.gingerShade, Float(lum / 0.35))
                } else if lum < 0.7 {
                    ink = Self.gingerShade.mix(Self.gingerMid, Float((lum - 0.35) / 0.35))
                } else {
                    ink = Self.gingerMid.mix(Self.gingerLit, Float((lum - 0.7) / 0.3))
                }
                ink = ink.mix(Self.stripeInk, Float(stripe * 0.55))

                // Rims: pink from the sign on the left, pale haze along the top.
                let edge = 1 - smoothstep(0.35 * cellQ, 1.1 * cellQ, -d)
                let gl2 = max(1e-6, (nx * nx + ny * ny).squareRoot())
                let ex = nx / gl2, ey = ny / gl2
                let pinkRim = edge * smoothstep(0.25, 0.75, -ex * 0.95 + ey * 0.2)
                let coolRim = edge * smoothstep(0.30, 0.80, ex * 0.9 + ey * 0.1) * 0.8
                let topRim = edge * smoothstep(0.35, 0.85, ey) * 0.9
                var rim = 0.0
                if pinkRim > 0.05 {
                    ink = ink.mix(Self.rimPink, Float(pinkRim))
                    rim = pinkRim
                } else if coolRim > 0.05 {
                    ink = ink.mix(Self.rimCool, Float(coolRim))
                    rim = coolRim * 0.8
                }
                if topRim > 0.05 {
                    ink = ink.mix(Self.rimAmber, Float(topRim))
                    rim = max(rim, topRim)
                }
                let shade = max(lum, rim)
                let glyph = g.tone(0.50 + 0.46 * shade)
                let i = r * L.cols + c
                canvas.cells[i].glyph = glyph
                canvas.cells[i].ink = ink
                canvas.cells[i].density = Float(0.30 * lum + 0.40 * rim)
            }
        }
    }
}
