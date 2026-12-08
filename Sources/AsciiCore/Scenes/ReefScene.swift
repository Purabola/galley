import Foundation

/// Deep water at 04:12. One big clownfish crosses slowly over a coral shelf,
/// a loose school drifts behind it, and the reef breathes in the bottom fifth.
public struct ReefScene: Plate {
    public static let id = "reef"
    public static let title = "Reef"
    public static let subtitle = "04:12 · 18 m"

    public let seed: UInt64

    public init(seed: UInt64 = 0x5EED_0412) {
        self.seed = seed
    }

    public var background: Backdrop {
        Backdrop(
            top: Ink(0x0B1A27),
            bottom: Ink(0x010306),
            light: Ink(r: 0.012, g: 0.026, b: 0.040),
            glowInk: Ink(0xD97A34),
            lightCenter: SIMD2(0.46, 0.08),
            lightRadius: 1.2,
            vignette: 0.72
        )
    }

    public var glowStrength: Float { 0.15 }

    // MARK: - Palette

    /// Water colour that depth fog pulls things towards.
    private static let water = Ink(0x0E2A38)
    private static let waterDeep = Ink(0x081C27)
    private static let beamInk = Ink(0x4E7F94)
    private static let snowInk = Ink(0x9BB6BE)

    // hero fish
    private static let orangeLit = Ink(0xF5A04E)
    private static let orange = Ink(0xE8762A)
    private static let orangeMid = Ink(0xC9561C)
    private static let orangeDeep = Ink(0x8E3A12)
    private static let orangeDark = Ink(0x5C240B)
    private static let band = Ink(0xEDEDE6)
    private static let bandShade = Ink(0x9FA29B)
    private static let bandEdge = Ink(0x17130F)
    private static let finInk = Ink(0xD0611F)
    private static let finDark = Ink(0x8A3410)
    private static let finEdge = Ink(0x6E2A0C)
    private static let pupil = Ink(0x090807)
    private static let eyeRing = Ink(0x2A1509)
    private static let eyeSpark = Ink(0xFFF6E8)

    // school
    private static let schoolYellow = Ink(0xE8B84E)
    private static let schoolTeal = Ink(0x4FA8A0)
    private static let schoolBlue = Ink(0x5D86C4)

    // reef
    private static let coralPink = Ink(0xC4708E)
    private static let coralRose = Ink(0xA85A72)
    private static let coralMauve = Ink(0x7E5A92)
    private static let coralViolet = Ink(0x5E4A82)
    private static let coralGreen = Ink(0x7FA87E)
    private static let coralSea = Ink(0x4E7A6E)
    private static let coralDim = Ink(0x2C3448)
    private static let bedInk = Ink(0x0A1118)
    private static let tentacleInk = Ink(0xB98AA8)
    private static let tentacleTip = Ink(0xE0BFC8)

    /// Character ladder, sparse to heavy. Glyphs are chosen through this rather
    /// than the raw ramp so the shading reads as an engraving, not as type noise.
    private static let ladder: [Character] = [
        " ", ".", ",", "'", ":", ";", "~", "-", "+", "x", "v", "z", "n",
        "u", "c", "X", "Y", "M", "W", "8", "%", "&", "#", "@",
    ]

    // MARK: - Draw

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        var glyphs = [UInt8](repeating: 0, count: Self.ladder.count)
        for (i, ch) in Self.ladder.enumerated() {
            glyphs[i] = canvas.glyphIndex(of: ch)
        }

        drawShafts(time: time, canvas: &canvas, glyphs: glyphs)
        drawSnow(time: time, canvas: &canvas, glyphs: glyphs)
        drawBackReef(time: time, canvas: &canvas, glyphs: glyphs)
        drawSchool(time: time, canvas: &canvas, glyphs: glyphs)
        drawHeroFish(time: time, canvas: &canvas, glyphs: glyphs)
        drawFrontReef(time: time, canvas: &canvas, glyphs: glyphs)
        drawBubbles(time: time, canvas: &canvas, glyphs: glyphs)
    }

    @inline(__always)
    private func level(_ d: Double, _ glyphs: [UInt8]) -> UInt8 {
        let n = glyphs.count - 1
        var i = Int(d * Double(n) + 0.5)
        if i < 1 { i = 1 }
        if i > n { i = n }
        return glyphs[i]
    }

    /// Hard tone bands, no dither: clean engraved plateaus.
    @inline(__always)
    private func banded(_ d: Double, _ step: Double) -> Double {
        let q = (d / step).rounded(.down)
        return max(step * 0.55, q * step)
    }

    private func put(_ canvas: inout GlyphCanvas, _ c: Int, _ r: Int, _ d: Double, _ ink: Ink, _ glyphs: [UInt8]) {
        guard d > 0.02 else { return }
        canvas.put(x: c, y: r, glyph: level(d, glyphs), ink: ink, density: Float(max(0.05, min(1, d))))
    }

    // MARK: - Hero fish

    private func drawHeroFish(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect
        guard cols >= 30, rows >= 16 else { return }

        let cellAspect = aspect / Double(cols) * Double(rows)

        // One crossing every half period; the fish slows and turns at the edges.
        let period = 96.0
        let ang = 2 * Double.pi * time / period
        let worldX = 0.5 * aspect + 0.265 * aspect * sin(ang)
        let facing = tanh(cos(ang) * 5.5)          // quick, smooth mirror at the turn
        let turn = 1 - abs(facing)                 // 0 cruising, 1 mid-turn
        let bulge = 1.0 + 0.26 * turn

        let bob = 0.020 * sin(time * 0.31) + 0.007 * sin(time * 0.77 + 1.3)
        let drift = 0.010 * sin(time * 0.19 + 0.6)
        let cx = worldX / aspect * Double(cols)
        let cy = (0.470 + bob + drift) * Double(rows)

        let totalW = 0.42 * Double(cols)           // cells, nose to tail tip
        let a = totalW / 2.30                      // half body length, cells
        var b = totalW * cellAspect / 4.10         // half body height, cells
        // keep the body from filling very wide frames
        let bMax = 0.155 * Double(rows)
        if b > bMax { b = bMax }
        guard a > 3.0, b > 1.1 else { return }

        let c0 = max(0, Int(cx - 1.37 * a))
        let c1 = min(cols - 1, Int(cx + 1.07 * a) + 1)
        let r0 = max(0, Int(cy - 1.55 * b * bulge))
        let r1 = min(rows - 1, Int(cy + 1.40 * b * bulge) + 1)
        guard c0 <= c1, r0 <= r1 else { return }

        let wPhase = time * 1.85
        let flutterCos = cos(sin(time * 2.35 + 0.7) * 0.24)
        let flutterSin = sin(sin(time * 2.35 + 0.7) * 0.24)

        @inline(__always) func bodyHalf(_ u: Double) -> Double {
            if u >= 0.06 {
                let t = (u - 0.06) / 0.94
                return t >= 1 ? 0 : (1 - t * t).squareRoot()
            }
            let s = (0.06 - u) / 0.94
            return s >= 1 ? 0 : (1 - 0.70 * s * s).squareRoot() * (1 - 0.34 * s)
        }

        @inline(__always) func waveOffset(_ u: Double) -> Double {
            var f = (0.62 - u) / 1.80
            if f < 0 { f = 0 } else if f > 1 { f = 1 }
            f = f * f * (3 - 2 * f)
            return (0.03 + 0.28 * f) * sin(u * 2.85 - wPhase)
        }

        for r in r0...r1 {
            let vy = Double(r) + 0.5
            for c in c0...c1 {
                let vx = Double(c) + 0.5
                // the turn mirrors the fish and foreshortens it, so the flip
                // happens while it is nearly edge-on
                let mirror: Double = facing >= 0 ? 1 : -1
                let squash = max(0.07, abs(facing))
                let u = ((vx - cx) / a) * mirror / squash
                let v = (cy - vy) / (b * bulge) - waveOffset(u)

                // ---- pectoral fin, drawn over the flank
                let pdu = (u - 0.34) / 0.19
                let pdv = (v + 0.04) / 0.30
                let pu = pdu * flutterCos + pdv * flutterSin
                let pv = -pdu * flutterSin + pdv * flutterCos
                let p2 = pu * pu + pv * pv
                if p2 <= 1.0 && abs(v) < 1.5 {
                    let rad = p2.squareRoot()
                    let ray = sin(u * 20 + 0.9)
                    var d = 0.52
                    var ink = Self.finInk.mix(Self.orange, 0.25)
                    if ray > 0.5 { d = 0.28 }
                    if rad > 0.80 {
                        ink = Self.finEdge
                        d = 0.12
                    }
                    put(&canvas, c, r, d, ink, glyphs)
                    continue
                }

                let hh = bodyHalf(u)

                if hh > 0.001 && abs(v) <= hh {
                    let e = (hh - abs(v)) / hh                 // 0 rim, 1 centre
                    let q = v / hh                             // -1 belly, +1 back                    // light from above: bright back, dark belly, dark rim
                    let rim = smoothstep(0.0, 0.42, e)
                    var tone = smoothstep(-1.0, 0.95, q)
                    tone = 0.03 + tone * (0.16 + 0.84 * rim)
                    tone += 0.10 * smoothstep(0.15, 0.45, q) * smoothstep(0.90, 0.55, q) * rim

                    // three white bands, leaning back at the top
                    let ub = u + 0.11 * q
                    var bandKind = 0
                    if abs(ub - 0.60) < 0.078 { bandKind = 1 } else if abs(ub - 0.60) < 0.115 { bandKind = 2 }
                    if bandKind == 0 {
                        if abs(ub + 0.02) < 0.098 { bandKind = 1 } else if abs(ub + 0.02) < 0.135 { bandKind = 2 }
                    }
                    if bandKind == 0 {
                        if abs(ub + 0.66) < 0.062 { bandKind = 1 } else if abs(ub + 0.66) < 0.098 { bandKind = 2 }
                    }

                    var ink: Ink
                    var d: Double
                    if bandKind == 1 {
                        ink = Self.band.mix(Self.bandShade, Float((1 - tone) * 0.62))
                        d = 0.30 + 0.68 * tone
                    } else if bandKind == 2 {
                        ink = Self.bandEdge
                        d = 0.10 + 0.22 * tone
                    } else {
                        ink = Self.orangeDeep.mix(Self.orangeLit, Float(tone))
                        d = 0.06 + 0.86 * tone
                    }

                    // gill curve
                    let gu = (u - 0.44) / 0.66
                    let gv = (v - 0.02) / 1.22
                    let gg = gu * gu + gv * gv
                    if u < 0.46 && u > 0.14 && gg > 0.88 && gg < 1.06 && bandKind == 0 {
                        ink = Self.orangeDark
                        d *= 0.62
                    }

                    // eye: dark ring, black pupil, one bright spark
                    let eu = (u - 0.735) / 0.070
                    let ev = (v - 0.20) / 0.130
                    let e2 = eu * eu + ev * ev
                    if e2 <= 1.0 {
                        let hu = (u - 0.700) / 0.050
                        let hv = (v - 0.285) / 0.105
                        if hu * hu + hv * hv <= 1.0 {
                            ink = Self.eyeSpark
                            d = 1.0
                        } else if e2 < 0.34 {
                            ink = Self.pupil
                            d = 0.90
                        } else {
                            ink = Self.eyeRing
                            d = 0.42
                        }
                    }

                    // mouth
                    if u > 0.945 && abs(v + 0.10) < 0.11, bandKind == 0 {
                        ink = Self.orangeDark
                        d *= 0.55
                    }

                    if e2 > 1.0 {
                        d = banded(d, 0.125)
                    } else {
                        d += (hash2(c, r, seed) - 0.5) * 0.04
                    }
                    put(&canvas, c, r, d, ink, glyphs)
                    continue
                }

                // ---- caudal fin
                if u < -0.68 && u > -1.42 {
                    let tu = (u + 1.05) / 0.35
                    let tv = v / 0.76
                    let t2 = tu * tu + tv * tv
                    if t2 <= 1.0 {
                        let rad = t2.squareRoot()
                        // rays fan out from the peduncle
                        let ang2 = atan2(v, (u + 1.06) * 0.75)
                        let ray = sin(ang2 * 11.0)
                        var d = 0.55
                        var ink = Self.finInk
                        if ray > 0.55 {
                            d = 0.24
                            ink = Self.finDark
                        }
                        if rad > 0.76 {
                            ink = Self.finEdge
                            d = 0.12
                        }
                        if abs(ray) > 0.97 { d = min(d, 0.20) }
                        put(&canvas, c, r, d, ink, glyphs)
                        continue
                    }
                }

                // ---- dorsal / anal / pelvic fins
                var finHeight = 0.0
                var lower = false
                if v > 0 {
                    if u < 0.54 && u > -0.48 {
                        let t = (0.54 - u) / 1.02
                        finHeight = 0.44 * sin(Double.pi * t) * (0.94 + 0.10 * sin(u * 21))
                    }
                } else if u < 0.42 && u > 0.02 {
                    let t = (0.42 - u) / 0.40
                    finHeight = 0.40 * sin(Double.pi * t)
                    lower = true
                } else if u < -0.14 && u > -0.66 {
                    let t = (-0.14 - u) / 0.52
                    finHeight = 0.30 * sin(Double.pi * t)
                    lower = true
                }
                guard finHeight > 0.02 else { continue }
                let av = abs(v)
                guard av <= hh + finHeight else { continue }

                // the white bands run on into the fins
                var bandKind = 0
                if abs(u - 0.60) < 0.070 { bandKind = 1 } else if abs(u - 0.60) < 0.104 { bandKind = 2 }
                if bandKind == 0 {
                    if abs(u + 0.02) < 0.086 { bandKind = 1 } else if abs(u + 0.02) < 0.120 { bandKind = 2 }
                }
                if bandKind == 0 {
                    if abs(u + 0.66) < 0.056 { bandKind = 1 } else if abs(u + 0.66) < 0.090 { bandKind = 2 }
                }

                let outer = (av - hh) / max(0.02, finHeight)     // 0 at body, 1 at the edge
                let ray = sin(u * 17 + 1.1)
                var d = 0.50
                var ink = lower ? Self.finDark : Self.finInk
                if ray > 0.55 { d = 0.26 }
                if outer > 0.79 {
                    ink = Self.finEdge
                    d = 0.12
                }
                if bandKind == 1 {
                    ink = Self.band.mix(Self.bandShade, 0.34)
                    d = 0.68
                } else if bandKind == 2 {
                    ink = Self.bandEdge
                    d = 0.18
                }
                put(&canvas, c, r, d, ink, glyphs)
            }
        }
    }

    // MARK: - School

    private func drawSchool(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect
        guard cols > 40 else { return }

        let period = 132.0
        let count = 7
        let baseAng = 2 * Double.pi * time / period

        for i in 0..<count {
            let h1 = hash2(i, 11, seed)
            let h2 = hash2(i, 23, seed)
            let h3 = hash2(i, 37, seed)
            let h4 = hash2(i, 51, seed)

            let ang = baseAng + (h1 - 0.5) * 1.7
            let lane = 0.075 + 0.165 * ((Double(i) + 0.5) / Double(count)) + (h2 - 0.5) * 0.03
            let worldX = 0.5 * aspect + 0.30 * aspect * sin(ang) + (h2 - 0.5) * 0.10 * aspect
            let bobA: Double = 0.028 * sin(time * 0.17 + h3 * 6.28)
            let bobB: Double = 0.012 * sin(time * 0.41 + Double(i) * 1.7)
            let worldY: Double = lane + bobA + bobB
            let facing = tanh(cos(ang) * 4.0)

            let cx = worldX / aspect * Double(cols)
            let cy = worldY * Double(rows)

            let tint: Ink = h4 > 0.72 ? Self.schoolYellow : (h4 > 0.38 ? Self.schoolTeal : Self.schoolBlue)
            let depth: Float = Float(0.34 + 0.26 * h2)
            let ink = tint.mix(Self.water, depth)
            let bright = tint.mix(Self.band, 0.34).mix(Self.water, depth * 0.75)

            // a small fish is three rows of cells: forked tail, round body, nose
            let back = facing >= 0 ? canvas.glyphIndex(of: "<") : canvas.glyphIndex(of: ">")
            let nose = facing >= 0 ? canvas.glyphIndex(of: ">") : canvas.glyphIndex(of: "<")
            let bodyGlyph = canvas.glyphIndex(of: "o")
            let finGlyph = canvas.glyphIndex(of: "-")

            let half = 2 + Int(h3 * 2.4)          // body spans 2*half+1 cells
            let cMid = Int(cx)
            let rMid = Int(cy)
            guard cols > half * 2 + 4 else { continue }

            for dr in -1...1 {
                let r = rMid + dr
                if r < 0 || r >= rows { continue }
                if dr == 0 {
                    for dx in -half...half {
                        let c = cMid + dx
                        if c < 0 || c >= cols { continue }
                        let g = dx == -half ? back : (dx == half ? nose : bodyGlyph)
                        canvas.put(x: c, y: r, glyph: g, ink: bright, density: 0.34)
                    }
                } else {
                    for dx in (-half + 1)...(half - 1) {
                        let c = cMid + dx
                        if c < 0 || c >= cols { continue }
                        canvas.put(x: c, y: r, glyph: finGlyph, ink: ink, density: 0.20)
                    }
                }
            }
        }
    }

    // MARK: - Water / light

    private func drawShafts(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect

        for b in 0..<5 {
            let topX = (0.10 + 0.21 * Double(b) + 0.05 * hash2(b, 3, seed)) * aspect
            let width = (0.075 + 0.055 * hash2(b, 5, seed)) * aspect
            let slope = (0.26 + 0.22 * hash2(b, 7, seed)) * aspect
            let phase = hash2(b, 9, seed) * 6.28
            let strength = 0.30 + 0.16 * hash2(b, 11, seed)
            let breathe = 0.45 + 0.55 * sin(time * 0.048 + phase)

            let c0 = max(0, Int(min(topX, topX - slope) - width * 1.2))
            let c1 = min(cols - 1, Int(max(topX, topX - slope) + width * 1.2))
            guard c0 <= c1 else { continue }

            for r in 0..<rows {
                let wy = (Double(r) + 0.5) / Double(rows)
                let centre = topX - slope * wy
                let fade = (1 - 0.55 * wy) * smoothstep(1.0, 0.72, wy)
                guard fade > 0.03 else { continue }
                for c in c0...c1 {
                    let wx = (Double(c) + 0.5) / Double(cols) * aspect
                    let off = abs(wx - centre) / width
                    if off > 1 { continue }
                    let edge = 1 - off * off
                    if hash2(c * 5, r, seed &+ UInt64(b * 7)) > 0.30 + 0.58 * edge { continue }
                    let d = strength * edge * fade * breathe * (0.45 + 0.55 * hash2(c, r, seed &+ 77))
                    put(&canvas, c, r, d, Self.beamInk, glyphs)
                }
            }
        }

        // surface shimmer
        for c in stride(from: 0, to: cols, by: 1) {
            let wx = (Double(c) + 0.5) / Double(cols) * aspect
            let wob = 0.5 + 0.5 * sin(wx * 9.0 + time * 0.35)
            let n = hash2(c, 991, seed)
            guard n < 0.30 * wob else { continue }
            if wob < 0.55 { continue }
            let r = Int((0.006 + 0.016 * hash2(c, 992, seed)))
            put(&canvas, c, r, 0.05 + 0.05 * wob, Self.beamInk, glyphs)
        }
    }

    private func drawSnow(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect
        let count = 150
        for i in 0..<count {
            let hx = hash2(i, 71, seed)
            let hy = hash2(i, 79, seed)
            let hs = hash2(i, 83, seed)
            let speed = 0.004 + 0.010 * hs
            let x = hx * aspect + sin(time * 0.08 + Double(i) * 1.7) * 0.012 * aspect
            var y = hy + time * speed
            y -= floor(y)
            let fade = smoothstep(0.0, 0.10, y) * smoothstep(1.0, 0.90, y)
            let d = (0.04 + 0.06 * hs) * fade
            guard d > 0.02 else { continue }
            let c = Int(x / aspect * Double(cols))
            let r = Int(y * Double(rows))
            if c < 0 || c >= cols || r < 0 || r >= rows { continue }
            if canvas.cells[r * cols + c].glyph > 0 { continue }
            put(&canvas, c, r, d, Self.snowInk, glyphs)
        }
    }

    // MARK: - Reef bed

    private func bedHeight(_ wx: Double, _ aspect: Double) -> Double {
        let n = sin(wx * 3.1 + 0.7) * 0.014 + sin(wx * 7.3 + 2.1) * 0.007
        return 0.800 + n
    }

    private func drawBed(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8], dim: Ink) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect
        for c in 0..<cols {
            let wx = (Double(c) + 0.5) / Double(cols) * aspect
            let top = bedHeight(wx, aspect)
            let r0 = max(0, Int(top * Double(rows)))
            for r in r0..<rows {
                let wy = (Double(r) + 0.5) / Double(rows)
                let into = smoothstep(0.0, 0.10, wy - top)
                let n = hash2(c, r, seed &+ 5)
                // a dark sand mass with a faint stipple
                var d = 0.04 + 0.10 * into
                if n > 0.70 { d += 0.05 * into }
                let ink = Self.bedInk.mix(dim, Float(0.42 - 0.22 * into))
                if into < 0.28 {
                    // faint lip along the crown of the bed
                    let lip = 1 - into / 0.28
                    put(&canvas, c, r, d + 0.09 * lip, ink.mix(Self.beamInk, Float(0.22 * lip)), glyphs)
                } else {
                    put(&canvas, c, r, d, ink, glyphs)
                }
            }
        }
    }

    private func drawBackReef(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        drawBed(time: time, canvas: &canvas, glyphs: glyphs, dim: Self.water)
        let cols = Double(canvas.cols)
        let rows = Double(canvas.rows)
        let aspect = canvas.worldAspect
        func px(_ f: Double) -> Double { f * cols }
        func py(_ f: Double) -> Double { f * rows }
        func floor(_ f: Double) -> Double { bedHeight(f * aspect, aspect) * rows }

        // far coral: dim, blue-tinted, small
        branchCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.075), y: floor(0.075), height: 0.190 * rows,
            ink: Self.coralRose.mix(Self.water, 0.58), density: 0.26,
            time: time, seed: seed &+ 305, phase: 0.0, sway: 0.9
        )
        branchCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.435), y: floor(0.435), height: 0.140 * rows,
            ink: Self.coralViolet.mix(Self.water, 0.62), density: 0.24,
            time: time, seed: seed &+ 419, phase: 1.7, sway: 0.8
        )
        brainCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.235), y: floor(0.235) + 0.010 * rows,
            rx: 0.062 * cols,
            ink: Self.coralSea.mix(Self.water, 0.56), density: 0.24
        )
        kelp(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.955), y: floor(0.955), height: 0.40 * rows,
            ink: Self.coralSea.mix(Self.water, 0.48), density: 0.22,
            time: time, seed: seed &+ 601
        )
    }

    private func drawFrontReef(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        let cols = Double(canvas.cols)
        let rows = Double(canvas.rows)
        let aspect = canvas.worldAspect
        func px(_ f: Double) -> Double { f * cols }
        func floor(_ f: Double) -> Double { bedHeight(f * aspect, aspect) * rows }

        // kelp on the near left edge
        kelp(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.035), y: floor(0.035), height: 0.42 * rows,
            ink: Self.coralGreen.mix(Self.water, 0.26), density: 0.36,
            time: time, seed: seed &+ 703
        )

        // branching coral, near and bright
        branchCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.135), y: floor(0.135), height: 0.235 * rows,
            ink: Self.coralPink.mix(Self.water, 0.10), density: 0.66,
            time: time, seed: seed &+ 811, phase: 0.8, sway: 1.0
        )
        branchCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.575), y: floor(0.575), height: 0.265 * rows,
            ink: Self.coralRose.mix(Self.water, 0.12), density: 0.62,
            time: time, seed: seed &+ 823, phase: 2.4, sway: 1.0
        )
        branchCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.880), y: floor(0.880), height: 0.190 * rows,
            ink: Self.coralMauve.mix(Self.water, 0.18), density: 0.50,
            time: time, seed: seed &+ 829, phase: 4.1, sway: 1.0
        )

        // brain corals
        brainCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.700), y: floor(0.700) + 0.012 * rows,
            rx: 0.070 * cols,
            ink: Self.coralMauve.mix(Self.water, 0.16), density: 0.56
        )
        brainCoral(
            canvas: &canvas, glyphs: glyphs,
            x: px(0.360), y: floor(0.360) + 0.010 * rows,
            rx: 0.050 * cols,
            ink: Self.coralGreen.mix(Self.water, 0.20), density: 0.48
        )

        // anemones
        anemone(
            time: time, canvas: &canvas, glyphs: glyphs,
            x: px(0.265), y: floor(0.265), width: 0.032 * cols, height: 0.150 * rows,
            ink: Self.tentacleInk.mix(Self.water, 0.14), seed: seed &+ 901
        )
        anemone(
            time: time, canvas: &canvas, glyphs: glyphs,
            x: px(0.815), y: floor(0.815), width: 0.021 * cols, height: 0.088 * rows,
            ink: Self.tentacleInk.mix(Self.water, 0.32), seed: seed &+ 907
        )
    }

    // MARK: - Reef pieces (drawn in cell units so they read at any size)

    /// A filled, tapering branch. Endpoints are in cells (x) and rows (y);
    /// radii are in columns so the tube keeps an even thickness on screen.
    private func capsule(
        _ canvas: inout GlyphCanvas, _ glyphs: [UInt8],
        _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double,
        r0: Double, r1: Double, ink: Ink, density: Double, seed: UInt64
    ) {
        let cols = canvas.cols
        let rows = canvas.rows
        // one row is taller than one column; bring vertical distances into columns
        let invA = 1.0 / (canvas.worldAspect / Double(cols) * Double(rows))
        let rMax = max(r0, r1) + 0.6
        let c0 = max(0, Int(min(ax, bx) - rMax))
        let c1 = min(cols - 1, Int(max(ax, bx) + rMax) + 1)
        let rlo = max(0, Int(min(ay, by) - rMax * invA))
        let rhi = min(rows - 1, Int(max(ay, by) + rMax * invA) + 1)
        guard c0 <= c1, rlo <= rhi else { return }

        let dx = bx - ax
        let dy = (by - ay) * invA
        let l2 = dx * dx + dy * dy
        guard l2 > 1e-9 else { return }

        for r in rlo...rhi {
            let py = (Double(r) + 0.5 - ay) * invA
            for c in c0...c1 {
                let px = Double(c) + 0.5 - ax
                var t = (px * dx + py * dy) / l2
                if t < 0 { t = 0 } else if t > 1 { t = 1 }
                let ox = px - dx * t
                let oy = py - dy * t
                let dist = (ox * ox + oy * oy).squareRoot()
                let rad = r0 + (r1 - r0) * t
                if dist > rad { continue }
                var d = density * (0.55 + 0.45 * (1 - dist / rad))
                let n = hash2(c, r, seed)
                if n > 0.74 { d *= 1.20 }
                if dist > rad - 0.7 { d *= 0.70 }
                put(&canvas, c, r, d, ink, glyphs)
            }
        }
    }

    private func branchCoral(
        canvas: inout GlyphCanvas, glyphs: [UInt8],
        x: Double, y: Double, height: Double,
        ink: Ink, density: Double, time: Double, seed: UInt64, phase: Double, sway: Double
    ) {
        var rng = Rand(seed: seed)
        let width = max(1.7, height * 0.17)
        walk(
            canvas: &canvas, glyphs: glyphs,
            ax: x, ay: y, angle: -Double.pi / 2, length: height * 0.44,
            radius: width, depth: 4,
            ink: ink, density: density, time: time, rng: &rng, phase: phase, sway: sway
        )
    }

    private func walk(
        canvas: inout GlyphCanvas, glyphs: [UInt8],
        ax: Double, ay: Double, angle: Double, length: Double, radius: Double, depth: Int,
        ink: Ink, density: Double, time: Double, rng: inout Rand, phase: Double, sway: Double
    ) {
        guard length > 0.6, depth > 0, radius > 0.5 else { return }
        let bend = sin(time * 0.25 + phase + Double(depth) * 0.8 + ax * 0.05) * 0.055 * sway
        let bx = ax + cos(angle + bend) * length
        let by = ay + sin(angle + bend) * length
        let tipInk = depth <= 1 ? ink.mix(Self.band, 0.22) : ink
        capsule(
            &canvas, glyphs, ax, ay, bx, by,
            r0: radius, r1: radius * 0.78,
            ink: tipInk, density: density * (depth <= 1 ? 1.12 : 1.0),
            seed: UInt64(Int(ax * 31 + ay * 17)) &+ UInt64(depth * 7)
        )
        guard depth > 1 else { return }
        for k in 0..<2 {
            let spread = rng.range(0.34, 0.70) * (k == 0 ? -1 : 1)
            walk(
                canvas: &canvas, glyphs: glyphs,
                ax: bx, ay: by, angle: angle + spread,
                length: length * rng.range(0.56, 0.76),
                radius: radius * 0.76,
                depth: depth - 1, ink: ink, density: density,
                time: time, rng: &rng, phase: phase, sway: sway
            )
        }
    }

    private func brainCoral(
        canvas: inout GlyphCanvas, glyphs: [UInt8],
        x: Double, y: Double, rx: Double, ink: Ink, density: Double
    ) {
        let cols = canvas.cols
        let rows = canvas.rows
        // a mound as tall as its radius on screen
        let ry = rx * (canvas.worldAspect / Double(cols) * Double(rows)) * 0.85
        let c0 = max(0, Int(x - rx))
        let c1 = min(cols - 1, Int(x + rx) + 1)
        let r0 = max(0, Int(y - ry * 1.6))
        let r1 = min(rows - 1, Int(y + 1))
        guard c0 <= c1, r0 <= r1 else { return }

        let dot = canvas.glyphIndex(of: ".")
        let tilde = canvas.glyphIndex(of: "~")
        let dash = canvas.glyphIndex(of: "-")
        let ring = canvas.glyphIndex(of: "o")
        let heavy = canvas.glyphIndex(of: "x")

        for r in r0...r1 {
            let dv = (y - (Double(r) + 0.5)) / ry          // 0 at the crown, 1 at the base
            if dv < -0.1 { continue }
            for c in c0...c1 {
                let du = (Double(c) + 0.5 - x) / rx
                let q = du * du + dv * dv * 0.82
                if q > 1 { continue }
                let rad = q.squareRoot()
                // convolutions: rounded lobes with folded grooves
                let fold = sin(du * 7.0 + sin(dv * 4.6) * 1.7) * cos(dv * 5.2 + du * 1.1)
                let crown = 1 - rad

                var glyph: UInt8
                if crown < 0.16 {
                    glyph = dot
                } else if fold > 0.40 {
                    glyph = ring
                } else if fold > -0.10 {
                    glyph = tilde
                } else if fold > -0.60 {
                    glyph = dash
                } else {
                    glyph = heavy
                }
                var d = density * (0.75 + 0.45 * crown)
                if fold > 0.60 { d *= 1.15 }
                if crown < 0.16 { d *= 0.75 }
                let ink2 = ink.mix(Self.band, Float(0.22 * max(0, crown)))
                canvas.put(x: c, y: r, glyph: glyph, ink: ink2, density: Float(max(0.05, min(1, d))))
            }
        }
    }

    private func kelp(
        canvas: inout GlyphCanvas, glyphs: [UInt8],
        x: Double, y: Double, height: Double, ink: Ink, density: Double,
        time: Double, seed: UInt64
    ) {
        var rng = Rand(seed: seed)
        let stems = 2
        for _ in 0..<stems {
            let baseX = x + rng.range(-2.0, 2.0)
            let len = height * rng.range(0.65, 1.0)
            let phase = rng.range(0, 6.28)
            let amp = 2.2 + 1.6 * rng.unit()
            var px = baseX
            var py = y
            let steps = max(6, Int(len / 1.4))
            for i in 0..<steps {
                let t = Double(i + 1) / Double(steps)
                let nx = baseX + sin(time * 0.33 + phase + t * 2.2) * amp * t
                let ny = y - len * t
                let d = density * (1.10 - 0.45 * t)
                capsule(
                    &canvas, glyphs, px, py, nx, ny,
                    r0: 1.05, r1: 0.90, ink: ink, density: d,
                    seed: UInt64(i * 13) &+ seed
                )
                // a leaf blade every other step, alternating sides
                if i % 2 == 1 {
                    let side: Double = (i / 2) % 2 == 0 ? 1 : -1
                    let blade = 2.6 + 1.6 * rng.unit()
                    let mx = nx + side * blade * 0.6
                    let my = ny - blade * 0.35
                    let tx = nx + side * blade * 0.95
                    let ty = ny - blade * 0.95
                    capsule(&canvas, glyphs, nx, ny, mx, my, r0: 0.95, r1: 0.80, ink: ink, density: d * 0.9, seed: UInt64(i * 7))
                    capsule(&canvas, glyphs, mx, my, tx, ty, r0: 0.85, r1: 0.70, ink: ink, density: d * 0.8, seed: UInt64(i * 3))
                }
                px = nx
                py = ny
            }
        }
    }

    private func anemone(
        time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8],
        x: Double, y: Double, width: Double, height: Double, ink: Ink, seed: UInt64
    ) {
        let cols = canvas.cols
        let rows = canvas.rows
        let colH = height * 0.30

        // fleshy column: a mound with a lit top edge
        let cc0 = max(0, Int(x - width))
        let cc1 = min(cols - 1, Int(x + width) + 1)
        let cr0 = max(0, Int(y - colH) - 1)
        let cr1 = min(rows - 1, Int(y + 1))
        if cc0 <= cc1 && cr0 <= cr1 {
            for r in cr0...cr1 {
                let dv = (y - (Double(r) + 0.5)) / colH
                for c in cc0...cc1 {
                    let du = (Double(c) + 0.5 - x) / (width * 0.95)
                    if du * du + dv * dv * 0.55 > 1 { continue }
                    let top = smoothstep(-0.2, 0.9, dv)
                    var d = 0.26 + 0.22 * top
                    if hash2(c, r, seed) > 0.8 { d += 0.07 }
                    let body = Self.coralRose.mix(Self.water, 0.22).mix(ink, 0.45)
                    put(&canvas, c, r, d, body, glyphs)
                }
            }
        }

        // tentacles: one stroke each, sine sway with its own phase
        let count = max(10, Int(min(22, width * 1.15)))
        for i in 0..<count {
            let h1 = hash2(i, 13, seed)
            let h2 = hash2(i, 29, seed)
            let h3 = hash2(i, 41, seed)
            let spread = (Double(i) + 0.5) / Double(count) - 0.5
            let rootX = x + spread * width * 1.5
            let rootY = y - colH * (0.72 + 0.22 * h1)
            let len = height * (0.52 + 0.42 * h2)
            let lean = spread * 2.6 + (h3 - 0.5) * 0.6
            let phase = time * (0.55 + 0.28 * h3) + h1 * 6.28 + Double(i) * 0.83
            let amp = (0.12 + 0.14 * h2) * len

            var px = rootX
            var py = rootY
            let steps = 4
            for s in 0..<steps {
                let t = Double(s + 1) / Double(steps)
                let sway = sin(phase + t * 1.9) * amp * t
                let nx = rootX + lean * t * t * 2.2 + sway
                let ny = rootY - len * t
                let d = (0.30 + 0.22 * (1 - t)) * (s == steps - 1 ? 1.15 : 1)
                let segInk = s == steps - 1 ? Self.tentacleTip.mix(Self.water, Float(0.28)) : ink
                capsule(
                    &canvas, glyphs, px, py, nx, ny,
                    r0: 0.55, r1: 0.48, ink: segInk, density: d,
                    seed: UInt64(i * 17 + s)
                )
                px = nx
                py = ny
            }
        }
    }

    // MARK: - Bubbles

    private func drawBubbles(time: Double, canvas: inout GlyphCanvas, glyphs: [UInt8]) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect
        let sources: [(Double, Int, Double)] = [
            (0.265 * aspect, 14, 0.0),
            (0.800 * aspect, 8, 2.3),
        ]

        for (si, src) in sources.enumerated() {
            let srcX = src.0
            let floorY = bedHeight(srcX, aspect) - 0.055
            for i in 0..<src.1 {
                let h1 = hash2(i, 17, seed &+ UInt64(si * 31))
                let h2 = hash2(i, 19, seed &+ UInt64(si * 31))
                let h3 = hash2(i, 23, seed &+ UInt64(si * 31))
                let rate = 0.030 + 0.030 * h1
                var u = (time * rate + h2 + src.2).truncatingRemainder(dividingBy: 1.0)
                if u < 0 { u += 1 }
                let travel = 0.22 + 0.55 * h3
                let y = floorY - u * travel
                guard y > 0.05, y < 1.0 else { continue }
                let wobPhase: Double = time * 1.7 + Double(i) * 2.1 + Double(si) * 1.3
                let wob = sin(wobPhase) * (0.004 + 0.008 * h3)
                let x = srcX + wob + u * 0.02 * (h1 - 0.5)
                // pop near the top
                let pop = smoothstep(1.0, 0.82, y) * 0.6 + 0.4
                if hash2(i, 997, seed &+ UInt64(si)) > pop { continue }
                let c = Int(x / aspect * Double(cols))
                let r = Int(y * Double(rows))
                if c < 0 || c >= cols || r < 0 || r >= rows { continue }
                if canvas.cells[r * cols + c].glyph > 0 { continue }
                let big = h3 > 0.62
                let d = (big ? 0.20 : 0.11) * (0.45 + 0.55 * smoothstep(0.05, 0.3, y))
                canvas.put(
                    x: c, y: r,
                    glyph: big ? canvas.glyphIndex(of: "o") : canvas.glyphIndex(of: "."),
                    ink: Self.beamInk.mix(Self.band, Float(0.25 + 0.3 * h1)),
                    density: Float(d)
                )
            }
        }
    }
}
