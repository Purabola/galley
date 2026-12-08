import Foundation

/// A rooftop at 01:30: a layered skyline in the rain, a water tower, and one cat
/// on the ledge.
///
/// Layers, back to front: cloud banks lit from below by the city, a warm haze
/// band hugging the horizon, a hazy far skyline, the near skyline (stepped
/// roofs, a spire with a slow red beacon, rooftop billboards, a neon sign),
/// the parapet and wet deck, then the near roof furniture in front of them — the
/// wooden water tower, the AC units, and the cat on the ledge. Rain falls behind
/// the city and again in front of everything.
///
/// Fills are always the symbol tone set (`. ' , : ; + * # % @`), never letters;
/// only the neon sign spells anything. Pure function of (seed, time, canvas).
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
            top: Ink(0x121B2A),
            bottom: Ink(0x080B13),
            light: Ink(r: 0.075, g: 0.050, b: 0.022),
            glowInk: Ink(0xE09040),
            lightCenter: SIMD2(0.52, 0.70),
            lightRadius: 0.78,
            vignette: 0.42
        )
    }

    public var glowStrength: Float { 0.34 }

    // MARK: - Palette

    private static let cloudHigh = Ink(0x2B3542)
    private static let cloudLow = Ink(0x8C6C4C)
    private static let cloudWarm = Ink(0xC09468)
    private static let flashInk = Ink(0xE8EEF8)

    private static let haze = Ink(0xD8C29C)
    private static let hazeWarm = Ink(0xFFE4B6)

    private static let farMass = Ink(0x1B2532)
    private static let farMassHi = Ink(0x27333F)
    private static let farWin = Ink(0xC08848)

    /// Near buildings: only barely above the sky, so they read as faint masses
    /// held together by their outlines and by their lit windows.
    private static let midMass = Ink(0x1D2836)
    private static let midMassHi = Ink(0x2A3644)
    private static let midEdge = Ink(0x778CA2)

    private static let winAmber = Ink(0xFFC87A)
    private static let winAmberDeep = Ink(0xDD9245)
    private static let winCool = Ink(0xA6D8FA)

    private static let neonPink = Ink(0xFF6AA8)
    private static let neonFrame = Ink(0x8C3A62)
    private static let neonTeal = Ink(0x54F0CE)
    private static let beacon = Ink(0xF05A48)

    /// The tower stays a dark mass, but always a clear step above the sky
    /// behind it, so the silhouette reads; the city rim-lights its right side.
    private static let towerBody = Ink(0x1C2636)
    private static let towerBodyLow = Ink(0x141C28)
    private static let towerStaveInk = Ink(0x2B3748)
    private static let towerHoop = Ink(0x5D6A7E)
    private static let towerLegInk = Ink(0x232D3C)
    private static let towerCool = Ink(0x8092A8)
    private static let towerRim = Ink(0xC79A66)
    private static let towerRimDim = Ink(0x6B533B)

    private static let parapetDark = Ink(0x020308)
    private static let parapetTex = Ink(0x0A0E15)
    private static let parapetSeam = Ink(0x232B36)

    private static let roofDark = Ink(0x020305)
    private static let roofTex = Ink(0x080B11)
    private static let rimLight = Ink(0xA6B6C8)
    private static let wetSheen = Ink(0x33455A)

    private static let rainFarInk = Ink(0x4A5E72)
    private static let rainNearInk = Ink(0xB8CBDF)
    private static let waterInk = Ink(0x0C141D)

    private static let catInk = Ink(0x1D2634)
    private static let catRim = Ink(0xF2C892)
    private static let eyeInk = Ink(0x9CF08C)

    // MARK: - Glyphs

    /// Glyph lookups resolved once per frame from the canvas ramp. Texture comes
    /// only from the symbol tone ladder; `letter` is used by the neon sign.
    private struct Shades {
        let count: Int
        let map: [Character: UInt8]

        let dot: UInt8
        let quote: UInt8
        let caret: UInt8
        let underscore: UInt8
        let dash: UInt8
        let bar: UInt8
        let backslash: UInt8
        let slash: UInt8
        let bracketL: UInt8
        let bracketR: UInt8

        /// Symbol tone set, light to heavy: `.` `'` `,` `:` `;` `+` `*` `#` `%` `@`
        let tone: [UInt8]
        init(_ canvas: GlyphCanvas) {
            count = canvas.ramp.count
            var m: [Character: UInt8] = [:]
            m.reserveCapacity(count)
            for (i, ch) in canvas.ramp.enumerated() { m[ch] = UInt8(i + 1) }
            map = m
            let n = Double(max(1, count - 1))
            func pick(_ c: Character, _ fallback: Double) -> UInt8 {
                if let v = m[c] { return v }
                return UInt8(Int((max(0, min(1, fallback)) * n).rounded()) + 1)
            }

            dot = pick(".", 0.03)
            quote = pick("'", 0.04)
            caret = pick("^", 0.06)
            underscore = pick("_", 0.25)
            dash = pick("-", 0.26)
            bar = pick("|", 0.40)
            backslash = pick("\\", 0.41)
            slash = pick("/", 0.43)
            bracketL = pick("[", 0.31)
            bracketR = pick("]", 0.29)

            var ladder: [UInt8] = []
            let chars: [Character] = [".", "'", ",", ":", ";", "+", "*", "#", "%", "@"]
            let fallback: [Double] = [0.03, 0.04, 0.08, 0.10, 0.13, 0.17, 0.30, 0.50, 0.60, 0.65]
            for (i, c) in chars.enumerated() {
                ladder.append(pick(c, fallback[i]))
            }
            tone = ladder
        }

        @inline(__always) func t(_ v: Double) -> UInt8 {
            let i = Int(max(0, min(1, v)) * Double(tone.count - 1) + 0.5)
            return tone[i]
        }


        @inline(__always) func letter(_ c: Character) -> UInt8 {
            map[c] ?? t(0.74)
        }
    }

    // MARK: - Layout

    private struct Building {
        var left: Int
        var width: Int
        var top: Int
        var base: Int
        var salt: UInt64
        var lit: Double
        var winX: Int
        var winY: Int
        var stepped: Bool
        var skin: Double
    }

    private struct Plan {
        var mid: [Building]
        var spire: Int
        var neon: Int
        var billboard: Int
        var capRow: Int
        var faceRow: Int
        var farBaseRow: Int
        var signCol: Int
        var signTopRow: Int
        var signWidth: Int
        var signAnchor: Int
        var towerCentre: Int
        var towerHalf: Int
        var towerTop: Int
        var towerBottom: Int
        var towerApex: Int
        var towerFeet: Int
        var catCol: Int
        var puddleCol: Int
        var puddleRow: Int
        /// Neon centre in cell coordinates, used to tint rain and to seed the
        /// reflection in the puddle.
        var neonCell: SIMD2<Double>
    }

    private func makePlan(canvas: GlyphCanvas) -> Plan {
        let cols = canvas.cols
        let rows = canvas.rows
        let rowF = Double(rows)

        let capRow = Int((0.765 * rowF).rounded())
        let faceRow = Int((0.825 * rowF).rounded())
        let farBaseRow = Int((0.718 * rowF).rounded())

        var rng = Rand(seed: seed &+ 0x9E11)
        var list: [Building] = []
        var c = -Int((Double(cols) * 0.04).rounded())
        while c < cols + 3 && list.count < 52 {
            let bw = 9 + Int(rng.unit() * 12)
            let xf = (Double(c) + Double(bw) * 0.5) / Double(cols)
            let minTopFrac: Double
            if xf < 0.30 {
                minTopFrac = 0.80      // the left stays low: the tower lives there
            } else if xf < 0.44 {
                minTopFrac = 0.61
            } else {
                minTopFrac = 0.22
            }
            let heightRoll = rng.unit()
            let height: Double
            if heightRoll > 0.82 {
                height = 0.46 + 0.15 * rng.unit()
            } else if heightRoll > 0.34 {
                height = 0.22 + 0.24 * rng.unit()
            } else {
                height = 0.10 + 0.11 * rng.unit()
            }
            var top = capRow - Int((height * rowF).rounded())
            top = max(top, Int((minTopFrac * rowF).rounded()))
            top = min(top, capRow - 2)
            list.append(Building(
                left: c,
                width: bw,
                top: top,
                base: capRow,
                salt: UInt64(list.count * 977 + 13),
                lit: 0.20 + 0.13 * rng.unit(),
                winX: rng.unit() > 0.5 ? 1 : 0,
                winY: rng.unit() > 0.5 ? 1 : 0,
                stepped: rng.unit() < 0.35,
                skin: rng.unit()
            ))
            c += bw + 4 + Int(rng.unit() * 7)
        }

        func centre(_ b: Building) -> Double {
            (Double(b.left) + Double(b.width) * 0.5) / Double(cols)
        }

        func nearest(_ target: Double, _ lo: Double, _ hi: Double, minWidth: Int) -> Int {
            var best = -1
            var bestD = 1e9
            for (i, b) in list.enumerated() where b.width >= minWidth {
                let xf = centre(b)
                if xf < lo || xf > hi { continue }
                let d = abs(xf - target)
                if d < bestD {
                    bestD = d
                    best = i
                }
            }
            return best
        }

        var spire = nearest(0.70, 0.56, 0.80, minWidth: 6)
        if spire < 0 { spire = nearest(0.70, 0.50, 0.88, minWidth: 4) }
        var neon = nearest(0.45, 0.33, 0.53, minWidth: 7)
        if neon < 0 { neon = nearest(0.45, 0.30, 0.60, minWidth: 5) }
        var billboard = nearest(0.84, 0.72, 0.98, minWidth: 8)
        if billboard < 0 { billboard = nearest(0.84, 0.64, 1.00, minWidth: 6) }
        if neon == spire || neon == billboard { neon = -1 }
        if billboard == spire { billboard = -1 }

        if neon >= 0 {
            list[neon].top = min(list[neon].top, Int((0.40 * rowF).rounded()))
        }
        if spire >= 0 {
            list[spire].top = min(list[spire].top, Int((0.32 * rowF).rounded()))
            list[spire].width = max(list[spire].width, 8)
        }
        if billboard >= 0 {
            list[billboard].top = min(list[billboard].top, Int((0.46 * rowF).rounded()))
        }

        // The water tower stands on the near roof, big enough to be the anchor.
        // Its barrel is sized from the frame height (so it keeps its shape at any
        // grid) and made clearly wider than it is tall, like the real thing.
        let towerCentre = Int((0.150 * Double(cols)).rounded())
        let towerFeet = Int((0.965 * rowF).rounded())
        let legRun = max(4, Int((0.175 * rowF).rounded()))
        let towerBottom = max(capRow + 1, towerFeet - legRun)
        let barrelH = max(5, Int((0.135 * rowF).rounded()))
        let towerTop = towerBottom - barrelH + 1
        let roofH = max(3, Int((0.095 * rowF).rounded()))
        let towerApex = max(2, towerTop - roofH)
        // ~1.3x wider than tall once cell aspect is taken into account.
        let halfForAspect = 0.65 * Double(barrelH) / max(0.30, canvas.cellAspect)
        let towerHalf = min(
            max(3, Int(halfForAspect.rounded())),
            max(3, Int((0.10 * Double(cols)).rounded()))
        )
        let catCol = min(cols - 12, towerCentre + towerHalf + 6)

        var signCol = 0
        var signTopRow = 0
        var signWidth = 9
        var signAnchor = 0
        if neon >= 0 {
            let b = list[neon]
            signWidth = min(13, max(9, b.width - 2))
            signCol = max(1, b.left + (b.width - signWidth) / 2)
            signAnchor = b.top
            signTopRow = max(1, b.top - 7)
        }

        return Plan(
            mid: list,
            spire: spire,
            neon: neon,
            billboard: billboard,
            capRow: capRow,
            faceRow: faceRow,
            farBaseRow: farBaseRow,
            signCol: signCol,
            signTopRow: signTopRow,
            signWidth: signWidth,
            signAnchor: signAnchor,
            towerCentre: towerCentre,
            towerHalf: towerHalf,
            towerTop: towerTop,
            towerBottom: towerBottom,
            towerApex: towerApex,
            towerFeet: towerFeet,
            catCol: catCol,
            puddleCol: Int((0.45 * Double(cols)).rounded()),
            puddleRow: rows - max(3, Int((0.085 * rowF).rounded())),
            neonCell: SIMD2(Double(signCol) + Double(signWidth) * 0.5, Double(signTopRow) + 2)
        )
    }

    // MARK: - Draw

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let sh = Shades(canvas)
        let plan = makePlan(canvas: canvas)
        let flash = lightning(time: time)
        let slant = windSlant(time: time)

        sky(sh: sh, plan: plan, time: time, flash: flash, canvas: &canvas)
        rainFar(sh: sh, time: time, slant: slant, bottom: plan.farBaseRow, canvas: &canvas)
        farSkyline(sh: sh, plan: plan, canvas: &canvas)
        midSkyline(sh: sh, plan: plan, time: time, canvas: &canvas)
        antenna(sh: sh, plan: plan, canvas: &canvas)
        ledge(sh: sh, plan: plan, canvas: &canvas)
        waterTower(sh: sh, plan: plan, canvas: &canvas)
        acUnits(sh: sh, plan: plan, canvas: &canvas)
        cat(sh: sh, plan: plan, time: time, canvas: &canvas)
        puddle(sh: sh, plan: plan, time: time, canvas: &canvas)
        splashes(sh: sh, plan: plan, time: time, canvas: &canvas)
        rainNear(sh: sh, plan: plan, time: time, slant: slant, canvas: &canvas)
    }

    // MARK: - Weather

    private struct Flash {
        var strength: Double
        var x: Double
    }

    private func lightning(time: Double) -> Flash {
        let cycle = 54.0
        let n = Int(floor(time / cycle))
        let t0 = 8.0 + hash2(n, 91, seed) * 38.0
        let dt = time - Double(n) * cycle - t0
        var s = 0.0
        if dt >= 0, dt < 0.34 {
            let first = exp(-dt * 24)
            let second = dt < 0.16 ? 0.0 : exp(-(dt - 0.16) * 20)
            s = min(1.0, max(first, second) * 0.9)
        }
        return Flash(strength: s, x: 0.12 + hash2(n, 92, seed) * 0.74)
    }

    private func windSlant(time: Double) -> Double {
        let gust = sin(time * 0.055) * 0.55
            + sin(time * 0.021 + 1.7) * 0.35
            + sin(time * 0.0093 + 4.1) * 0.25
        return 0.35 + 0.55 * gust
    }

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

    // MARK: - Sky

    private func sky(
        sh: Shades,
        plan: Plan,
        time: Double,
        flash: Flash,
        canvas: inout GlyphCanvas
    ) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let w = max(0.2, canvas.worldAspect)
        let drift = time * 0.011
        let limit = min(rows, plan.farBaseRow + 2)

        for r in 0..<limit {
            let y = (Double(r) + 0.5) * canvas.cellH
            let litBand = smoothstep(0.04, 0.46, y)

            // Warm haze hugging the horizon, behind the skyline.
            let hazeD = (y - 0.700) / 0.115
            let hazeEnv = exp(-hazeD * hazeD) * (1.0 - smoothstep(0.73, 0.80, y))

            for c in 0..<cols {
                let x = (Double(c) + 0.5) * cw
                var flashFall = 0.0
                if flash.strength > 0.02 {
                    let dx = (x / w - flash.x) * 2.0
                    flashFall = exp(-dx * dx)
                }

                // Cloud banks. Domain-warped noise sets the shape and a second
                // noise wanders the ceiling and floor of the band per column, so
                // no bank has a straight edge in either direction. The coverage
                // is dithered through smoothstep, so each bank fades out to
                // nothing before it ends instead of stopping on a line.
                let u = x * 3.2 - drift * 0.9
                let v = y * 2.8 + drift * 0.22
                let warpU = u + 0.60 * (noise2(u * 0.85 + 2.3, v * 1.6, seed &+ 17) - 0.5)
                let warpV = v + 0.45 * (noise2(u * 1.2 + 5.1, v * 1.1, seed &+ 19) - 0.5)
                let n = 0.44 * noise2(warpU, warpV, seed &+ 21)
                    + 0.30 * noise2(warpU * 2.3 + 9.7, warpV * 2.4 + 4.1, seed &+ 29)
                    + 0.26 * noise2(warpU * 4.6 + 3.3, warpV * 4.9 + 8.9, seed &+ 37)
                let ceiling = 0.03 + 0.17 * (noise2(x * 1.6, 7.7, seed &+ 41) - 0.5)
                let floorRow = 0.30 + 0.19 * (noise2(x * 1.4 + 5.0, 3.1, seed &+ 43) - 0.5)
                let band = smoothstep(ceiling, ceiling + 0.14, y)
                    * (1.0 - smoothstep(floorRow - 0.14, floorRow, y))
                if band > 0.012 {
                    var dens = smoothstep(0.43, 0.71, n) * band
                    // crisp core, dissolving fringe
                    dens = dens * dens * (3.0 - 2.0 * dens)
                    if dens > 0.03 {
                        let cover = smoothstep(0.04, 0.52, dens)
                        let grain = hash2(c &+ 5, r &+ 3, seed &+ 61)
                        if grain < cover {
                            let densF = Float(dens)
                            let flashLift = Float(flash.strength * flashFall * 0.4)
                            var ink = Self.cloudHigh.mix(Self.cloudLow, Float(0.10 + 0.90 * litBand))
                            ink = ink.mix(Self.cloudWarm, Float(0.45 * dens * litBand))
                            if flashFall > 0.03 && flash.strength > 0.05 {
                                ink = ink.mix(Self.flashInk, Float(min(1.0, flash.strength * flashFall * 1.2)))
                            }
                            canvas.put(
                                x: c, y: r,
                                glyph: sh.t(0.02 + 0.32 * dens),
                                ink: ink,
                                density: 0.04 + 0.15 * densF + flashLift
                            )
                            continue
                        }
                    }
                }

                if hazeEnv > 0.02 {
                    let u = x * 2.4 + drift * 0.5
                    let n = 0.60 * noise2(u, y * 2.6, seed &+ 83)
                        + 0.40 * noise2(u * 2.3 + 7.1, y * 5.0 + 1.7, seed &+ 89)
                    let dens = hazeEnv * (0.48 + 0.52 * n)
                    if dens > 0.03 {
                        let stipple = hash2(c &+ 11, r &+ 7, seed &+ 97)
                        if stipple < 0.28 + 0.80 * dens {
                            var ink = Self.haze.mix(Self.hazeWarm, Float(0.28 + 0.55 * litBand))
                            if flashFall > 0.03 && flash.strength > 0.05 {
                                ink = ink.mix(Self.flashInk, Float(min(1.0, flash.strength * flashFall * 1.3)))
                            }
                            canvas.put(
                                x: c, y: r,
                                glyph: sh.t(0.08 + 0.48 * dens),
                                ink: ink,
                                density: 0.10 + 0.22 * Float(dens)
                            )
                        }
                    }
                }
            }
        }

        // the bolt itself, only while the flash lasts
        if flash.strength > 0.08 {
            let stop = Int(Double(rows) * 0.44)
            var x = flash.x * w
            var r = max(0, Int(Double(rows) * 0.08))
            while r < stop {
                let pick = hash2(r, 77, seed)
                let g: UInt8 = pick > 0.74 ? sh.bar : (pick > 0.38 ? sh.slash : sh.backslash)
                let fade = 1.0 - Double(r) / Double(max(1, stop))
                canvas.plot(
                    x, (Double(r) + 0.5) * canvas.cellH,
                    glyph: g, ink: Self.flashInk,
                    density: Float(0.45 * flash.strength * (0.3 + 0.7 * fade))
                )
                x += (hash2(r, 78, seed) - 0.5) * cw * 3.2
                r += 1
            }
        }
    }

    private func rainFar(sh: Shades, time: Double, slant: Double, bottom: Int, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let w = canvas.worldAspect
        let count = max(18, cols / 6)
        let span = Double(rows + 12)
        for i in 0..<count {
            let bx = hash2(i, 101, seed) * (w + 0.26) - 0.13
            let v = 8.0 + hash2(i, 102, seed) * 9.0
            let y = (hash2(i, 103, seed) * span + time * v)
                .truncatingRemainder(dividingBy: span)
            let r = Int(y)
            if r < 0 || r >= bottom { continue }
            let c = Int((bx + slant * Double(r) * cw) / cw)
            let g = hash2(i, 104, seed) > 0.6 ? sh.quote : sh.dot
            canvas.put(x: c, y: r, glyph: g, ink: Self.rainFarInk, density: 0.18)
        }
    }

    private func rainNear(sh: Shades, plan: Plan, time: Double, slant: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let w = canvas.worldAspect
        let count = max(36, cols * 2 / 5)
        let span = Double(rows + 18)
        for i in 0..<count {
            let bx = hash2(i, 201, seed) * (w + 0.4) - 0.2
            let sp = 24.0 + hash2(i, 202, seed) * 22.0
            let y = (hash2(i, 203, seed) * span + time * sp)
                .truncatingRemainder(dividingBy: span)
            let r = Int(y)
            if r < 0 || r > rows - 1 { continue }
            let len = 3 + Int(hash2(i, 204, seed) * 3)
            var ink = hash2(i, 206, seed) > 0.85
                ? Self.rainNearInk.mix(Self.winCool, 0.28)
                : Self.rainNearInk
            var c = Int((bx + slant * y * cw) / cw)
            // neon light catches the closer rain
            let ndx = Double(c) - plan.neonCell.x
            let ndy = y - plan.neonCell.y
            let dist = (ndx * ndx + ndy * ndy).squareRoot()
            if dist < 15 {
                ink = ink.mix(Self.neonPink, Float((1 - dist / 15) * 0.65))
            }
            let bright = 0.24 + 0.16 * hash2(i, 205, seed)
            for k in 0..<len {
                let rr = r - k
                if rr < 0 { break }
                let g = k == 0 ? sh.slash : sh.bar
                canvas.put(
                    x: c, y: rr,
                    glyph: g, ink: ink,
                    density: Float(bright) * (k == 0 ? 1.0 : 0.65)
                )
                c -= Int(slant.rounded())
            }
        }
    }

    // MARK: - Distant city

    private func farSkyline(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let w = canvas.worldAspect
        var rng = Rand(seed: seed &+ 0x2B7)
        var x = -0.035
        let base = plan.farBaseRow
        var salt: UInt64 = 3

        while x < w + 0.02 {
            let bw = rng.range(0.018, 0.052)
            let hf = rng.range(0.035, 0.150)
            let topRow = base - max(2, Int((hf * Double(rows)).rounded()))
            let bl = max(0, Int((x / cw).rounded()))
            let br = min(cols - 1, Int((x + bw) / cw))
            let hazeMix = 0.20 + 0.55 * rng.unit()
            salt = salt &+ 17

            if br > bl {
                for r in max(0, topRow)...min(rows - 1, base) {
                    for c in bl...br {
                        let n = hash2(c, r, seed &+ salt)
                        let ink = Self.farMass.mix(Self.farMassHi, Float(hazeMix))
                        // sparse faint stipple, never a filled block
                        if n > 0.40 {
                            canvas.put(
                                x: c, y: r,
                                glyph: sh.t(0.02 + 0.30 * hash2(c / 2, r, seed &+ salt &+ 5)),
                                ink: ink, density: 0.05
                            )
                        }
                    }
                }
                // small dim windows
                var r = topRow + 1
                while r < base - 1 {
                    var c = bl + 1
                    while c < br {
                        if hash2(c &+ 7, r &+ 3, seed &+ salt) > 0.88 {
                            canvas.put(x: c, y: r, glyph: sh.dot, ink: Self.farWin, density: 0.2)
                        }
                        c += 2
                    }
                    r += 2
                }
            }
            x += bw + rng.range(0.002, 0.012)
        }
    }

    // MARK: - Near skyline

    private func midSkyline(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        for b in plan.mid {
            drawBuilding(sh: sh, b: b, time: time, canvas: &canvas)
        }
        if plan.spire >= 0 {
            drawSpire(sh: sh, b: plan.mid[plan.spire], time: time, canvas: &canvas)
        }
        if plan.billboard >= 0 {
            drawBillboard(sh: sh, b: plan.mid[plan.billboard], canvas: &canvas)
        }
        if plan.neon >= 0 {
            drawNeon(sh: sh, plan: plan, time: time, canvas: &canvas)
        }
    }

    @inline(__always)
    private func windowLit(_ c: Int, _ r: Int, lit: Double, salt: UInt64, time: Double) -> Bool {
        let h = hash2(c, r, salt)
        let period = 22.0 + 66.0 * hash2(r &+ 3, c &+ 5, salt &+ 7)
        let slot = floor((time + h * period) / period)
        let v = hash2(Int(slot) &* 131 &+ 7, c &* 71 &+ r &* 37, salt &+ 11)
        return v < lit * (0.55 + 0.95 * h)
    }

    private func drawBuilding(sh: Shades, b: Building, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let left = max(0, b.left)
        let right = min(cols - 1, b.left + b.width - 1)
        let top = max(0, b.top)
        let base = min(rows - 1, b.base)
        guard right > left, base > top else { return }

        for r in top...base {
            let isTop = r == top
            for c in left...right {
                if c == left || c == right {
                    if isTop {
                        let g = c == left ? sh.bracketL : sh.bracketR
                        canvas.put(x: c, y: r, glyph: g, ink: Self.midEdge, density: 0.34)
                    } else {
                        canvas.put(x: c, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.55), density: 0.26)
                    }
                } else if isTop {
                    canvas.put(x: c, y: r, glyph: sh.underscore, ink: Self.midEdge.scaled(0.9), density: 0.32)
                } else {
                    // faint mass texture: no letters, barely above the sky
                    let n = hash2(c / 2, r, seed &+ b.salt)
                    if n > 0.34 {
                        let shade = Float(0.55 + 0.45 * hash2(c, r, seed &+ b.salt &+ 3))
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.t(0.02 + 0.26 * n),
                            ink: Self.midMass.mix(Self.midMassHi, Float(b.skin)).scaled(shade),
                            density: 0.045
                        )
                    }
                }
            }
        }

        // stepped setback near the roof
        if b.stepped && b.width > 10 {
            let inset = max(1, b.width / 4)
            let innerLeft = left + inset
            let innerRight = right - inset
            let sTop = max(0, top - max(1, Int(Double(rows) * 0.035)))
            for r in sTop..<top where innerRight >= innerLeft {
                for c in innerLeft...innerRight {
                    let n = hash2(c, r, seed &+ b.salt &+ 5)
                    if n > 0.34 {
                        canvas.put(
                            x: c, y: r, glyph: sh.t(0.02 + 0.24 * n),
                            ink: Self.midMass.mix(Self.midMassHi, Float(b.skin)),
                            density: 0.045
                        )
                    }
                }
                canvas.put(x: innerLeft, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.45), density: 0.24)
                canvas.put(x: innerRight, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.45), density: 0.24)
            }
            if innerRight >= innerLeft {
                for c in innerLeft...innerRight {
                    canvas.put(x: c, y: sTop, glyph: sh.underscore, ink: Self.midEdge.scaled(0.7), density: 0.3)
                }
            }
        }

        // small rooftop clutter: a stair head or a mast
        if !b.stepped && b.width >= 10 {
            let kind = hash2(b.left, 3, seed &+ b.salt)
            if kind > 0.62 {
                let boxW = 3 + Int(kind * 3)
                let boxLeft = left + 2 + Int(kind * Double(max(1, b.width - boxW - 4)))
                let boxTop = max(0, top - 2)
                for r in boxTop..<top {
                    for c in boxLeft...(boxLeft + boxW) {
                        let n = hash2(c, r, seed &+ b.salt &+ 9)
                        canvas.put(
                            x: c, y: r, glyph: sh.t(0.05 + 0.25 * n),
                            ink: Self.midMass.mix(Self.midMassHi, Float(b.skin)),
                            density: 0.05
                        )
                    }
                    canvas.put(x: boxLeft, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.45), density: 0.22)
                    canvas.put(x: boxLeft + boxW, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.45), density: 0.22)
                }
            } else if kind > 0.45 {
                let mastX = left + 2 + Int(kind * Double(b.width - 4))
                let mastTop = max(0, top - 1 - Int(kind * 4))
                for r in mastTop..<top {
                    canvas.put(x: mastX, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.4), density: 0.2)
                }
            }
        }

        // windows: the only bright marks on the mass
        guard b.width >= 5 else { return }
        var r = top + 2 + b.winY
        while r < base - 1 {
            var c = left + 2 + b.winX
            while c < right - 1 {
                if windowLit(c, r, lit: b.lit, salt: seed &+ b.salt, time: time) {
                    let cool = hash2(c &+ 21, r &+ 33, seed &+ b.salt) < 0.07
                    if cool {
                        let p = Double(c) * 1.7 + Double(r) * 0.9
                        let fl = 0.62 + 0.2 * sin(time * 2.7 + p) + 0.18 * sin(time * 6.3 + p * 2)
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.t(0.55), ink: Self.winCool,
                            density: Float(0.55 + 0.45 * fl)
                        )
                    } else {
                        let w = hash2(c &+ 3, r &+ 9, seed &+ b.salt)
                        let ink = w > 0.45 ? Self.winAmber : Self.winAmberDeep
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.t(0.60 + 0.35 * w), ink: ink,
                            density: Float(0.78 + 0.22 * w)
                        )
                    }
                } else if hash2(c &+ 13, r &+ 5, seed &+ b.salt) > 0.62 {
                    canvas.put(x: c, y: r, glyph: sh.dot, ink: Self.midMass, density: 0.04)
                }
                c += 2
            }
            r += 2
        }
    }

    private func drawSpire(sh: Shades, b: Building, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let cx = b.left + b.width / 2
        let top = b.top
        guard top > 3, cx > 1, cx < cols - 2 else { return }

        let tiers = 4
        for k in 1...tiers {
            let half = max(0, tiers - k)
            let r = top - k
            if r < 0 { break }
            if half == 0 {
                canvas.put(x: cx, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.7), density: 0.28)
                continue
            }
            canvas.put(x: cx - half, y: r, glyph: sh.slash, ink: Self.midEdge.scaled(0.7), density: 0.28)
            canvas.put(x: cx + half, y: r, glyph: sh.backslash, ink: Self.midEdge.scaled(0.7), density: 0.28)
            if half > 1 {
                for c in (cx - half + 1)...(cx + half - 1) {
                    canvas.put(x: c, y: r, glyph: sh.t(0.1), ink: Self.midMass, density: 0.04)
                }
            }
        }

        var r = top - tiers - 1
        let mastTop = max(1, r - 2)
        while r >= mastTop {
            canvas.put(x: cx, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.7), density: 0.28)
            r -= 1
        }

        // red aircraft light, slow blink
        let blink = smoothstep(0.40, 0.70, 0.5 + 0.5 * sin(time * 1.1 - 0.7))
        let beaconRow = max(0, mastTop - 1)
        canvas.put(
            x: cx, y: beaconRow,
            glyph: sh.t(0.8), ink: Self.beacon,
            density: Float(0.12 + 0.85 * blink)
        )
        if blink > 0.4 {
            canvas.put(x: cx - 1, y: beaconRow, glyph: sh.dot, ink: Self.beacon, density: Float(0.2 * blink))
            canvas.put(x: cx + 1, y: beaconRow, glyph: sh.dot, ink: Self.beacon, density: Float(0.2 * blink))
        }
    }

    private func drawBillboard(sh: Shades, b: Building, canvas: inout GlyphCanvas) {
        let rows = canvas.rows
        let bw = min(b.width - 2, 16)
        guard bw >= 8 else { return }
        let left = b.left + (b.width - bw) / 2
        let right = left + bw - 1
        let hgt = max(3, Int(Double(rows) * 0.075))
        let bottom = b.top - 2
        let top = max(0, bottom - hgt)

        for r in top...bottom {
            canvas.put(x: left, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.6), density: 0.26)
            canvas.put(x: right, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.6), density: 0.26)
        }
        for c in left...right {
            canvas.put(x: c, y: top, glyph: sh.underscore, ink: Self.midEdge.scaled(0.8), density: 0.3)
            canvas.put(x: c, y: bottom, glyph: sh.dash, ink: Self.midEdge.scaled(0.4), density: 0.22)
        }
        var r = bottom + 1
        while r < b.top + 1 {
            canvas.put(x: left + 2, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.4), density: 0.24)
            canvas.put(x: right - 2, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.4), density: 0.24)
            r += 1
        }
    }

    private func drawNeon(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        guard plan.neon >= 0 else { return }
        let left = plan.signCol
        let top = plan.signTopRow
        let width = plan.signWidth
        let bottom = top + 4
        let right = left + width - 1

        // buzz: one letter drops out for a heartbeat
        let word: [Character] = ["M", "O", "J", "O"]
        let cycle = 6.5
        let cn = Int(floor(time / cycle))
        let ph = time - Double(cn) * cycle
        let buzzStart = hash2(cn, 41, seed) * (cycle - 0.6)
        var dimLetter = -1
        if ph >= buzzStart && ph < buzzStart + 0.11 {
            dimLetter = Int(hash2(cn, 42, seed) * Double(word.count))
        }

        // halo, so the sign breathes over the rain
        for r in top...bottom {
            canvas.put(x: left - 1, y: r, glyph: sh.t(0.1), ink: Self.neonPink, density: 0.06)
            canvas.put(x: right + 1, y: r, glyph: sh.t(0.1), ink: Self.neonPink, density: 0.06)
        }

        for r in top...bottom {
            canvas.put(x: left, y: r, glyph: sh.bar, ink: Self.neonFrame, density: 0.30)
            canvas.put(x: right, y: r, glyph: sh.bar, ink: Self.neonFrame, density: 0.30)
        }
        for c in left...right {
            canvas.put(x: c, y: top, glyph: sh.underscore, ink: Self.neonFrame, density: 0.34)
            canvas.put(x: c, y: bottom, glyph: sh.dash, ink: Self.neonFrame, density: 0.34)
        }

        let textStart = left + max(1, (width - word.count) / 2)
        for (i, ch) in word.enumerated() {
            let dim = i == dimLetter
            canvas.put(
                x: textStart + i, y: top + 2,
                glyph: sh.letter(ch),
                ink: dim ? Self.neonFrame : Self.neonPink,
                density: dim ? 0.18 : 1.0
            )
        }
        canvas.put(x: left + 1, y: top + 3, glyph: sh.t(0.5), ink: Self.neonTeal, density: 0.45)

        // legs down to the roof
        var r = bottom + 1
        while r <= plan.signAnchor {
            canvas.put(x: left + 1, y: r, glyph: sh.bar, ink: Self.neonFrame, density: 0.26)
            canvas.put(x: right - 1, y: r, glyph: sh.bar, ink: Self.neonFrame, density: 0.26)
            r += 1
        }
    }

    private func antenna(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cx = min(cols - 2, Int((0.90 * Double(cols)).rounded()))
        let bottom = plan.capRow + 1
        let top = max(1, Int((0.28 * Double(rows)).rounded()))

        var r = bottom
        while r >= top {
            canvas.put(x: cx, y: r, glyph: sh.bar, ink: Self.rimLight.scaled(0.5), density: 0.22)
            r -= 1
        }
        for k in 0..<3 {
            let rr = top + Int(Double(rows) * 0.05) * k + Int(Double(rows) * 0.02)
            let halfW = 3 - k
            for c in (cx - halfW)...(cx + halfW) where c != cx {
                canvas.put(x: c, y: rr, glyph: sh.dash, ink: Self.rimLight.scaled(0.4), density: 0.16)
            }
        }
        for k in 0..<5 {
            canvas.put(x: cx - k, y: bottom - k, glyph: sh.t(0.3), ink: Self.rimLight.scaled(0.25), density: 0.09)
            canvas.put(x: cx + k, y: bottom - k, glyph: sh.t(0.3), ink: Self.rimLight.scaled(0.25), density: 0.09)
        }
    }

    // MARK: - Ledge and deck

    private func ledge(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cap = plan.capRow
        let face = plan.faceRow

        // ledge cap: the brightest line in the foreground, lit from the city
        for c in 0..<cols {
            let n = hash2(c, 3, seed &+ 23)
            let ink = Self.rimLight.mix(Self.parapetTex, Float(0.30 + 0.30 * n))
            canvas.put(x: c, y: cap, glyph: sh.underscore, ink: ink, density: 0.38)
        }

        // parapet face: near black, brick seams catching a little light
        if face > cap {
            for r in (cap + 1)...face {
                for c in 0..<cols {
                    let n = hash2(c / 2, r, seed &+ 41)
                    if (c + 3) % 9 == 0 {
                        canvas.put(x: c, y: r, glyph: sh.bar, ink: Self.parapetSeam, density: 0.13)
                        continue
                    }
                    if r == face {
                        canvas.put(x: c, y: r, glyph: sh.t(0.25 + 0.25 * n), ink: Self.wetSheen, density: 0.10)
                        continue
                    }
                    canvas.put(
                        x: c, y: r,
                        glyph: sh.t(0.02 + 0.30 * n),
                        ink: Self.parapetDark.mix(Self.parapetTex, Float(n)),
                        density: 0.05
                    )
                }
            }
        }

        // roof deck: dark wet asphalt, with standing water catching the city
        let deckTop = face + 1
        if deckTop < rows {
            for r in deckTop..<rows {
                let near = Double(r - deckTop) / Double(max(1, rows - deckTop))
                for c in 0..<cols {
                    let n = hash2(c, r, seed &+ 53)
                    if n > 0.88 {
                        canvas.put(
                            x: c, y: r, glyph: sh.t(0.10 + 0.22 * n),
                            ink: Self.wetSheen, density: Float(0.10 + 0.06 * near)
                        )
                    } else if n > 0.72 {
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.t(0.02 + 0.22 * n),
                            ink: Self.roofDark.mix(Self.roofTex, Float(n)), density: 0.04
                        )
                    }
                }
            }
            // long wet streaks near the parapet, and the tower's legs smeared
            // down the deck, so the foreground is not a flat void
            for k in 0..<5 {
                let r = deckTop + Int(hash2(k, 13, seed &+ 59) * 2)
                guard r < rows else { continue }
                let len = 4 + Int(hash2(k, 14, seed &+ 57) * 6)
                let start = Int(hash2(k, 15, seed &+ 61) * Double(cols))
                let bright = 0.09 + 0.07 * hash2(k, 16, seed &+ 63)
                for c in start..<min(cols, start + len) {
                    let fade = 1.0 - Double(c - start) / Double(max(1, len))
                    canvas.put(
                        x: c, y: r, glyph: sh.dash,
                        ink: Self.wetSheen.mix(Self.rimLight, Float(0.30 * fade)),
                        density: Float(bright * (0.5 + 0.5 * fade))
                    )
                }
            }
            for (i, off) in [-(plan.towerHalf - 2), plan.towerHalf - 2].enumerated() {
                let c = plan.towerCentre + off
                guard c >= 0, c < cols else { continue }
                let warm = i == 1
                for r in deckTop..<rows {
                    let f = Double(r - deckTop) / Double(max(1, rows - deckTop))
                    let n = hash2(c, r, seed &+ 67)
                    if n < 0.38 { continue }
                    canvas.put(
                        x: c, y: r,
                        glyph: r % 2 == 0 ? sh.bar : sh.quote,
                        ink: warm ? Self.towerRimDim : Self.wetSheen,
                        density: Float((0.18 - 0.10 * f) * (0.45 + 0.55 * n))
                    )
                }
            }
        }
    }

    // MARK: - Near roof furniture

    /// The water tower: the anchor of the foreground. A wide barrel of vertical
    /// staves closed by two hoops, a conical roof that meets at a point with a
    /// finial, four straight legs with an X brace, and a ladder up the side. The
    /// body is dark but a clear step above the sky; the city rim-lights its
    /// right side.
    private func waterTower(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let cx = plan.towerCentre
        let half = plan.towerHalf
        let apex = plan.towerApex
        let top = plan.towerTop
        let bottom = plan.towerBottom
        let feet = plan.towerFeet
        guard half >= 3, apex >= 1, top > apex + 1, bottom > top, feet > bottom else { return }
        guard cx - half - 4 >= 0, cx + half + 2 < cols else { return }

        let legOuter = max(2, half - 2)
        let legInner = max(1, half / 3)

        // ---- legs: two near, two further back, so the frame reads as four
        for r in (bottom + 1)...feet {
            let back = Self.towerBodyLow.mix(Self.towerBody, 0.5)
            canvas.put(x: cx - legInner, y: r, glyph: sh.bar, ink: back, density: 0.15)
            canvas.put(x: cx + legInner, y: r, glyph: sh.bar, ink: back, density: 0.15)
            canvas.put(
                x: cx - legOuter, y: r, glyph: sh.bar,
                ink: Self.towerLegInk.mix(Self.towerCool, 0.28), density: 0.24
            )
            canvas.put(
                x: cx + legOuter, y: r, glyph: sh.bar,
                ink: Self.towerLegInk.mix(Self.towerRim, 0.45), density: 0.34
            )
        }

        // X brace between the near legs, plus a tie just above the deck. The
        // run is filled cell by cell so the diagonals read as strokes, not dots.
        let braceTop = bottom + 2
        let braceRun = max(2, (feet - bottom) / 2)
        let braceBottom = min(feet - 1, braceTop + braceRun)
        if braceBottom > braceTop {
            let span = braceBottom - braceTop
            let wide = legOuter * 2
            var lCol = cx - legOuter
            var rCol = cx + legOuter
            for k in 0...span {
                let r = braceTop + k
                let off = Int((Double(k) / Double(span) * Double(wide)).rounded())
                let lTarget = cx - legOuter + off
                let rTarget = cx + legOuter - off
                var c = lCol
                let lStep = lTarget >= lCol ? 1 : -1
                while true {
                    canvas.put(x: c, y: r, glyph: sh.backslash, ink: Self.towerRimDim, density: 0.19)
                    if c == lTarget { break }
                    c += lStep
                }
                c = rCol
                let rStep = rTarget >= rCol ? 1 : -1
                while true {
                    canvas.put(x: c, y: r, glyph: sh.slash, ink: Self.towerRimDim, density: 0.19)
                    if c == rTarget { break }
                    c += rStep
                }
                lCol = lTarget
                rCol = rTarget
            }
        }
        if feet - 1 > braceTop {
            for c in (cx - legOuter)...(cx + legOuter) {
                canvas.put(x: c, y: feet - 1, glyph: sh.dash, ink: Self.towerRimDim, density: 0.15)
            }
        }

        // ---- barrel: staves, two hoops, an overhanging eave
        @inline(__always) func inset(_ r: Int) -> Int {
            (r == top || r == bottom) ? 1 : 0
        }
        for r in top...bottom {
            let edge = max(1, half - inset(r))
            for c in (cx - edge)...(cx + edge) {
                let dc = Double(c - cx) / Double(max(1, half))
                var ink = Self.towerBody.mix(Self.towerBodyLow, Float(0.20 + 0.45 * abs(dc)))
                var g = sh.t(0.30 + 0.10 * hash2(c, r, seed &+ 37))
                var d: Float = 0.13
                if (c - cx) % 2 == 0 {
                    g = sh.bar
                    ink = Self.towerStaveInk
                    d = 0.20
                }
                canvas.put(x: c, y: r, glyph: g, ink: ink, density: d)
            }
        }
        for c in (cx - half + 1)...(cx + half - 1) {
            canvas.put(x: c, y: bottom, glyph: sh.underscore, ink: Self.towerBodyLow, density: 0.15)
        }
        for hr in [top + 1, bottom - 1] where hr > top && hr < bottom {
            for c in (cx - half)...(cx + half) {
                let rim = c == cx - half || c == cx + half
                canvas.put(
                    x: c, y: hr, glyph: sh.dash,
                    ink: rim ? Self.towerHoop.mix(Self.towerRim, 0.45) : Self.towerHoop,
                    density: rim ? 0.34 : 0.26
                )
            }
        }

        // ---- conical roof: `/` left, `\` right, meeting at a point
        let roofSpan = top - 1 - apex
        for r in apex...(top - 1) {
            let k = roofSpan <= 0 ? 1.0 : Double(r - apex) / Double(roofSpan)
            let hw = Int((Double(half + 1) * k).rounded())
            if hw <= 0 {
                canvas.put(x: cx, y: r, glyph: sh.caret, ink: Self.towerRim, density: 0.44)
                continue
            }
            canvas.put(x: cx - hw, y: r, glyph: sh.slash, ink: Self.towerCool, density: 0.32)
            canvas.put(x: cx + hw, y: r, glyph: sh.backslash, ink: Self.towerRim, density: 0.46)
            if hw > 1 {
                for c in (cx - hw + 1)...(cx + hw - 1) {
                    let dc = Double(c - cx) / Double(max(1, half + 1))
                    canvas.put(
                        x: c, y: r, glyph: sh.t(0.26),
                        ink: Self.towerBodyLow.mix(Self.towerBody, Float(0.55 - 0.45 * dc)),
                        density: 0.11
                    )
                }
            }
        }
        // finial on the point
        canvas.put(x: cx, y: apex - 1, glyph: sh.quote, ink: Self.towerHoop, density: 0.32)

        // ---- rim light: warm down the right side (the city), cool on the left
        for r in top...bottom {
            let edge = half - inset(r)
            canvas.put(x: cx + edge, y: r, glyph: sh.t(0.55), ink: Self.towerRim, density: 0.46)
            canvas.put(x: cx - edge, y: r, glyph: sh.t(0.42), ink: Self.towerCool, density: 0.30)
        }

        // ---- ladder up the left shoulder, against the sky
        let ladX = cx - half - 3
        let ladTop = apex + 2
        if ladX >= 0, feet - 1 > ladTop {
            for r in ladTop...(feet - 1) {
                canvas.put(x: ladX, y: r, glyph: sh.bar, ink: Self.towerHoop.mix(Self.towerBodyLow, 0.4), density: 0.20)
                canvas.put(x: ladX + 2, y: r, glyph: sh.bar, ink: Self.towerHoop.mix(Self.towerBodyLow, 0.4), density: 0.20)
                if r % 2 == 0 {
                    canvas.put(x: ladX + 1, y: r, glyph: sh.dash, ink: Self.towerRimDim, density: 0.17)
                }
            }
        }
    }

    private func acUnits(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let deckTop = plan.faceRow + 1

        let boxes: [(Int, Int, Int)] = [
            (Int(Double(cols) * 0.66), 18, rows - 7),
            (Int(Double(cols) * 0.86), 11, rows - 5),
        ]

        for (leftEdge, wide, rawTop) in boxes {
            let left = max(0, min(cols - wide - 1, leftEdge))
            let right = left + wide - 1
            let top = max(deckTop, rawTop)
            guard right > left, top < rows - 1 else { continue }

            for r in top..<rows {
                for c in left...right {
                    let n = hash2(c, r, seed &+ 67)
                    var ink = Self.roofDark.mix(Self.parapetTex, Float(n * 0.6))
                    var g = sh.t(0.55)
                    var d = 0.09
                    if r == top {
                        ink = Self.rimLight.mix(Self.parapetTex, 0.28)
                        g = sh.underscore
                        d = 0.38
                    } else if c == left || c == right {
                        ink = Self.parapetSeam.mix(Self.rimLight, 0.28)
                        g = sh.bar
                        d = 0.30
                    } else if (r - top) % 2 == 1 {
                        ink = Self.parapetTex
                        g = sh.dash
                        d = 0.13
                    }
                    canvas.put(x: c, y: r, glyph: g, ink: ink, density: Float(d))
                }
            }

            // fan grille on the front face
            let fx = left + wide / 2
            let fy = top + 2
            if fy < rows {
                canvas.put(x: fx - 2, y: fy, glyph: sh.bracketL, ink: Self.rimLight.scaled(0.5), density: 0.18)
                canvas.put(x: fx - 1, y: fy, glyph: sh.dash, ink: Self.rimLight.scaled(0.5), density: 0.18)
                canvas.put(x: fx, y: fy, glyph: sh.t(0.5), ink: Self.rimLight.scaled(0.55), density: 0.22)
                canvas.put(x: fx + 1, y: fy, glyph: sh.dash, ink: Self.rimLight.scaled(0.5), density: 0.18)
                canvas.put(x: fx + 2, y: fy, glyph: sh.bracketR, ink: Self.rimLight.scaled(0.5), density: 0.18)
            }
        }
    }

    // MARK: - Cat

    /// The cat on the ledge, next to the tower: a sitting profile about six rows
    /// tall — pointed ears, a round head with two glints, a pear of a body and a
    /// tail curled along the ledge that flicks slowly. Dark fill with a pale rim
    /// down its back, so the silhouette reads against the skyline.
    private func cat(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let c0 = plan.catCol
        let base = plan.capRow
        let w = 10
        let hgt = 6
        guard base > 14, c0 >= 1, c0 + w < cols - 1 else { return }

        // ear twitch: rare and short
        let twitchCycle = 8.0 + hash2(0, 71, seed) * 6.0
        let tc = Int(floor(time / twitchCycle))
        let tp = time - Double(tc) * twitchCycle
        let twitchAt = hash2(tc, 72, seed) * (twitchCycle - 0.8)
        let twitch = tp >= twitchAt && tp < twitchAt + 0.45
        let twitchRight = hash2(tc, 73, seed) > 0.5

        // blink: every 10 s or so, brief and dark
        let blinkCycle = 10.0 + hash2(1, 74, seed) * 3.0
        let bc = Int(floor(time / blinkCycle))
        let bp = time - Double(bc) * blinkCycle
        let blinkAt = hash2(bc, 75, seed) * (blinkCycle - 0.4)
        let blinking = bp >= blinkAt && bp < blinkAt + 0.22

        // tail flick: slow, one cell of travel
        let flick = sin(time * 0.52 + 0.6) * 0.6 + sin(time * 0.23 + 2.1) * 0.4
        let tipRow = 4 - Int(((flick + 1.0) * 0.5).rounded())

        var grid = [UInt8](repeating: 0, count: w * hgt)   // 0 empty, 1 fill, 2 ear, 3 eye
        func set(_ c: Int, _ r: Int, _ v: UInt8) {
            guard c >= 0, c < w, r >= 0, r < hgt else { return }
            grid[r * w + c] = v
        }
        // sitting profile, facing the city: ears, head, muzzle, chest, pear body
        let mask: [String] = [
            ".e...e....",
            ".*****....",
            "**y*y*....",
            "..****....",
            ".******...",
            ".******...",
        ]
        for (r, line) in mask.enumerated() {
            for (c, ch) in line.enumerated() {
                switch ch {
                case "e": set(c, r, 2)
                case "y": set(c, r, 3)
                case "*": set(c, r, 1)
                default: break
                }
            }
        }
        // tail: out along the ledge from the haunch, then a slow curl and flick
        set(7, 5, 1)
        set(8, 5, 1)
        set(8, 4, 1)
        set(8, tipRow, 1)

        for r in 0..<hgt {
            for c in 0..<w {
                let v = grid[r * w + c]
                guard v != 0 else { continue }
                let x = c0 + c
                let y = base - (hgt - 1) + r
                if v == 2 {
                    // ear tip against the sky
                    canvas.put(x: x, y: y, glyph: sh.caret, ink: Self.catRim, density: 0.50)
                    continue
                }
                // solid dark fill, one step above the sky, faintly textured
                let n = hash2(x, y, seed &+ 79)
                canvas.put(x: x, y: y, glyph: sh.t(0.74 + 0.22 * n), ink: Self.catInk, density: 0.34)
            }
        }

        // pale rim: a thin lit line just outside the back, where the city light
        // falls, so the silhouette separates from the skyline behind it
        for r in 0..<hgt {
            for c in 0..<w {
                guard grid[r * w + c] != 0 else { continue }
                let x = c0 + c
                let y = base - (hgt - 1) + r
                let upEmpty = r > 0 && grid[(r - 1) * w + c] == 0
                let rightEmpty = c < w - 1 && grid[r * w + c + 1] == 0
                if upEmpty {
                    canvas.put(x: x, y: y - 1, glyph: sh.quote, ink: Self.catRim, density: 0.46)
                }
                if rightEmpty {
                    canvas.put(x: x + 1, y: y, glyph: sh.quote, ink: Self.catRim, density: 0.42)
                }
            }
        }

        // eyes: two glints, dark for the blink
        for r in 0..<hgt {
            for c in 0..<w where grid[r * w + c] == 3 {
                let x = c0 + c
                let y = base - (hgt - 1) + r
                if blinking {
                    canvas.put(x: x, y: y, glyph: sh.t(0.50), ink: Self.catInk, density: 0.34)
                } else {
                    canvas.put(x: x, y: y, glyph: sh.t(0.82), ink: Self.eyeInk, density: 1.0)
                }
            }
        }

        // the twitching ear lifts a tip for a heartbeat
        if twitch {
            canvas.put(
                x: c0 + (twitchRight ? 5 : 1), y: base - hgt,
                glyph: sh.caret, ink: Self.catRim, density: 0.44
            )
        }
    }

    // MARK: - Water

    /// A puddle on the deck that catches the neon and the lit windows as broken,
    /// shimmering vertical streaks hanging directly under their sources, with
    /// ripple rings spreading across the water.
    private func puddle(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let pcx = plan.puddleCol
        let pcy = min(rows - 1, plan.puddleRow)
        let rx = max(6, Int((Double(cols) * 0.105).rounded()))
        let ry = max(2, Int((Double(rows) * 0.075).rounded()))
        let deckTop = min(pcy, plan.faceRow + 1)

        let cLo = max(0, min(cols - 1, pcx - rx))
        let cHi = max(cLo, min(cols - 1, pcx + rx))
        let rLo = max(deckTop, pcy - ry)
        let rHi = min(rows - 1, pcy + ry)

        @inline(__always) func inWater(_ c: Int, _ r: Int) -> Bool {
            let dx = Double(c - pcx) / Double(rx)
            let dy = Double(r - pcy) / Double(ry)
            return dx * dx + dy * dy <= 1.0
        }

        // the water itself: a solid, slightly lighter pool, so it reads as a
        // shape on the dark asphalt
        for r in rLo...rHi {
            for c in cLo...cHi where inWater(c, r) {
                let dx = Double(c - pcx) / Double(rx)
                let dy = Double(r - pcy) / Double(ry)
                let dd = dx * dx + dy * dy
                let n = hash2(c, r, seed &+ 71)
                var ink = Self.waterInk.mix(Self.wetSheen, Float(0.32 + 0.52 * (1 - dd)))
                if n > 0.86 { ink = ink.mix(Self.rimLight, 0.18) }
                canvas.put(x: c, y: r, glyph: sh.t(0.18 + 0.14 * n), ink: ink, density: 0.12)
            }
        }

        // a ragged rim just outside the water, so the pool does not read as a
        // drawn ellipse on the asphalt
        for c in cLo...cHi {
            let dx = Double(c - pcx) / Double(rx)
            guard abs(dx) < 1 else { continue }
            let h = Double(ry) * (1 - dx * dx).squareRoot()
            let step = Int(h.rounded(.up))
            let jitter = Int((hash2(c, 5, seed &+ 89) * 3).rounded()) - 1
            let g: UInt8 = abs(dx) > 0.84 ? sh.dash : sh.quote
            let rimInk = Self.wetSheen.mix(Self.rimLight, 0.45)
            for r in [pcy - step + jitter, pcy + step + jitter] {
                guard r >= 0, r < rows, !inWater(c, r) else { continue }
                canvas.put(x: c, y: r, glyph: g, ink: rimInk, density: 0.24)
            }
        }

        // ripple rings, spreading and fading (under the reflections, so a ring
        // never cuts a reflection in half)
        for i in 0..<3 {
            let period = 2.6 + hash2(i, 81, seed) * 2.0
            let ph = ((time + hash2(i, 82, seed) * period) / period)
                .truncatingRemainder(dividingBy: 1)
            let ox = pcx + Int((hash2(i, 83, seed) - 0.5) * 1.2 * Double(rx))
            let oy = pcy + Int((hash2(i, 84, seed) - 0.5) * Double(ry))
            let rad = 0.22 + ph * 0.72
            let steps = max(12, Int(Double(rx) * 1.6))
            for s in 0..<steps {
                let a = Double(s) / Double(steps) * 2 * Double.pi
                let c = ox + Int((cos(a) * rad * Double(rx)).rounded())
                let r = oy + Int((sin(a) * rad * Double(ry)).rounded())
                guard r >= rLo, r <= rHi, c >= 0, c < cols else { continue }
                let g = s % 2 == 0 ? sh.quote : sh.dot
                canvas.put(
                    x: c, y: r, glyph: g,
                    ink: Self.wetSheen.mix(Self.rimLight, 0.45),
                    density: Float(0.20 * (1 - ph))
                )
            }
        }

        // ---- reflections, each one under its own source
        var sources: [(col: Int, ink: Ink, strength: Double)] = []
        if plan.neon >= 0 {
            let l = plan.signCol
            let w = plan.signWidth
            sources.append((l + w / 2, Self.neonPink, 1.00))
            sources.append((l + w / 2 - 2, Self.neonPink, 0.72))
            sources.append((l + 1, Self.neonPink, 0.80))
            sources.append((l + w - 2, Self.neonPink, 0.66))
        }
        // amber streaks under the buildings' windows. The columns are picked
        // statically, so a window switching off dims its streak slowly instead of
        // popping it in and out of the water.
        let pinkCols = sources.map { $0.col }
        var windowCols: [Int] = []
        for b in plan.mid where b.width >= 5 {
            guard b.left <= cHi, b.left + b.width >= cLo else { continue }
            var c = b.left + 2 + b.winX
            while c < b.left + b.width - 1 && windowCols.count < 3 {
                if c >= cLo, c <= cHi, !pinkCols.contains(where: { abs($0 - c) <= 1 }) {
                    windowCols.append(c)
                }
                c += 2
            }
            if windowCols.count >= 3 { break }
        }
        if windowCols.isEmpty {
            for b in plan.mid where b.width >= 5 {
                guard b.left <= cHi, b.left + b.width >= cLo else { continue }
                let c = min(cHi, max(cLo, b.left + b.width / 2))
                if !windowCols.contains(c) { windowCols.append(c) }
                if windowCols.count >= 2 { break }
            }
        }
        for (i, wc) in windowCols.enumerated() {
            let drift = 0.5 + 0.5 * sin(time * 0.17 + Double(wc) * 0.9)
            sources.append((
                wc,
                i % 2 == 0 ? Self.winAmber : Self.winAmberDeep,
                0.62 + 0.24 * drift
            ))
        }

        for (col, ink, strength) in sources {
            guard col >= cLo, col <= cHi else { continue }
            let top = max(deckTop, rLo - 2)
            for r in top...rHi {
                let wet = inWater(col, r)
                if !wet && r > pcy { continue }
                let deckFade = wet ? 1.0 : max(0.0, 1.0 - Double(pcy - r) / 3.0)
                if deckFade <= 0.02 { continue }
                let gap = hash2(col &+ 5, r &+ 19, seed &+ 101)
                if gap < 0.22 { continue }
                let shimmer = 0.5 + 0.5 * sin(time * 2.6 + Double(r) * 1.9 + Double(col) * 0.55)
                let d = strength * (0.26 + 0.62 * shimmer) * deckFade
                if d < 0.03 { continue }
                canvas.put(
                    x: col, y: r,
                    glyph: sh.bar, ink: ink,
                    density: Float(d)
                )
            }
            // a broken second sliver, so the reflection never reads as a bar
            if col + 1 <= cHi {
                for r in top...rHi {
                    let wet = inWater(col + 1, r)
                    if !wet && r > pcy { continue }
                    let fade = wet ? 1.0 : max(0.0, 1.0 - Double(pcy - r) / 3.0)
                    if fade <= 0.02 { continue }
                    if hash2(col &+ 31, r &+ 43, seed &+ 103) < 0.48 { continue }
                    let shimmer = 0.5 + 0.5 * sin(time * 3.3 + Double(r) * 2.4 + Double(col) * 0.9)
                    let d = strength * 0.44 * shimmer * fade
                    if d < 0.03 { continue }
                    canvas.put(
                        x: col + 1, y: r,
                        glyph: sh.bar, ink: ink,
                        density: Float(d)
                    )
                }
            }
        }
    }

    private func splashes(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let cap = plan.capRow
        let count = max(6, cols / 12)
        for i in 0..<count {
            let period = 1.5 + hash2(i, 61, seed) * 2.2
            let t = ((time + hash2(i, 62, seed) * period) / period)
                .truncatingRemainder(dividingBy: 1)
            if t > 0.22 { continue }
            let c = Int(hash2(i, 63, seed) * Double(cols))
            let p = t / 0.22
            let g: UInt8 = p < 0.35 ? sh.dot : (p < 0.72 ? sh.quote : sh.caret)
            let up = p > 0.45 ? 1 : 0
            canvas.put(x: c, y: cap - 1 - up, glyph: g, ink: Self.rimLight, density: 0.2)
        }

        // splashes on the water tower roof
        let apex = plan.towerApex
        let top = plan.towerTop
        let cx = plan.towerCentre
        let half = plan.towerHalf
        for i in 0..<5 {
            let period = 1.2 + hash2(i, 65, seed) * 1.6
            let t = ((time + hash2(i, 66, seed) * period) / period)
                .truncatingRemainder(dividingBy: 1)
            if t > 0.2 { continue }
            let r = apex + Int(hash2(i, 67, seed) * Double(max(1, top - apex)))
            let side = hash2(i, 68, seed) > 0.5 ? 1 : -1
            let hw = Int((Double(half + 1) * Double(r - apex) / Double(max(1, top - apex))).rounded())
            let c = cx + side * max(1, hw)
            let g: UInt8 = t < 0.09 ? sh.dot : sh.quote
            canvas.put(x: c, y: r - 1, glyph: g, ink: Self.rimLight, density: 0.18)
        }
    }
}
