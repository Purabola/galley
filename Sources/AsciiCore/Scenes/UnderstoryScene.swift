import Foundation

// MARK: - Glyph lookup

/// Ramp indices resolved once per frame, so the per-cell loops never search
/// the ramp string (that search made the first pass slow and the ASCII noisy).
fileprivate struct InkGlyphs {
    var dot: UInt8 = 0
    var comma: UInt8 = 0
    var apos: UInt8 = 0
    var tick: UInt8 = 0
    var tilde: UInt8 = 0
    var dash: UInt8 = 0
    var under: UInt8 = 0
    var colon: UInt8 = 0
    var semi: UInt8 = 0
    var pipe: UInt8 = 0
    var ell: UInt8 = 0
    var capI: UInt8 = 0
    var bang: UInt8 = 0
    var lParen: UInt8 = 0
    var rParen: UInt8 = 0
    var slash: UInt8 = 0
    var backslash: UInt8 = 0
    var star: UInt8 = 0
    var amp: UInt8 = 0
    var percent: UInt8 = 0
    var hash: UInt8 = 0
    var atSign: UInt8 = 0
    var eight: UInt8 = 0
    var caret: UInt8 = 0
    var vee: UInt8 = 0

    private var lut: [UInt8] = []

    init(ramp: [Character]) {
        var table = [UInt8](repeating: 0, count: 128)
        for (i, c) in ramp.enumerated() {
            if let a = c.asciiValue, Int(a) < 128 {
                table[Int(a)] = UInt8(truncatingIfNeeded: i + 1)
            }
        }
        lut = table
        dot = table[46]; comma = table[44]; apos = table[39]; tick = table[96]
        tilde = table[126]; dash = table[45]; under = table[95]
        colon = table[58]; semi = table[59]; pipe = table[124]
        ell = table[108]; capI = table[73]; bang = table[33]
        lParen = table[40]; rParen = table[41]; slash = table[47]; backslash = table[92]
        star = table[42]; amp = table[38]; percent = table[37]; hash = table[35]
        atSign = table[64]; eight = table[56]; caret = table[94]; vee = table[118]
    }

    @inline(__always)
    func glyph(_ ch: Character) -> UInt8 {
        guard let a = ch.asciiValue, Int(a) < 128 else { return 0 }
        return lut[Int(a)]
    }
}

fileprivate struct TrunkPlan {
    var x: Double
    var width: Double
    var lean: Double
    var bend: Double
    var baseY: Double
    var moss: Double
    var swell: Double
    var id: UInt64
}

fileprivate struct LeafCluster {
    var x: Double
    var y: Double
    var rx: Double
    var ry: Double
    var sway: Double
    var phase: Double
    var mass: Double
    var id: UInt64
}

// MARK: - Scene

/// A forest floor at 05:40: three planes of trunks under a swaying canopy,
/// light shafts in the fog, an owl on a branch, mycelium under the soil.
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
            top: Ink(0x0B110D),
            bottom: Ink(0x020403),
            light: Ink(r: 0.055, g: 0.048, b: 0.032),
            glowInk: Ink(0xD9A05B),
            lightCenter: SIMD2(0.50, 0.08),
            lightRadius: 0.72,
            vignette: 0.58
        )
    }

    public var glowStrength: Float { 0.26 }

    // MARK: Palette

    private static let mist = Ink(0xD7DEE0)
    private static let sage = Ink(0x6E8B5A)
    private static let lichen = Ink(0xC9D3B0)
    private static let bark = Ink(0x424A3E)      // lifted from 0x2A2E28 so it reads
    private static let barkDark = Ink(0x1C211A)
    private static let amber = Ink(0xD9A05B)
    private static let fogInk = Ink(0x9AA8A6)

    private static let leafDeep = Ink(0x161D10)
    private static let leafMid = Ink(0x3E5630)
    private static let leafLit = Ink(0x8FA871)
    private static let leafTip = Ink(0xC9D3B0)

    private static let soil = Ink(0x23201A)
    private static let bgMid = Ink(0x0A0F0C)
    private static let owlDeep = Ink(0x2A2E26)
    private static let owlMid = Ink(0x7A8071)
    private static let owlLit = Ink(0xC0C7B4)

    // MARK: - Entry

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let w = canvas.worldAspect
        let gs = InkGlyphs(ramp: canvas.ramp)

        drawSoilBase(canvas: &canvas, gs: gs)
        drawShafts(time: time, canvas: &canvas, gs: gs, w: w)
        drawFarTrunks(canvas: &canvas, gs: gs, w: w)
        drawMidPlane(time: time, canvas: &canvas, gs: gs, w: w)
        drawCanopy(time: time, canvas: &canvas, gs: gs, w: w)
        drawShrubs(canvas: &canvas, gs: gs, w: w)
        // The banks sit in the middle distance: in front of the far leaves and
        // trunks, behind the near trunks, ferns and the owl.
        drawFog(time: time, canvas: &canvas, gs: gs)
        drawNearPlane(time: time, canvas: &canvas, gs: gs, w: w)
        drawMycelium(time: time, canvas: &canvas, gs: gs, w: w)
        drawGround(canvas: &canvas, gs: gs)
        drawLightPools(time: time, canvas: &canvas, gs: gs, w: w)
        drawFerns(time: time, canvas: &canvas, gs: gs, w: w)
        drawMushrooms(time: time, canvas: &canvas, gs: gs, w: w)
        drawOwl(time: time, canvas: &canvas, gs: gs, w: w)
        drawFireflies(time: time, canvas: &canvas, gs: gs, w: w)
    }

    // MARK: - Geometry

    /// Fog banks: centre y and half-thickness. The trunk planes read this so
    /// anything behind a bank dissolves into it.
    private static let fogBands: [(Double, Double)] = [
        (0.255, 0.055),
        (0.545, 0.050),
        (0.755, 0.040),
    ]

    /// The ground line: uneven, never perfectly level. Sits low so the soil
    /// cross-section is about a tenth of the frame.
    @inline(__always)
    private func surfaceY(_ x: Double) -> Double {
        0.880 + 0.013 * sin(x * 2.1 + 1.3) + 0.006 * sin(x * 5.9 + 2.7)
    }

    /// Soft profile of the fog banks at a height: 0 clear air, 1 bank core.
    @inline(__always)
    private func fogProfile(_ y: Double) -> Double {
        var p = 0.0
        for band in Self.fogBands {
            let fy = (y - band.0) / band.1
            p = max(p, exp(-fy * fy * 1.0))
        }
        return p
    }

    /// Smooth 2D value noise: blobs, not grain. Used for fog wisps.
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

    /// Glyph for a stroke direction, in cells. Near-vertical strokes need the
    /// pipe: without it a frond drawn straight up comes out as a run of
    /// slashes and turns into scribble.
    @inline(__always)
    private static func directionGlyph(_ gs: InkGlyphs, _ dx: Double, _ dy: Double) -> UInt8 {
        let ax = abs(dx)
        let ay = abs(dy)
        if ay > ax * 2.2 { return gs.pipe }
        if ax > ay * 2.2 { return gs.dash }
        return dx * dy > 0 ? gs.backslash : gs.slash
    }

    /// Windows of open sky between the leaf clumps. The centre one is the
    /// clearing: nothing hangs over the middle of the frame.
    private func inSkyGap(_ x: Double, _ y: Double, _ w: Double) -> Bool {
        let gaps: [(Double, Double, Double, Double)] = [
            (0.255 * w, 0.058, 0.072, 0.062),
            (0.500 * w, 0.038, 0.150, 0.090),
            (0.735 * w, 0.072, 0.066, 0.052),
        ]
        for g in gaps {
            let dx = (x - g.0) / g.2
            let dy = (y - g.1) / g.3
            if dx * dx + dy * dy < 1 { return true }
        }
        return false
    }

    /// 1 in the open clearing, 0 out where the near trunks frame the plate.
    /// Composition only: the trunk planes and the canopy both read it, so
    /// nothing tall lands in the middle ~60% of the width.
    @inline(__always)
    private func clearing(_ x: Double, _ w: Double) -> Double {
        let u = (x / max(w, 1e-6) - 0.5) / 0.30
        return max(0, 1 - u * u)
    }

    // MARK: - Soil cross-section

    private func drawSoilBase(canvas: inout GlyphCanvas, gs: InkGlyphs) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        for c in 0..<cols {
            let x = (Double(c) + 0.5) * cw
            let top = Int(surfaceY(x) * Double(rows)) + 1
            if top >= rows { continue }
            for r in max(0, top)..<rows {
                let n = hash2(c, r, seed &+ 91)
                if n < 0.34 {
                    let deep = Double(r) / Double(rows)
                    let ink = Self.soil.mix(Self.barkDark, Float(0.5 * deep))
                    canvas.put(x: c, y: r, glyph: n < 0.10 ? gs.colon : gs.dot,
                               ink: ink, density: Float(0.04 + 0.06 * n))
                }
            }
        }
    }

    // MARK: - Light shafts

    /// x fraction of the width, slope, half-width at the top, half-width at
    /// the floor, top y, floor y, phase, strength. Three beams, all leaning
    /// out of the open sky above the clearing.
    private static let shaftPlans: [(Double, Double, Double, Double, Double, Double, Double, Double)] = [
        (0.278, 0.30, 0.013, 0.090, 0.010, 0.862, 0.0, 0.70),
        (0.462, 0.26, 0.011, 0.072, 0.008, 0.802, 2.2, 0.58),
        (0.648, 0.34, 0.009, 0.054, 0.022, 0.748, 4.1, 0.44),
    ]

    /// Where a beam sits at a fraction t down its run: a gentle curve, so the
    /// slant reads all the way instead of only near the floor.
    @inline(__always)
    private static func shaftX(_ x0: Double, _ slope: Double, _ t: Double) -> Double {
        x0 + slope * t * (0.45 + 0.55 * t)
    }

    private func drawShafts(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        for (si, sh) in Self.shaftPlans.enumerated() {
            let (xf, slope, w0, w1, y0, y1, phase, strength) = sh
            let x0 = xf * w
            let breath = 0.72 + 0.28 * sin(time * 0.105 + phase)
            let r0 = max(0, Int(y0 * Double(rows)))
            let r1 = min(rows - 1, Int(y1 * Double(rows)))
            guard r1 >= r0 else { continue }
            let sseed = seed &+ UInt64(si) &* 977 &+ 601

            for r in r0...r1 {
                let y = (Double(r) + 0.5) / Double(rows)
                let t = (y - y0) / max(1e-6, y1 - y0)
                let cx = Self.shaftX(x0, slope, t)
                let half = w0 + (w1 - w0) * t
                let fade = smoothstep(0.0, 0.12, t) * (1 - smoothstep(0.86, 1.06, t))
                let peak = strength * breath * fade * 0.95
                if peak < 0.03 { continue }
                let c0 = max(0, Int((cx - half) / cw))
                let c1 = min(cols - 1, Int((cx + half) / cw))
                guard c1 >= c0 else { continue }
                var prevGlyph: UInt8 = 0
                var run = 0
                for c in c0...c1 {
                    let x = (Double(c) + 0.5) * cw
                    let ac = (x - cx) / half
                    let prof = max(0, 1 - ac * ac)
                    if prof < 0.18 { run = 0; prevGlyph = 0; continue }
                    let n = hash2(c, r, sseed)
                    if n > min(1.0, peak * (0.55 + 0.70 * prof)) { run = 0; prevGlyph = 0; continue }
                    let pk = hash2(c, r &+ 19, sseed &+ 5)
                    var glyph: UInt8 = pk > 0.82 ? gs.tick : (pk > 0.44 ? gs.apos : gs.dot)
                    if glyph == prevGlyph && run >= 2 {
                        glyph = glyph == gs.dot ? gs.apos : gs.dot
                        run = 1
                    } else {
                        run = glyph == prevGlyph ? run + 1 : 1
                    }
                    let ink = prof > 0.50
                        ? Self.amber.mix(Self.mist, Float(0.38 + 0.34 * prof))
                        : Self.amber.mix(Self.fogInk, 0.28)
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink,
                               density: Float(0.10 + 0.16 * prof * strength * breath))
                    prevGlyph = glyph
                }
            }

            // One clean pale strand down the beam core gives it its slant.
            for r in r0...r1 {
                let y = (Double(r) + 0.5) / Double(rows)
                let t = (y - y0) / max(1e-6, y1 - y0)
                let cx = Self.shaftX(x0, slope, t)
                let fade = smoothstep(0.02, 0.12, t) * (1 - smoothstep(0.74, 1.02, t))
                let k = fade * breath * strength
                if k < 0.15 { continue }
                canvas.plot(cx, y, glyph: gs.backslash, ink: Self.amber.mix(Self.mist, 0.55),
                            density: Float(0.09 + 0.09 * k))
            }

            // drifting dust motes
            var rng = Rand(seed: seed &+ UInt64(si) &* 131 &+ 37)
            for _ in 0..<18 {
                let start = rng.unit()
                let rate = rng.range(0.012, 0.030)
                let side = rng.range(-0.9, 0.9)
                let wob = rng.range(0, 6.28)
                let tt = (start + time * rate).truncatingRemainder(dividingBy: 1.0)
                let y = y0 + (y1 - y0) * tt
                let cx = Self.shaftX(x0, slope, tt)
                let half = w0 + (w1 - w0) * tt
                let x = cx + side * half * (0.55 + 0.35 * sin(time * 0.2 + wob))
                let vis = smoothstep(0.02, 0.24, tt) * (1 - smoothstep(0.78, 1.0, tt))
                if vis < 0.04 { continue }
                canvas.plot(x, y, glyph: gs.apos, ink: Self.amber.mix(Self.mist, 0.40),
                            density: Float(0.20 * vis * strength))
            }
        }
    }

    /// Where each beam meets the floor: a shallow ellipse of warm stipple.
    private func drawLightPools(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        for (si, sh) in Self.shaftPlans.enumerated() {
            let (xf, slope, _, w1, _, _, phase, strength) = sh
            let x0 = xf * w
            let breath = 0.72 + 0.28 * sin(time * 0.105 + phase)
            let cx = Self.shaftX(x0, slope, 1.0)
            let rx = w1 * 1.30
            let py = surfaceY(cx) - 0.016
            let ry = 0.024
            let pseed = seed &+ UInt64(si) &* 379 &+ 9001
            let r0 = max(0, Int((py - ry) * Double(rows)))
            let r1 = min(rows - 1, Int((py + ry * 0.55) * Double(rows)))
            let c0 = max(0, Int((cx - rx) / cw))
            let c1 = min(cols - 1, Int((cx + rx) / cw))
            guard r1 >= r0, c1 >= c0 else { continue }
            for r in r0...r1 {
                let y = (Double(r) + 0.5) / Double(rows)
                let dy = (y - py) / ry
                for c in c0...c1 {
                    let x = (Double(c) + 0.5) * cw
                    let dx = (x - cx) / rx
                    let d2 = dx * dx + dy * dy
                    if d2 > 1 { continue }
                    let a = (1 - d2) * (1 - d2) * strength * breath
                    let roll = hash2(c, r, pseed)
                    if roll > a * 0.62 { continue }
                    let pick = hash2(c >> 1, r >> 1, pseed &+ 3)
                    let glyph: UInt8 = pick > 0.80 ? gs.comma : (pick > 0.34 ? gs.apos : gs.dot)
                    let ink = Self.amber.mix(Self.mist, Float(0.22 + 0.34 * a))
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink,
                               density: Float(0.05 + 0.15 * a))
                }
            }
        }
    }

    // MARK: - Trunks

    private func drawFarTrunks(canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        // Only a few, hugging the framed sides. A far trunk anywhere in the
        // middle turns the plate into a fence.
        let slots: [Double] = [0.028, 0.104, 0.900, 0.966]
        var rng = Rand(seed: seed &+ 3)
        for (i, s) in slots.enumerated() {
            let x = s * w + rng.range(-0.008, 0.008)
            let fade = rng.range(0.34, 0.62)
            let plan = TrunkPlan(
                x: x,
                width: rng.range(0.007, 0.013),
                lean: rng.range(-0.030, 0.030),
                bend: rng.range(0.002, 0.009),
                baseY: 0.880 + rng.range(-0.012, 0.012),
                moss: 0,
                swell: rng.range(0, 6.28),
                id: seed &+ UInt64(i) &* 7 &+ 1
            )
            trunk(plan, plane: 0, fade: fade, canvas: &canvas, gs: gs)
        }
    }

    private func drawMidPlane(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        // Two thin ones on the left, one on the right: enough to give the
        // framing some depth, none of them inside the clearing.
        let slots: [(Double, Double, Double)] = [
            (0.074, 0.034, 0.55),
            (0.152, 0.025, 0.30),
            (0.898, 0.029, 0.40),
        ]
        var rng = Rand(seed: seed &+ 41)
        let owlX = w - 0.246
        for (i, s) in slots.enumerated() {
            let x = s.0 * w + rng.range(-0.010, 0.010)
            if abs(x - owlX) < 0.075 { continue }
            let plan = TrunkPlan(
                x: x,
                width: s.1,
                lean: rng.range(-0.030, 0.030),
                bend: rng.range(0.004, 0.012),
                baseY: 0.880,
                moss: s.2 * 0.5,
                swell: rng.range(0, 6.28),
                id: seed &+ UInt64(i) &* 53 &+ 211
            )
            trunk(plan, plane: 1, canvas: &canvas, gs: gs)
            twigs(plan, canvas: &canvas, gs: gs)
        }
    }

    /// Short stubs off a middle-plane trunk, to break the vertical rhythm.
    private func twigs(_ p: TrunkPlan, canvas: inout GlyphCanvas, gs: InkGlyphs) {
        var rng = Rand(seed: p.id &+ 91)
        for _ in 0..<3 {
            let y = rng.range(0.13, 0.66)
            let t = min(1.0, y / p.baseY)
            let cx = p.x + p.lean * (1 - t) * (1 - t) + p.bend * sin(t * 2.4 + p.swell)
            let dir: Double = rng.unit() > 0.5 ? 1 : -1
            let len = rng.range(0.024, 0.044)
            let a = SIMD2(cx + dir * p.width * 0.30, y)
            let b = SIMD2(a.x + dir * len, y - rng.range(0.004, 0.026))
            let mid = SIMD2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5 - 0.010)
            stroke(points: [a, mid, b], ink: Self.barkDark.mix(Self.bark, 0.34),
                   density: 0.30, canvas: &canvas, gs: gs)
        }
    }

    private func drawNearPlane(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        let left = TrunkPlan(
            x: 0.004, width: 0.170, lean: 0.032, bend: 0.012,
            baseY: 0.880, moss: 1.0, swell: 1.1, id: seed &+ 701
        )
        trunk(left, plane: 2, canvas: &canvas, gs: gs)
        roots(left, canvas: &canvas, gs: gs)

        let right = TrunkPlan(
            x: w - 0.008, width: 0.205, lean: -0.040, bend: 0.014,
            baseY: 0.880, moss: 0.85, swell: 3.4, id: seed &+ 733
        )
        trunk(right, plane: 2, canvas: &canvas, gs: gs)
        roots(right, canvas: &canvas, gs: gs)

        // A bare branch reaching in from the left trunk, with a leaf clump.
        limb(from: SIMD2(0.078, 0.292), to: SIMD2(0.230, 0.326),
             curve: 0.020, thick: 2, canvas: &canvas, gs: gs)
        limb(from: SIMD2(0.190, 0.313), to: SIMD2(0.215, 0.282),
             curve: 0.006, thick: 1, canvas: &canvas, gs: gs)
        leafCluster(
            LeafCluster(x: 0.244, y: 0.334, rx: 0.058, ry: 0.044,
                        sway: 0.008, phase: 0.9, mass: 0.95, id: seed &+ 811),
            time: time, canvas: &canvas, gs: gs, w: w
        )
        limb(from: SIMD2(0.062, 0.560), to: SIMD2(0.128, 0.588),
             curve: 0.012, thick: 1, canvas: &canvas, gs: gs)

        // The owl's perch: out of the right trunk toward the open middle.
        limb(from: SIMD2(w - 0.115, 0.398), to: SIMD2(w - 0.312, 0.438),
             curve: 0.014, thick: 2, canvas: &canvas, gs: gs)
        limb(from: SIMD2(w - 0.115, 0.560), to: SIMD2(w - 0.192, 0.545),
             curve: 0.010, thick: 1, canvas: &canvas, gs: gs)
        leafCluster(
            LeafCluster(x: w - 0.352, y: 0.472, rx: 0.052, ry: 0.050,
                        sway: 0.010, phase: 2.7, mass: 0.9, id: seed &+ 823),
            time: time, canvas: &canvas, gs: gs, w: w
        )
    }

    /// plane: 0 far haze, 1 middle, 2 near.
    private func trunk(_ p: TrunkPlan, plane: Int, fade: Double = 1, canvas: inout GlyphCanvas, gs: InkGlyphs) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        let rEnd = min(rows - 1, Int(p.baseY * Double(rows)))
        guard rEnd > 1 else { return }

        var knots: [(Double, Double, Double)] = []
        if plane == 2 {
            var rng = Rand(seed: p.id &+ 13)
            for _ in 0..<3 {
                knots.append((rng.range(0.12, 0.60), rng.range(-0.5, 0.5), rng.range(0.015, 0.026)))
            }
        }

        for r in 0...rEnd {
            let y = (Double(r) + 0.5) / Double(rows)
            let t = min(1.0, y / p.baseY)
            let cx = p.x + p.lean * (1 - t) * (1 - t) + p.bend * sin(t * 2.4 + p.swell)
            var half = p.width * 0.5 * (0.78 + 0.22 * t)
            if plane == 2 {
                let flare = max(0, (t - 0.90) / 0.10)
                half *= 1 + 0.25 * flare * flare
            }
            let c0 = max(0, Int((cx - half) / cw))
            let c1 = min(cols - 1, Int((cx + half) / cw))
            guard c1 >= c0 else { continue }
            let safeHalf = max(half, 1e-6)

            switch plane {
            case 0:
                // Barely above the background: these only hint at depth.
                let grain = hash2(r >> 1, Int(p.x * 97), p.id)
                let glyph: UInt8 = grain > 0.90 ? gs.ell : gs.pipe
                let fog = fogProfile(y)
                var ink = Self.bgMid.mix(Self.fogInk, Float(0.06 + 0.10 * fade))
                ink = ink.mix(Self.fogInk.scaled(0.55), Float(0.55 * fog))
                let density = Float((0.05 + 0.05 * fade) * (1 - 0.5 * fog))
                for c in c0...c1 {
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: density)
                }

            case 1:
                let haze = smoothstep(0.55, 0.06, y)
                let fog = fogProfile(y)
                for c in c0...c1 {
                    let x = (Double(c) + 0.5) * cw
                    let u = (x - cx) / safeHalf
                    let grain = hash2(c, r >> 2, p.id)
                    var glyph: UInt8 = grain > 0.84 ? gs.ell : (grain > 0.70 ? gs.capI : gs.pipe)
                    if u < -0.82 { glyph = gs.lParen } else if u > 0.82 { glyph = gs.rParen }
                    let lit = max(0, 1 - abs(u + 0.35) * 1.6)
                    var ink = Self.barkDark.mix(Self.bark, Float(0.26 + 0.55 * lit))
                    ink = ink.mix(Self.fogInk, Float(0.32 * haze))
                    var density = Float((0.20 + 0.14 * lit) * (1 - 0.30 * haze))
                    // pushed back: half way to the background, then dissolved
                    // into every fog bank it passes behind
                    ink = ink.mix(Self.bgMid, 0.50).mix(Self.fogInk, Float(0.80 * fog))
                    density *= Float(1 - 0.55 * fog)
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: density)
                }

            default:
                let haze = smoothstep(0.40, 0.04, y)
                for c in c0...c1 {
                    let x = (Double(c) + 0.5) * cw
                    let u = (x - cx) / safeHalf
                    let grain = hash2(c, r >> 1, p.id)
                    var glyph: UInt8 = gs.pipe
                    if grain > 0.88 { glyph = gs.ell }
                    else if grain > 0.76 { glyph = gs.capI }
                    else if grain > 0.64 { glyph = gs.bang }
                    if u < -0.84 { glyph = gs.lParen } else if u > 0.84 { glyph = gs.rParen }

                    let lit = max(0, 1 - abs(u + 0.34) * 1.5)
                    var ink = Self.barkDark.mix(Self.bark, Float(0.20 + 0.80 * lit))
                    if u < -0.68 {
                        ink = Self.lichen.mix(Self.sage, 0.65).scaled(Float(0.48 + 0.42 * lit))
                    }
                    var density = Float(0.36 + 0.22 * lit)
                    ink = ink.mix(Self.fogInk.scaled(0.5), Float(0.55 * haze))
                    density *= Float(1 - 0.30 * haze)

                    let mossN = hash2(c >> 1, (r * 3) / 4, p.id &+ 91)
                    if mossN > 0.88 - p.moss * 0.12 && abs(u) < 0.82 && y > 0.34 {
                        ink = Self.sage.mix(Self.lichen, Float(0.18 + 0.42 * hash2(c, r, p.id &+ 7)))
                        glyph = hash2(c, r, p.id &+ 3) > 0.48 ? gs.comma : gs.dot
                        density = 0.28
                    }

                    for k in knots {
                        let dx = x - (cx + k.1 * safeHalf)
                        let dy = y - k.0
                        if dx * dx + dy * dy * 0.32 < k.2 * k.2 {
                            ink = Self.barkDark.scaled(0.50)
                            glyph = u < k.1 ? gs.lParen : gs.rParen
                            density = 0.38
                            break
                        }
                    }
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: density)
                }
            }
        }
    }

    private func roots(_ p: TrunkPlan, canvas: inout GlyphCanvas, gs: InkGlyphs) {
        var rng = Rand(seed: p.id &+ 57)
        for i in 0..<5 {
            let dir = Double(i) / 4.0 * 2 - 1
            let reach = p.width * rng.range(0.55, 1.05)
            let end = SIMD2(p.x + dir * reach, p.baseY + rng.range(0.030, 0.085))
            let mid = SIMD2(p.x + dir * reach * 0.35, p.baseY + rng.range(0.006, 0.020))
            stroke(points: [SIMD2(p.x + dir * p.width * 0.25, p.baseY - 0.004), mid, end],
                   ink: Self.barkDark.mix(Self.bark, 0.32), density: 0.30,
                   canvas: &canvas, gs: gs)
        }
    }

    private func limb(from a: SIMD2<Double>, to b: SIMD2<Double>, curve: Double, thick: Int,
                      canvas: inout GlyphCanvas, gs: InkGlyphs) {
        let mid = SIMD2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5 - curve)
        stroke(points: [a, mid, b], ink: Self.barkDark.mix(Self.bark, 0.55),
               density: 0.55, canvas: &canvas, gs: gs)
        if thick > 1 {
            let d = canvas.cellH
            stroke(points: [SIMD2(a.x, a.y + d), SIMD2(mid.x, mid.y + d), SIMD2(b.x, b.y + d)],
                   ink: Self.barkDark.mix(Self.bark, 0.25), density: 0.46, canvas: &canvas, gs: gs)
        }
    }

    private func stroke(points: [SIMD2<Double>], ink: Ink, density: Float,
                        canvas: inout GlyphCanvas, gs: InkGlyphs) {
        guard points.count >= 2 else { return }
        let cw = canvas.cellW
        let ch = canvas.cellH
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            let x0 = a.x / cw, y0 = a.y / ch
            let x1 = b.x / cw, y1 = b.y / ch
            let dx = x1 - x0, dy = y1 - y0
            let len = max(abs(dx), abs(dy))
            guard len > 0.25 else { continue }
            let glyph = Self.directionGlyph(gs, dx, dy)
            let n = max(1, Int((len * 2).rounded(.up)))
            for s in 0...n {
                let t = Double(s) / Double(n)
                canvas.put(x: Int((x0 + dx * t).rounded()), y: Int((y0 + dy * t).rounded()),
                           glyph: glyph, ink: ink, density: density)
            }
        }
    }

    // MARK: - Canopy

    private func drawCanopy(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let id = seed &+ 211

        // The mass hanging off the top edge: lit along its ragged underside
        // and dark where it is deep, so the silhouette reads against the sky.
        // Over the clearing the edge climbs away, thinning to a fringe so the
        // pale sky gap shows through and the beams start there.
        for c in 0..<cols {
            let x = (Double(c) + 0.5) * cw
            let sway = sin(time * 0.26 + x * 1.9) * 0.005
            let open = clearing(x, w)
            let base = 0.046
                + 0.028 * sin(x * 3.1 + 0.7)
                + 0.016 * sin(x * 7.3 + 2.1)
                + sway
                + (hash2(c, 3, id) - 0.5) * 0.014
                - 0.040 * open
            let rEdge = max(0, Int(base * Double(rows)))
            for r in 0...rEdge {
                let y = (Double(r) + 0.5) / Double(rows)
                if inSkyGap(x, y, w) { continue }
                let edgeDist = (base - y) / 0.16
                let rim = max(0.0, 1 - edgeDist)
                let pk = hash2(c >> 2, r >> 1, id)
                let clump = 0.66 + 0.52 * hash2(c >> 3, r >> 2, id &+ 13)
                let b = min(1.0, rim * clump * (0.55 + 0.60 * pk) * (1 - 0.45 * open))
                var glyph: UInt8
                var ink: Ink
                if b > 0.62 {
                    glyph = pk > 0.45 ? gs.star : gs.amp
                    ink = Self.leafMid.mix(Self.leafLit, Float(min(1, (b - 0.5) * 1.9)))
                    if b > 0.92 && pk > 0.5 { ink = Self.leafTip }
                } else if b > 0.28 {
                    glyph = pk > 0.5 ? gs.percent : gs.hash
                    ink = Self.leafDeep.mix(Self.leafMid, Float((b - 0.28) * 2.6))
                } else {
                    glyph = pk > 0.42 ? gs.hash : gs.eight
                    ink = Self.leafDeep.mix(Self.leafMid, Float(0.18 * b))
                }
                canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: Float(0.22 + 0.46 * b))
            }
        }

        // Clumps hanging below the edge, with clear sky between them. None in
        // the middle: that gap is the way the light gets in.
        var rng = Rand(seed: seed &+ 311)
        let slots: [Double] = [0.050, 0.130, 0.205, 0.285, 0.730, 0.805, 0.885, 0.955]
        for (i, s) in slots.enumerated() {
            let x = s * (w + 0.14) - 0.07 + rng.range(-0.018, 0.018)
            let open = clearing(x, w)
            let ry = rng.range(0.030, 0.058) * (1 - 0.80 * open)
            let cl = LeafCluster(
                x: x,
                y: 0.052 + rng.range(0.0, 0.062) * (1 - 0.85 * open),
                rx: rng.range(0.042, 0.082) * (1 - 0.35 * open),
                ry: max(0.010, ry),
                sway: rng.range(0.006, 0.015),
                phase: rng.range(0, 6.28),
                mass: rng.range(0.85, 1.1),
                id: seed &+ UInt64(i) &* 71 &+ 2003
            )
            leafCluster(cl, time: time, canvas: &canvas, gs: gs, w: w)
        }
    }

    private func leafCluster(_ cl: LeafCluster, time: Double, canvas: inout GlyphCanvas,
                             gs: InkGlyphs, w: Double) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        let ch = canvas.cellH
        let ccx = cl.x / cw
        let ccy = cl.y / ch
        let arx = max(cl.rx / cw, 0.6)
        let ary = max(cl.ry / ch, 0.6)
        let r0 = max(0, Int(ccy - ary - 1.8))
        let r1 = min(rows - 1, Int(ccy + ary + 1.8))
        let c0 = max(0, Int(ccx - arx - 2.2))
        let c1 = min(cols - 1, Int(ccx + arx + 2.2))
        guard r0 <= r1, c0 <= c1 else { return }

        for r in r0...r1 {
            let yy = (Double(r) + 0.5) / Double(rows)
            let dy = (yy - cl.y) / max(cl.ry, 1e-6)
            if abs(dy) > 1.75 { continue }
            let shear = sin(time * 0.28 + cl.phase + dy * 0.8) * cl.sway / cw
            for c in c0...c1 {
                let dx = ((Double(c) + 0.5) - ccx) / arx - shear
                let d2 = dx * dx + dy * dy
                if d2 > 1.45 { continue }
                let n = hash2(c >> 1, r, cl.id)
                if d2 > 1.0 + 0.34 * (n - 0.5) * 2 { continue }
                if inSkyGap((Double(c) + 0.5) * cw, yy, w) { continue }

                // Coarse runs: neighbouring cells share a glyph, so the mass
                // reads as a clump rather than as grain.
                let pk = hash2(c >> 2, r >> 1, cl.id &+ 3)
                let rim = smoothstep(0.55, 1.02, d2)
                let dirLit = 0.5 - 0.5 * dx
                let b = rim * (0.35 + 0.65 * dirLit)
                var glyph: UInt8
                var ink: Ink
                if d2 > 0.68 {
                    glyph = pk > 0.42 ? gs.star : gs.amp
                    ink = Self.leafMid.mix(Self.leafLit, Float(min(1, b * 1.5)))
                    if b > 0.80 && pk > 0.4 { ink = Self.leafTip }
                } else {
                    glyph = pk > 0.70 ? gs.percent : (pk > 0.34 ? gs.hash : gs.eight)
                    ink = Self.leafDeep.mix(Self.leafMid, Float(0.10 + 0.55 * (1 - d2)))
                }
                canvas.put(x: c, y: r, glyph: glyph, ink: ink,
                           density: Float((0.24 + 0.46 * b) * cl.mass))
            }
        }
    }

    private func drawShrubs(canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        var rng = Rand(seed: seed &+ 331)
        for i in 0..<8 {
            let x = (Double(i) + rng.range(0.2, 0.8)) / 8.0 * (w + 0.10) - 0.05
            let y = surfaceY(x)
            let rx = rng.range(0.026, 0.062)
            let ry = rng.range(0.030, 0.070)
            let cw = canvas.cellW
            let ch = canvas.cellH
            let ccx = x / cw
            let ccy = (y - ry * 0.85) / ch
            let arx = rx / cw
            let ary = ry / ch
            let r0 = max(0, Int(ccy - ary - 1))
            let r1 = min(canvas.rows - 1, Int(ccy + ary + 1))
            let c0 = max(0, Int(ccx - arx - 1))
            let c1 = min(canvas.cols - 1, Int(ccx + arx + 1))
            guard r0 <= r1, c0 <= c1 else { continue }
            let id = seed &+ UInt64(i) &* 17 &+ 3001
            for r in r0...r1 {
                let dy = ((Double(r) + 0.5) - ccy) / ary
                for c in c0...c1 {
                    let dx = ((Double(c) + 0.5) - ccx) / arx
                    let d2 = dx * dx + dy * dy
                    let n = hash2(c, r, id)
                    if d2 > 1.0 + 0.40 * (n - 0.5) * 2 { continue }
                    if n > 0.62 { continue }
                    let pk = hash2(c >> 1, r >> 1, id &+ 5)
                    let glyph: UInt8 = pk > 0.66 ? gs.tilde : (pk > 0.34 ? gs.comma : gs.apos)
                    let ink = Self.leafDeep.mix(Self.leafMid, Float(0.60 + 0.40 * (1 - dy)))
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: 0.18)
                }
            }
        }
    }

    // MARK: - Ground

    private func drawGround(canvas: inout GlyphCanvas, gs: InkGlyphs) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        for c in 0..<cols {
            let x = (Double(c) + 0.5) * cw
            let r = Int(surfaceY(x) * Double(rows))
            guard r > 1, r < rows - 1 else { continue }
            let n = hash2(c, 5, seed)
            let glyph: UInt8
            if n > 0.94 { glyph = gs.under }
            else if n > 0.66 { glyph = gs.comma }
            else if n > 0.38 { glyph = gs.dot }
            else { glyph = gs.under }
            let ink = Self.sage.mix(Self.lichen, Float(0.10 + 0.45 * n)).scaled(Float(0.72 + 0.35 * n))
            canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: 0.24)

            let n2 = hash2(c, 9, seed &+ 4)
            if n2 > 0.86 {
                canvas.put(x: c, y: r - 1, glyph: n2 > 0.94 ? gs.apos : gs.tick,
                           ink: Self.sage.scaled(0.90), density: 0.22)
            } else if n2 < 0.07 {
                canvas.put(x: c, y: r - 1, glyph: gs.tick,
                           ink: Self.bark.mix(Self.amber, 0.30), density: 0.18)
            }
            if hash2(c, 11, seed &+ 8) > 0.62 {
                canvas.put(x: c, y: r + 1, glyph: gs.colon, ink: Self.barkDark, density: 0.12)
            }
        }
    }

    // MARK: - Ferns

    private func drawFerns(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        // Two framing ferns at the sides, then a cluster in the clearing.
        // The cluster is the focal point at ground level: the tallest frond
        // sits just left of centre and the shorter ones step away from it.
        let spots: [(Double, Double, Double, Double, Int)] = [
            (0.148, 0.196, -0.22, 0.0, 3),
            (0.412, 0.250, 0.05, 2.1, 4),
            (0.492, 0.158, 0.26, 4.2, 3),
            (0.742, 0.182, -0.18, 4.0, 3),
        ]
        for s in spots {
            let x = s.0 * w
            let y = surfaceY(x) + 0.010
            let h = s.1
            let lean = s.2
            let phase = s.3
            let fronds = s.4
            for f in 0..<fronds {
                // -1 ... 1 across the fan, so odd counts keep a centre frond.
                let k = fronds == 1 ? 0 : Double(f) / Double(fronds - 1) * 2 - 1
                let dir = k * 0.78
                let len = h * (0.72 + 0.28 * (1 - abs(k) * 0.7))
                let steps = max(5, Int(len / canvas.cellH))
                var prevC = Int(x / canvas.cellW)
                var prevR = Int(y / canvas.cellH)
                for st in 1...steps {
                    let t = Double(st) / Double(steps)
                    let sway = sin(time * 0.50 + phase + Double(f) * 0.9) * 0.013 * t * t
                    let px = x + (lean + sin(dir)) * len * pow(t, 1.30) + sway
                    let py = y - cos(dir) * len * t * (1 - 0.05 * t)
                    let pc = Int(px / canvas.cellW)
                    let pr = Int(py / canvas.cellH)
                    if pc == prevC && pr == prevR { continue }
                    let glyph = Self.directionGlyph(gs, Double(pc - prevC), Double(pr - prevR))
                    let stemInk = Self.sage.mix(Self.lichen, Float(0.26 + 0.40 * t))
                    canvas.put(x: pc, y: pr, glyph: glyph, ink: stemInk,
                               density: Float(0.28 + 0.14 * t))
                    // Pinnae: sparse leaf pairs, upright low on the frond and
                    // drooping near the tip. Every third step only, so the
                    // frond stays an arc instead of turning into scribble.
                    if st % 3 == 1 && t > 0.22 && t < 0.88 {
                        let leafInk = Self.sage.mix(Self.lichen, Float(0.34 + 0.50 * t))
                        if t < 0.58 {
                            canvas.put(x: pc - 1, y: pr - 1, glyph: gs.slash, ink: leafInk, density: 0.24)
                            canvas.put(x: pc + 1, y: pr - 1, glyph: gs.backslash, ink: leafInk, density: 0.24)
                        } else {
                            canvas.put(x: pc - 1, y: pr, glyph: gs.comma, ink: leafInk, density: 0.22)
                            canvas.put(x: pc + 1, y: pr, glyph: gs.comma, ink: leafInk, density: 0.22)
                        }
                    }
                    if st == steps {
                        canvas.put(x: pc, y: pr, glyph: gs.apos,
                                   ink: Self.lichen.scaled(0.88), density: 0.34)
                    }
                    prevC = pc
                    prevR = pr
                }
            }
        }
    }

    // MARK: - Mushrooms

    private func drawMushrooms(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        // The bright cluster sits in the clearing, just right of the ferns, so
        // the centre of the frame has something to land on. A dimmer one on
        // the left keeps the composition from being lopsided.
        let clusters: [(Double, Double, Double)] = [
            (0.348, 0.0, 0.72),
            (0.566, 2.9, 1.0),
        ]
        for cl in clusters {
            let x = cl.0 * w
            let glow = cl.2
            let baseRow = Int(surfaceY(x) * Double(canvas.rows)) + 1
            let cc = Int(x / canvas.cellW)
            let specs: [(Int, Int, Int)] = [(0, 5, 4), (-5, 3, 3), (5, 3, 3), (8, 2, 2)]
            for (si, spec) in specs.enumerated() {
                let pulse = (0.84 + 0.16 * sin(time * 0.42 + cl.1 + Double(si) * 1.9)) * glow
                let c = cc + spec.0
                let halfW = spec.1 / 2
                let top = baseRow - spec.2
                for k in 1..<max(2, spec.2) {
                    canvas.put(x: c, y: baseRow - k, glyph: gs.pipe,
                               ink: Self.lichen.mix(Self.sage, 0.55).scaled(0.80), density: 0.24)
                }
                for dw in -halfW...halfW {
                    let edge = dw == -halfW || dw == halfW
                    let glyph: UInt8 = dw == -halfW ? gs.lParen : (dw == halfW ? gs.rParen : gs.dash)
                    let ink = Self.amber.mix(Self.lichen, edge ? 0.35 : 0.0)
                    canvas.put(x: c + dw, y: top + 1, glyph: glyph, ink: ink,
                               density: Float((edge ? 0.55 : 0.90) * pulse))
                }
                canvas.put(x: c, y: top, glyph: gs.tilde,
                           ink: Self.amber.mix(Self.mist, 0.45), density: Float(0.50 * pulse))
                canvas.put(x: c - halfW - 1, y: top + 1, glyph: gs.dot,
                           ink: Self.amber.scaled(0.55), density: Float(0.14 * glow))
                canvas.put(x: c + halfW + 1, y: top + 1, glyph: gs.dot,
                           ink: Self.amber.scaled(0.55), density: Float(0.14 * glow))
                canvas.put(x: c, y: top - 1, glyph: gs.dot,
                           ink: Self.amber.scaled(0.45), density: Float(0.11 * glow))
            }
        }
    }

    // MARK: - Mycelium

    private func drawMycelium(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        var rng = Rand(seed: seed &+ 401)
        let anchors: [Double] = [0.06, 0.23, 0.41, 0.60, 0.78, 0.94]
        for (i, a) in anchors.enumerated() {
            let x = a * w + rng.range(-0.015, 0.015)
            let top = surfaceY(x) + 0.016
            let phase = Double(i) * 1.7 + rng.range(0, 0.9)
            let seedi = seed &+ UInt64(i) &* 131 &+ 4001
            // a short fork just under the surface
            for d in 0..<2 {
                let spread = Double(d) / 1.0 * 2 - 1
                let start = SIMD2(x + spread * 0.010, top)
                let end = SIMD2(x + spread * rng.range(0.026, 0.050), top + rng.range(0.028, 0.062))
                mycel(start, end, bend: rng.range(-0.010, 0.010),
                      phase: phase + Double(d) * 0.40, time: time,
                      seedi: seedi, canvas: &canvas, gs: gs)
            }
            // a runner that wanders along the band
            var prev = SIMD2(x + (i % 2 == 0 ? -0.005 : 0.005), top + 0.016)
            let dir: Double = i % 2 == 0 ? 1 : -1
            for s in 0..<2 {
                let nx = prev.x + dir * rng.range(0.045, 0.095)
                let ny = min(0.988, max(top - 0.004, prev.y + rng.range(-0.008, 0.024)))
                mycel(prev, SIMD2(nx, ny), bend: rng.range(-0.012, 0.012),
                      phase: phase + 0.5 + Double(s) * 0.30, time: time,
                      seedi: seedi &+ UInt64(s) &* 17, canvas: &canvas, gs: gs)
                prev = SIMD2(nx, ny)
            }
        }
    }

    /// One hypha: a slightly bowed stroke whose amber signal travels from a to b
    /// and fades in and out at the ends.
    private func mycel(_ a: SIMD2<Double>, _ b: SIMD2<Double>, bend: Double,
                       phase: Double, time: Double, seedi: UInt64,
                       canvas: inout GlyphCanvas, gs: InkGlyphs) {
        let cw = canvas.cellW
        let ch = canvas.cellH
        let mid = SIMD2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5 + bend)
        let pts = [a, mid, b]
        let pulsePos = (time * 0.050 + phase).truncatingRemainder(dividingBy: 1.0)
        let gate = smoothstep(0.02, 0.18, pulsePos) * (1 - smoothstep(0.70, 0.95, pulsePos))
        for seg in 0..<2 {
            let p0 = pts[seg], p1 = pts[seg + 1]
            let x0 = p0.x / cw, y0 = p0.y / ch
            let x1 = p1.x / cw, y1 = p1.y / ch
            let dx = x1 - x0, dy = y1 - y0
            let len = max(abs(dx), abs(dy))
            guard len > 0.2 else { continue }
            let glyph = Self.directionGlyph(gs, dx, dy)
            let n = max(1, Int((len * 2).rounded(.up)))
            for k in 0...n {
                let tt = (Double(seg) + Double(k) / Double(n)) * 0.5
                let px = x0 + dx * (Double(k) / Double(n))
                let py = y0 + dy * (Double(k) / Double(n))
                let dist = abs(tt - pulsePos * 0.80)
                let pulse = pow(max(0, 1 - dist * 4.0), 3) * gate
                let cc = Int(px.rounded())
                let rr = Int(py.rounded())
                let ink = Self.amber.scaled(Float(0.42 + 0.58 * pulse))
                let g: UInt8 = pulse > 0.86 ? gs.star : glyph
                canvas.put(x: cc, y: rr, glyph: g,
                           ink: pulse > 0.86 ? Self.amber.mix(Self.lichen, 0.25) : ink,
                           density: Float(0.14 + 0.82 * pulse))
                if pulse > 0.05 {
                    canvas.put(x: cc - 1, y: rr, glyph: glyph, ink: ink.scaled(0.72),
                               density: Float(0.10 + 0.34 * pulse))
                    canvas.put(x: cc + 1, y: rr, glyph: glyph, ink: ink.scaled(0.72),
                               density: Float(0.10 + 0.34 * pulse))
                }
                if pulse < 0.05 && hash2(cc, rr, seedi) > 0.55 {
                    canvas.put(x: cc, y: rr + (hash2(rr, cc, seedi) > 0.5 ? 1 : 0),
                               glyph: gs.dot, ink: Self.amber.scaled(0.35), density: 0.10)
                }
            }
        }
    }

    // MARK: - Fog

    private func drawFog(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs) {
        let rows = canvas.rows
        let cols = canvas.cols
        let cw = canvas.cellW
        // The troughs match fogProfile's banks, so the trunks fade exactly
        // where the banks thicken.
        let speeds: [Double] = [0.0115, -0.0082, 0.0150]
        for (bi, band) in Self.fogBands.enumerated() {
            let (y0, thick) = band
            let speed = speeds[bi]
            let r0 = max(0, Int((y0 - thick * 2.2) * Double(rows)))
            let r1 = min(rows - 1, Int((y0 + thick * 2.2) * Double(rows)))
            guard r1 >= r0 else { continue }
            let drift = time * speed
            let bseed = seed &+ UInt64(bi) &* 131 &+ 17
            for r in r0...r1 {
                let y = (Double(r) + 0.5) / Double(rows)
                let fy = (y - y0) / thick
                let prof = exp(-fy * fy)
                if prof < 0.12 { continue }
                var prevGlyph: UInt8 = 0
                var run = 0
                for c in 0..<cols {
                    let x = (Double(c) + 0.5) * cw
                    // Two octaves of drifting value noise; the soft shoulder
                    // turns the field into patches instead of a solid bank.
                    let n1 = blob((x - drift) * 3.4, (y + drift * 0.30) * 17.0, bseed)
                    let n2 = blob((x - drift * 1.7) * 8.5, (y + drift * 0.18) * 44.0, bseed &+ 7)
                    let a = smoothstep(0.32, 0.72, 0.62 * n1 + 0.38 * n2) * prof
                    if a < 0.03 { run = 0; prevGlyph = 0; continue }
                    // Stipple: every cell rolls its own dice, so the prints
                    // never join into a run.
                    let roll = hash2(c, r, bseed &+ 5)
                    if roll > a * 0.85 { run = 0; prevGlyph = 0; continue }
                    let pick = hash2(c, r &+ 37, bseed &+ 11)
                    var glyph: UInt8 = pick > 0.88 ? gs.comma : (pick > 0.44 ? gs.apos : gs.dot)
                    if glyph == prevGlyph && run >= 2 {
                        // Never print three of the same mark in a row: a short
                        // run of dots is a ledge, not a wisp.
                        glyph = glyph == gs.dot ? gs.apos : gs.dot
                        run = 1
                    } else {
                        run = glyph == prevGlyph ? run + 1 : 1
                    }
                    let ink = Self.fogInk.scaled(0.55).mix(Self.mist.scaled(0.90), Float(0.12 + 0.38 * a))
                    canvas.put(x: c, y: r, glyph: glyph, ink: ink,
                               density: Float(0.07 + 0.16 * a))
                    prevGlyph = glyph
                }
            }
        }
    }

    // MARK: - Owl

    /// A small perched owl. Two big round eyes, a slow blink, an occasional
    /// head turn. Drawn cell by cell because at this size the eyes carry it.
    private func drawOwl(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        let cw = canvas.cellW
        let ch = canvas.cellH
        let oc = Int((w - 0.246) / cw)
        let or = Int((0.4335) / ch)

        let cycle = 52.0
        let tp = ((time + 3.0).truncatingRemainder(dividingBy: cycle) - cycle * 0.5) / cycle
        let turn = pow(sin(tp * 2 * .pi), 3) * 1.0
        let hshift = Int(turn.rounded())

        let blinkCycle = 12.0
        let bp = (time + Double(seed % 5) * 1.3).truncatingRemainder(dividingBy: blinkCycle)
        let closed = bp < 0.15

        let rows = canvas.rows
        let mask: [String] = [
            "  ^%%%^  ",
            " (#%%%#) ",
            "(@@)v(@@)",
            " ##%%%## ",
            " (&%%%&) ",
            "  #%%%#  ",
            "  '   '  ",
        ]
        let maskTop = or - 6
        for (my, line) in mask.enumerated() {
            let r = maskTop + my
            if r < 0 || r >= rows { continue }
            let shift = my <= 2 ? hshift : 0
            var mx = 0
            for ch2 in line {
                let c = oc + mx + shift
                mx += 1
                guard ch2 != " " else { continue }
                let glyph: UInt8
                let ink: Ink
                var density: Float = 0.62
                switch ch2 {
                case "^":
                    glyph = gs.caret; ink = Self.owlMid
                case "(":
                    glyph = gs.lParen; ink = Self.owlLit; density = 0.70
                case ")":
                    glyph = gs.rParen; ink = Self.owlMid.scaled(0.8)
                case "@":
                    if closed {
                        glyph = gs.dash; ink = Self.owlMid.scaled(0.7); density = 0.45
                    } else {
                        glyph = gs.atSign; ink = Self.mist; density = 1.0
                    }
                case "v":
                    glyph = gs.vee; ink = Self.amber; density = 0.80
                case "&":
                    glyph = gs.amp; ink = Self.owlLit
                case "%":
                    glyph = gs.percent; ink = Self.owlDeep.mix(Self.owlMid, 0.80)
                case "#":
                    glyph = gs.hash; ink = Self.owlDeep.mix(Self.owlMid, 0.48)
                case "'":
                    glyph = gs.apos; ink = Self.amber.scaled(0.7); density = 0.55
                default:
                    glyph = gs.glyph(ch2); ink = Self.owlMid
                }
                canvas.put(x: c, y: r, glyph: glyph, ink: ink, density: density)
            }
        }
    }

    // MARK: - Fireflies

    private func drawFireflies(time: Double, canvas: inout GlyphCanvas, gs: InkGlyphs, w: Double) {
        var rng = Rand(seed: seed &+ 601)
        for _ in 0..<7 {
            let bx = rng.range(0.08, max(0.10, w - 0.08))
            let by = rng.range(0.620, 0.840)
            let phase = rng.range(0, 6.28)
            let speed = rng.range(0.26, 0.48)
            let on = pow(max(0, sin(time * speed + phase)), 5)
            if on < 0.02 { continue }
            let x = bx + sin(time * 0.075 + phase) * 0.026
            let y = by + cos(time * 0.055 + phase * 1.7) * 0.018
            let inside = min(1, (surfaceY(x) - 0.045 - y) * 26)
            if inside <= 0 { continue }
            canvas.plot(x, y, glyph: gs.star, ink: Self.amber.mix(Self.lichen, 0.25),
                        density: Float(0.20 + 0.80 * on * inside))
            if on > 0.30 {
                canvas.plot(x - canvas.cellW, y, glyph: gs.apos,
                            ink: Self.amber.scaled(0.55), density: Float(0.10 * on))
            }
        }
    }
}
