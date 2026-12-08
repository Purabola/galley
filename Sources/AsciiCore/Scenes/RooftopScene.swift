import Foundation

/// A rooftop at 01:30: a layered skyline in the rain, a water tower, and one cat
/// on the ledge.
///
/// Layers, back to front: cloud banks lit from below by the city, a warm haze
/// band hugging the horizon, a hazy far skyline, the near skyline (stepped
/// roofs, a spire with a slow red beacon, rooftop billboards, a neon blade),
/// the water tower and antenna, the parapet with its wet deck, the cat, and the
/// rain — far rain behind the city, near streaks in front of everything.
/// Pure function of (seed, time, canvas size); no stored state.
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
            top: Ink(0x101A2A),
            bottom: Ink(0x070A12),
            light: Ink(r: 0.090, g: 0.058, b: 0.026),
            glowInk: Ink(0xE09040),
            lightCenter: SIMD2(0.52, 0.68),
            lightRadius: 0.80,
            vignette: 0.55
        )
    }

    public var glowStrength: Float { 0.38 }

    // MARK: - Palette

    private static let cloudHigh = Ink(0x2E3846)
    private static let cloudLow = Ink(0x96744F)
    private static let cloudWarm = Ink(0xD0A070)
    private static let flashInk = Ink(0xE8EEF8)

    private static let haze = Ink(0xB29A78)
    private static let hazeWarm = Ink(0xE0B884)

    private static let farBody = Ink(0x080E16)
    private static let farHaze = Ink(0x1B2532)
    private static let farWin = Ink(0xC08848)

    private static let midBody = Ink(0x010203)
    private static let midTex = Ink(0x050810)
    private static let midEdge = Ink(0x64788C)

    private static let winAmber = Ink(0xFFC87A)
    private static let winAmberDeep = Ink(0xD98F44)
    private static let winCool = Ink(0xA6D8FA)

    private static let neonPink = Ink(0xFF6AA8)
    private static let neonFrame = Ink(0x8C3A62)
    private static let neonTeal = Ink(0x54F0CE)
    private static let beacon = Ink(0xF05A48)

    private static let woodDark = Ink(0x020202)
    private static let wood = Ink(0x141010)
    private static let woodRim = Ink(0xA08366)
    private static let woodRimDim = Ink(0x5F4A36)

    private static let parapetDark = Ink(0x020308)
    private static let parapetTex = Ink(0x080C12)
    private static let parapetSeam = Ink(0x1E242E)

    private static let roofDark = Ink(0x020305)
    private static let roofTex = Ink(0x07090E)
    private static let rimLight = Ink(0xA6B6C8)
    private static let wetSheen = Ink(0x33455A)

    private static let rainFarInk = Ink(0x4A5E72)
    private static let rainNearInk = Ink(0xB8CBDF)
    private static let waterInk = Ink(0x0E1620)

    private static let catInk = Ink(0x010203)
    private static let catRim = Ink(0x93A4B8)
    private static let eyeInk = Ink(0xFFD48E)

    // MARK: - Glyphs

    /// Glyph lookups resolved once per frame from the canvas ramp.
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

        /// Light punctuation: cloud and haze stipple.
        let soft: [UInt8]
        /// Crossy letters: distant building texture.
        let far: [UInt8]
        /// Dense letters: solid dark masses such as buildings and wood.
        let heavy: [UInt8]
        /// Window glyphs, round and solid.
        let panes: [UInt8]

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
            func ladder(_ chars: [Character], _ fallbacks: [Double]) -> [UInt8] {
                var out: [UInt8] = []
                out.reserveCapacity(chars.count)
                for (i, c) in chars.enumerated() {
                    out.append(pick(c, fallbacks[min(i, fallbacks.count - 1)]))
                }
                return out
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

            soft = ladder([".", "`", "'", ",", ":", ";"], [0.03, 0.05, 0.04, 0.08, 0.10, 0.13])
            far = ladder(["x", "n", "u", "c", "z", "Y"], [0.60, 0.55, 0.53, 0.56, 0.58, 0.57])
            heavy = ladder(["M", "#", "&", "%", "W", "B", "8", "@"], [0.60, 0.62, 0.64, 0.67, 0.63, 0.68, 0.66, 0.69])
            panes = ladder(["o", "8", "Q", "#", "%", "@"], [0.58, 0.66, 0.47, 0.62, 0.67, 0.69])
        }

        @inline(__always) func d(_ v: Double) -> UInt8 {
            let c = max(0, min(1, v))
            return UInt8(Int((c * Double(max(0, count - 1))).rounded()) + 1)
        }

        @inline(__always) func letter(_ c: Character) -> UInt8 {
            map[c] ?? d(0.86)
        }

        @inline(__always) private func walk(_ ladder: [UInt8], _ v: Double) -> UInt8 {
            let i = Int(max(0, min(1, v)) * Double(ladder.count - 1) + 0.5)
            return ladder[i]
        }

        @inline(__always) func softGlyph(_ v: Double) -> UInt8 { walk(soft, v) }
        @inline(__always) func farGlyph(_ v: Double) -> UInt8 { walk(far, v) }
        @inline(__always) func solid(_ v: Double) -> UInt8 { walk(heavy, v) }
        @inline(__always) func pane(_ v: Double) -> UInt8 { walk(panes, v) }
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
        var midBaseRow: Int
        var signCol: Int
        var signTopRow: Int
        var signWidth: Int
        var signAnchor: Int
        var towerCentre: Int
        var towerHalf: Int
        var towerTop: Int
        var towerBottom: Int
        var towerApex: Int
        var catCol: Int
        var puddleCol: Int
        var puddleRow: Int
        /// Neon centre in cell coordinates, used to tint nearby rain.
        var neonCell: SIMD2<Double>
    }

    private func makePlan(canvas: GlyphCanvas) -> Plan {
        let cols = canvas.cols
        let rows = canvas.rows
        let rowF = Double(rows)

        let capRow = Int((0.795 * rowF).rounded())
        let faceRow = Int((0.862 * rowF).rounded())
        let midBaseRow = capRow
        let farBaseRow = Int((0.718 * rowF).rounded())

        var rng = Rand(seed: seed &+ 0x9E11)
        var list: [Building] = []
        var c = -Int((Double(cols) * 0.04).rounded())
        while c < cols + 3 && list.count < 52 {
            let bw = 9 + Int(rng.unit() * 12)
            let xf = (Double(c) + Double(bw) * 0.5) / Double(cols)
            let minTopFrac: Double
            if xf < 0.30 {
                minTopFrac = 0.80      // the left stays low: tower, cat and sky
            } else if xf < 0.44 {
                minTopFrac = 0.61
            } else {
                minTopFrac = 0.22
            }
            let heightRoll = rng.unit()
            let height: Double
            if heightRoll > 0.82 {
                height = 0.46 + 0.15 * rng.unit()     // a tall tower
            } else if heightRoll > 0.34 {
                height = 0.22 + 0.24 * rng.unit()     // mid block
            } else {
                height = 0.10 + 0.11 * rng.unit()     // low block
            }
            var top = midBaseRow - Int((height * rowF).rounded())
            top = max(top, Int((minTopFrac * rowF).rounded()))
            top = min(top, midBaseRow - 2)
            list.append(Building(
                left: c,
                width: bw,
                top: top,
                base: midBaseRow,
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

        let towerCentre = Int((0.155 * Double(cols)).rounded())
        let towerHalf = max(3, Int((Double(cols) * 0.036).rounded()))
        let towerTop = Int((0.455 * rowF).rounded())
        let towerBottom = Int((0.650 * rowF).rounded())
        let towerApex = towerTop - max(4, Int((0.10 * rowF).rounded()))
        let catCol = min(cols - 12, towerCentre + towerHalf + 4)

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
            midBaseRow: midBaseRow,
            signCol: signCol,
            signTopRow: signTopRow,
            signWidth: signWidth,
            signAnchor: signAnchor,
            towerCentre: towerCentre,
            towerHalf: towerHalf,
            towerTop: towerTop,
            towerBottom: towerBottom,
            towerApex: towerApex,
            catCol: catCol,
            puddleCol: Int((0.45 * Double(cols)).rounded()),
            puddleRow: rows - max(2, Int((0.055 * rowF).rounded())),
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
        waterTower(sh: sh, plan: plan, canvas: &canvas)
        antenna(sh: sh, plan: plan, canvas: &canvas)
        foreground(sh: sh, plan: plan, canvas: &canvas)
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
        let drift = time * 0.012
        let limit = min(rows, plan.farBaseRow + 2)

        for r in 0..<limit {
            let y = (Double(r) + 0.5) * canvas.cellH
            let cloudBand = smoothstep(0.01, 0.10, y) * (1.0 - smoothstep(0.40, 0.56, y))
            // warm haze hugging the horizon, behind the skyline
            let d = (y - 0.715) / 0.105
            let hazeBand = exp(-d * d) * (1.0 - smoothstep(0.74, 0.80, y))
            if cloudBand < 0.03 && hazeBand < 0.03 { continue }
            let litBand = smoothstep(0.06, 0.50, y)

            for c in 0..<cols {
                let x = (Double(c) + 0.5) * cw
                var flashFall = 0.0
                if flash.strength > 0.02 {
                    let dx = (x / w - flash.x) * 2.0
                    flashFall = exp(-dx * dx)
                }

                if cloudBand > 0.03 {
                    let u = x * 3.6 - drift
                    let v = y * 2.3 + drift * 0.20
                    let n = 0.74 * noise2(u, v, seed)
                        + 0.26 * noise2(u * 2.2 + 13.7, v * 2.6 + 5.3, seed &+ 29)
                    let cov = smoothstep(0.64, 0.82, n) * cloudBand
                    if cov > 0.04 {
                        let detail = hash2(c &+ 5, r &+ 3, seed &+ 61)
                        var ink = Self.cloudHigh.mix(Self.cloudLow, Float(0.10 + 0.90 * litBand))
                        ink = ink.mix(Self.cloudWarm, Float(0.45 * cov * litBand))
                        if flashFall > 0.03 && flash.strength > 0.05 {
                            ink = ink.mix(Self.flashInk, Float(min(1.0, flash.strength * flashFall * 1.2)))
                        }
                        let lift = min(1.0, flash.strength * flashFall * 0.9)
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.softGlyph(0.10 + 0.60 * cov + 0.10 * detail + lift * 0.7),
                            ink: ink,
                            density: 0.06 + 0.16 * Float(cov) + Float(lift) * 0.2
                        )
                        continue
                    }
                }

                if hazeBand > 0.03 {
                    let u = x * 2.6 + drift * 0.6
                    let n = 0.62 * noise2(u, y * 3.0, seed &+ 83)
                        + 0.38 * noise2(u * 2.3 + 7.1, y * 6.0 + 1.7, seed &+ 89)
                    let dens = hazeBand * (0.22 + 0.78 * n)
                    if dens > 0.04 {
                        let detail = hash2(c &+ 11, r &+ 7, seed &+ 97)
                        var ink = Self.haze.mix(Self.hazeWarm, Float(0.30 + 0.55 * litBand))
                        if flashFall > 0.03 && flash.strength > 0.05 {
                            ink = ink.mix(Self.flashInk, Float(min(1.0, flash.strength * flashFall * 1.3)))
                        }
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.softGlyph(0.05 + 0.70 * dens + 0.12 * detail), ink: ink,
                            density: 0.06 + 0.20 * Float(dens)
                        )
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
            let bright = 0.26 + 0.18 * hash2(i, 205, seed)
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

    // MARK: - City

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
            let haze = 0.20 + 0.50 * rng.unit()
            let skin = rng.unit()
            salt = salt &+ 17

            if br > bl {
                for r in max(0, topRow)...min(rows - 1, base) {
                    for c in bl...br {
                        let n = hash2(c / 2, r, seed &+ salt)
                        let ink = Self.farBody.mix(Self.farHaze, Float(haze + 0.2 * n))
                        let g = sh.farGlyph(0.15 + 0.8 * skin + 0.3 * hash2(c / 3, r, seed &+ salt &+ 5))
                        canvas.put(x: c, y: r, glyph: g, ink: ink, density: 0.10)
                    }
                }
                // small dim windows, sparse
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

        let skin = sh.solid(0.55 + 0.45 * b.skin)
        for r in top...base {
            let isTop = r == top
            for c in left...right {
                let n = hash2(c / 2, r, seed &+ b.salt)
                if c == left || c == right {
                    if isTop {
                        let g = c == left ? sh.bracketL : sh.bracketR
                        canvas.put(x: c, y: r, glyph: g, ink: Self.midEdge, density: 0.40)
                    } else {
                        canvas.put(x: c, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.55), density: 0.30)
                    }
                } else if isTop {
                    canvas.put(x: c, y: r, glyph: sh.underscore, ink: Self.midEdge.scaled(0.8), density: 0.38)
                } else {
                    let across = Double(c - left) / Double(max(1, right - left))
                    let shade = Float(1.0 - 0.55 * across)
                    let ink = Self.midBody.mix(Self.midTex, Float(n * 0.9)).scaled(shade)
                    canvas.put(x: c, y: r, glyph: skin, ink: ink, density: 0.10)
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
                    let ink = Self.midBody.mix(Self.midTex, Float(n * 0.8))
                    canvas.put(x: c, y: r, glyph: skin, ink: ink, density: 0.10)
                }
                canvas.put(x: left + inset, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.55), density: 0.30)
                canvas.put(x: right - inset, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.55), density: 0.30)
            }
            if innerRight >= innerLeft {
                for c in innerLeft...innerRight {
                    canvas.put(x: c, y: sTop, glyph: sh.underscore, ink: Self.midEdge.scaled(0.7), density: 0.36)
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
                            x: c, y: r,
                            glyph: sh.solid(0.5 + 0.4 * n),
                            ink: Self.midBody.mix(Self.midTex, Float(n * 0.8)),
                            density: 0.09
                        )
                    }
                    canvas.put(x: boxLeft, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.45), density: 0.24)
                    canvas.put(x: boxLeft + boxW, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.45), density: 0.24)
                }
            } else if kind > 0.45 {
                let mastX = left + 2 + Int(kind * Double(b.width - 4))
                let mastTop = max(0, top - 1 - Int(kind * 4))
                for r in mastTop..<top {
                    canvas.put(x: mastX, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.4), density: 0.22)
                }
            }
        }

        // windows
        guard b.width >= 5 else { return }
        var r = top + 2 + b.winY
        while r < base - 1 {
            var c = left + 2 + b.winX
            while c < right - 1 {
                let on = windowLit(c, r, lit: b.lit, salt: seed &+ b.salt, time: time)
                if !on {
                    canvas.put(x: c, y: r, glyph: sh.softGlyph(0.55), ink: Self.midTex, density: 0.05)
                } else {
                    let cool = hash2(c &+ 21, r &+ 33, seed &+ b.salt) < 0.07
                    if cool {
                        let p = Double(c) * 1.7 + Double(r) * 0.9
                        let fl = 0.62 + 0.2 * sin(time * 2.7 + p) + 0.18 * sin(time * 6.3 + p * 2)
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.pane(0.5), ink: Self.winCool,
                            density: Float(0.45 + 0.40 * fl)
                        )
                    } else {
                        let w = hash2(c &+ 3, r &+ 9, seed &+ b.salt)
                        let ink = w > 0.45 ? Self.winAmber : Self.winAmberDeep
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.pane(w), ink: ink,
                            density: Float(0.70 + 0.30 * w)
                        )
                    }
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
                canvas.put(x: cx, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.7), density: 0.32)
                continue
            }
            canvas.put(x: cx - half, y: r, glyph: sh.slash, ink: Self.midEdge.scaled(0.7), density: 0.32)
            canvas.put(x: cx + half, y: r, glyph: sh.backslash, ink: Self.midEdge.scaled(0.7), density: 0.32)
            if half > 1 {
                for c in (cx - half + 1)...(cx + half - 1) {
                    canvas.put(x: c, y: r, glyph: sh.solid(0.4), ink: Self.midBody, density: 0.08)
                }
            }
        }

        var r = top - tiers - 1
        let mastTop = max(1, r - 2)
        while r >= mastTop {
            canvas.put(x: cx, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.7), density: 0.32)
            r -= 1
        }

        // red aircraft light, slow blink
        let blink = smoothstep(0.40, 0.70, 0.5 + 0.5 * sin(time * 1.1 - 0.7))
        let beaconRow = max(0, mastTop - 1)
        canvas.put(
            x: cx, y: beaconRow,
            glyph: sh.pane(0.6), ink: Self.beacon,
            density: Float(0.10 + 0.85 * blink)
        )
        if blink > 0.4 {
            canvas.put(x: cx - 1, y: beaconRow, glyph: sh.dot, ink: Self.beacon, density: Float(0.18 * blink))
            canvas.put(x: cx + 1, y: beaconRow, glyph: sh.dot, ink: Self.beacon, density: Float(0.18 * blink))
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
            canvas.put(x: left, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.7), density: 0.30)
            canvas.put(x: right, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.7), density: 0.30)
        }
        for c in left...right {
            canvas.put(x: c, y: top, glyph: sh.underscore, ink: Self.midEdge.scaled(0.8), density: 0.34)
            canvas.put(x: c, y: bottom, glyph: sh.dash, ink: Self.midEdge.scaled(0.5), density: 0.24)
        }
        var r = bottom + 1
        while r < b.top + 1 {
            canvas.put(x: left + 2, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.5), density: 0.26)
            canvas.put(x: right - 2, y: r, glyph: sh.bar, ink: Self.midEdge.scaled(0.5), density: 0.26)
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
            canvas.put(x: left - 1, y: r, glyph: sh.softGlyph(0.3), ink: Self.neonPink, density: 0.06)
            canvas.put(x: right + 1, y: r, glyph: sh.softGlyph(0.3), ink: Self.neonPink, density: 0.06)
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
        // a second colour, small and quiet
        canvas.put(x: left + 1, y: top + 3, glyph: sh.d(0.5), ink: Self.neonTeal, density: 0.45)

        // legs down to the roof
        var r = bottom + 1
        while r <= plan.signAnchor {
            canvas.put(x: left + 1, y: r, glyph: sh.bar, ink: Self.neonFrame, density: 0.26)
            canvas.put(x: right - 1, y: r, glyph: sh.bar, ink: Self.neonFrame, density: 0.26)
            r += 1
        }
    }

    // MARK: - Foreground furniture

    private func waterTower(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cx = plan.towerCentre
        let half = plan.towerHalf
        let top = plan.towerTop
        let bottom = plan.towerBottom
        let apex = plan.towerApex
        let legInset = max(1, half - 2)

        // legs, mostly swallowed by the parapet
        for (i, lx) in [cx - legInset, cx + legInset].enumerated() {
            for r in (bottom + 1)...(plan.capRow + 1) {
                canvas.put(x: lx, y: r, glyph: sh.bar, ink: Self.wood, density: 0.16)
                if i == 1 {
                    canvas.put(x: lx + 1, y: r, glyph: sh.softGlyph(0.3), ink: Self.woodRimDim, density: 0.10)
                }
            }
        }
        // a single cross-brace closing the A-frame
        let r0 = bottom + 2
        let r1 = min(plan.capRow, r0 + 3)
        var step = 0
        for r in r0..<(r1 + 1) {
            canvas.put(x: cx - legInset + step, y: r, glyph: sh.softGlyph(0.45), ink: Self.woodRimDim, density: 0.10)
            canvas.put(x: cx + legInset - step, y: r, glyph: sh.softGlyph(0.45), ink: Self.woodRimDim, density: 0.10)
            step += 1
        }

        // barrel: a solid dark mass, staves and hoops on top
        let woodSkin = sh.solid(0.62)
        for r in top...bottom {
            for c in (cx - half + 1)...(cx + half - 1) {
                canvas.put(x: c, y: r, glyph: woodSkin, ink: Self.woodDark, density: 0.06)
            }
            canvas.put(x: cx - half, y: r, glyph: sh.bar, ink: Self.woodRimDim, density: 0.26)
            canvas.put(x: cx + half, y: r, glyph: sh.bar, ink: Self.woodRim, density: 0.34)
            for c in stride(from: cx - half + 2, through: cx + half - 2, by: 4) {
                canvas.put(x: c, y: r, glyph: sh.bar, ink: Self.wood, density: 0.12)
            }
        }
        for hr in [top + 2, bottom - 1] where hr > top && hr < bottom {
            for c in (cx - half)...(cx + half) {
                canvas.put(x: c, y: hr, glyph: sh.dash, ink: Self.woodRimDim, density: 0.22)
            }
        }

        // conical roof
        let hgt = top - apex
        if hgt > 1 {
            for k in 0...hgt {
                let r = apex + k
                let hw = Int((Double(half + 1) * Double(k) / Double(hgt)).rounded())
                canvas.put(x: cx - hw, y: r, glyph: sh.slash, ink: Self.woodRimDim, density: 0.30)
                canvas.put(x: cx + hw, y: r, glyph: sh.backslash, ink: Self.woodRim, density: 0.34)
                if hw > 1 {
                    for c in (cx - hw + 1)...(cx + hw - 1) {
                        canvas.put(x: c, y: r, glyph: sh.solid(0.5), ink: Self.woodDark, density: 0.05)
                    }
                }
            }
            canvas.put(x: cx, y: apex, glyph: sh.quote, ink: Self.woodRim, density: 0.26)
        }

        // ladder up the right shoulder
        let ladA = cx + half + 1
        let ladB = cx + half + 2
        for r in (top - 1)...(bottom + 1) {
            canvas.put(x: ladA, y: r, glyph: sh.bar, ink: Self.woodRimDim, density: 0.14)
            canvas.put(x: ladB, y: r, glyph: sh.bar, ink: Self.woodRimDim, density: 0.14)
            if r % 2 == 0 {
                canvas.put(x: ladA + 1, y: r, glyph: sh.dash, ink: Self.woodRimDim, density: 0.14)
            }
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
        // guy wires
        for k in 0..<5 {
            canvas.put(x: cx - k, y: bottom - k, glyph: sh.softGlyph(0.45), ink: Self.rimLight.scaled(0.25), density: 0.09)
            canvas.put(x: cx + k, y: bottom - k, glyph: sh.softGlyph(0.45), ink: Self.rimLight.scaled(0.25), density: 0.09)
        }
    }

    private func foreground(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cap = plan.capRow
        let face = plan.faceRow

        // ledge cap: the brightest line in the foreground, lit from the city
        for c in 0..<cols {
            let n = hash2(c, 3, seed &+ 23)
            let ink = Self.rimLight.mix(Self.parapetTex, Float(0.30 + 0.30 * n))
            canvas.put(x: c, y: cap, glyph: sh.underscore, ink: ink, density: 0.36)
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
                        canvas.put(x: c, y: r, glyph: sh.softGlyph(0.3 + 0.3 * n), ink: Self.wetSheen, density: 0.10)
                        continue
                    }
                    canvas.put(
                        x: c, y: r,
                        glyph: sh.softGlyph(0.05 + 0.45 * n),
                        ink: Self.parapetDark.mix(Self.parapetTex, Float(n)),
                        density: 0.05
                    )
                }
            }
        }

        // roof deck: dark wet asphalt
        let deckTop = face + 1
        if deckTop < rows {
            for r in deckTop..<rows {
                for c in 0..<cols {
                    let n = hash2(c, r, seed &+ 53)
                    if n > 0.90 {
                        canvas.put(x: c, y: r, glyph: sh.softGlyph(0.35 + 0.3 * n), ink: Self.wetSheen, density: 0.09)
                    } else if n > 0.76 {
                        canvas.put(
                            x: c, y: r,
                            glyph: sh.softGlyph(0.1 + 0.45 * n),
                            ink: Self.roofDark.mix(Self.roofTex, Float(n)), density: 0.04
                        )
                    }
                }
            }
        }
    }

    private func acUnits(sh: Shades, plan: Plan, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let face = plan.faceRow + 1

        let boxes: [(Int, Int, Int)] = [
            (Int(Double(cols) * 0.68), 18, rows - 6),
            (Int(Double(cols) * 0.87), 11, rows - 4),
        ]

        for (leftEdge, wide, rawTop) in boxes {
            let left = max(0, min(cols - wide - 1, leftEdge))
            let right = left + wide - 1
            let top = max(face, rawTop)
            guard right > left, top < rows - 1 else { continue }

            for r in top..<rows {
                for c in left...right {
                    let n = hash2(c, r, seed &+ 67)
                    var ink = Self.roofDark.mix(Self.parapetTex, Float(n * 0.5))
                    var g = sh.solid(0.45)
                    var d = 0.08
                    if r == top {
                        ink = Self.rimLight.mix(Self.parapetTex, 0.4)
                        g = sh.underscore
                        d = 0.26
                    } else if c == left || c == right {
                        ink = Self.parapetSeam
                        g = sh.bar
                        d = 0.15
                    } else if (r - top) % 2 == 1 {
                        ink = Self.parapetTex
                        g = sh.dash
                        d = 0.10
                    }
                    canvas.put(x: c, y: r, glyph: g, ink: ink, density: Float(d))
                }
            }

            // fan grille
            let fx = left + wide / 2
            let fy = top + 2
            if fy < rows {
                canvas.put(x: fx - 1, y: fy, glyph: sh.bar, ink: Self.rimLight.scaled(0.4), density: 0.14)
                canvas.put(x: fx, y: fy, glyph: sh.pane(0.4), ink: Self.rimLight.scaled(0.4), density: 0.14)
                canvas.put(x: fx + 1, y: fy, glyph: sh.bar, ink: Self.rimLight.scaled(0.4), density: 0.14)
            }
        }
    }

    // MARK: - Cat

    private func cat(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        let c0 = plan.catCol
        let base = plan.capRow - 1
        guard base > 9, c0 > 2, c0 + 10 < canvas.cols else { return }

        let body = sh.solid(0.86)
        let soft = sh.solid(0.70)

        // ear twitch: rare and short
        let twitchCycle = 8.0 + hash2(0, 71, seed) * 6.0
        let tc = Int(floor(time / twitchCycle))
        let tp = time - Double(tc) * twitchCycle
        let twitchAt = hash2(tc, 72, seed) * (twitchCycle - 0.8)
        let twitch = tp >= twitchAt && tp < twitchAt + 0.45
        let twitchRight = hash2(tc, 73, seed) > 0.5

        // blink: slow and brief
        let blinkCycle = 11.0 + hash2(1, 74, seed) * 7.0
        let bc = Int(floor(time / blinkCycle))
        let bp = time - Double(bc) * blinkCycle
        let blinkAt = hash2(bc, 75, seed) * (blinkCycle - 0.5)
        let blinking = bp >= blinkAt && bp < blinkAt + 0.3

        // sitting body: ears, head, chin, chest, paws
        let cells: [(Int, Int, UInt8)] = [
            (c0 + 1, base - 5, body), (c0 + 2, base - 5, body), (c0 + 3, base - 5, body),
            (c0 + 4, base - 5, body),
            (c0 + 1, base - 4, body), (c0 + 2, base - 4, body), (c0 + 3, base - 4, body),
            (c0 + 4, base - 4, body),
            (c0 + 2, base - 3, body), (c0 + 3, base - 3, body),
            (c0 + 1, base - 2, body), (c0 + 2, base - 2, body), (c0 + 3, base - 2, body),
            (c0 + 4, base - 2, body),
            (c0 + 0, base - 1, body), (c0 + 1, base - 1, body), (c0 + 2, base - 1, body),
            (c0 + 3, base - 1, body), (c0 + 4, base - 1, body), (c0 + 5, base - 1, soft),
            (c0 + 0, base, body), (c0 + 1, base, body), (c0 + 2, base, body),
            (c0 + 3, base, body), (c0 + 4, base, body), (c0 + 5, base, soft),
        ]
        for (c, r, g) in cells {
            canvas.put(x: c, y: r, glyph: g, ink: Self.catInk, density: 0.22)
        }

        // ears
        let leftEarRow = base - 6 - (twitch && !twitchRight ? 1 : 0)
        let rightEarRow = base - 6 - (twitch && twitchRight ? 1 : 0)
        canvas.put(x: c0 + 1, y: leftEarRow, glyph: sh.caret, ink: Self.catInk, density: 0.20)
        canvas.put(x: c0 + 4, y: rightEarRow, glyph: sh.caret, ink: Self.catInk, density: 0.20)

        // rim light: the city glow behind picks out the outline
        let rimCells: [(Int, Int)] = [
            (c0 + 0, base - 1), (c0 + 0, base), (c0 + 5, base),
            (c0 + 5, base - 2), (c0 + 4, base - 3), (c0 + 4, base - 4),
        ]
        for (c, r) in rimCells {
            canvas.put(x: c, y: r, glyph: sh.pane(0.15), ink: Self.catRim, density: 0.26)
        }

        // eyes
        if !blinking {
            canvas.put(x: c0 + 2, y: base - 4, glyph: sh.pane(0), ink: Self.eyeInk, density: 0.9)
            canvas.put(x: c0 + 3, y: base - 4, glyph: sh.pane(0), ink: Self.eyeInk, density: 0.9)
        }

        // tail, flicking slowly
        let flick = sin(time * 0.42) * 0.65 + sin(time * 0.19 + 1.3) * 0.35
        let lift = Int((flick * 1.7).rounded())
        var tail: [(Int, Int)] = [
            (c0 + 6, base),
            (c0 + 7, base - 1),
            (c0 + 7, base - 2),
        ]
        let tipRow = base - 3 - max(0, lift)
        tail.append((c0 + 8, tipRow))
        if lift < 0 {
            tail.append((c0 + 8, base - 1))
        }
        for (c, r) in tail {
            canvas.put(x: c, y: r, glyph: sh.solid(0.45), ink: Self.catInk, density: 0.18)
        }
        canvas.put(x: c0 + 8, y: tipRow, glyph: sh.softGlyph(0.5), ink: Self.catRim, density: 0.12)
    }

    // MARK: - Water

    private func puddle(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let rows = canvas.rows
        let pcx = plan.puddleCol
        let pcy = min(rows - 1, plan.puddleRow)
        let rx = max(4, Int(Double(cols) * 0.07))
        let ry = max(1, Int(Double(rows) * 0.05))

        let cLo = max(0, min(cols - 1, pcx - rx))
        let cHi = max(cLo, min(cols - 1, pcx + rx))
        for r in max(0, pcy - ry)...pcy + ry {
            guard r < rows else { continue }
            for c in cLo...cHi {
                let dx = Double(c - pcx) / Double(rx)
                let dy = Double(r - pcy) / Double(ry)
                let dd = dx * dx + dy * dy
                if dd > 1.0 { continue }
                let n = hash2(c, r, seed &+ 71)
                if n > 0.30 {
                    let ink = Self.waterInk.mix(Self.wetSheen, Float(0.55 * (1 - dd)))
                    canvas.put(x: c, y: r, glyph: sh.softGlyph(0.15 + 0.5 * n), ink: ink, density: 0.11)
                }
            }
        }

        // rim of reflected city light on the water's edge
        let rimSteps = 40
        for s in 0..<rimSteps {
            let a = Double(s) / Double(rimSteps) * 2 * Double.pi
            let c = pcx + Int((cos(a) * Double(rx)).rounded())
            let r = pcy + Int((sin(a) * Double(ry)).rounded())
            guard r < rows, c >= 0, c < cols else { continue }
            canvas.put(x: c, y: r, glyph: sh.softGlyph(0.5), ink: Self.wetSheen, density: 0.16)
        }

        // expanding rings
        for i in 0..<3 {
            let period = 2.8 + hash2(i, 81, seed) * 1.8
            let ph = ((time + hash2(i, 82, seed) * period) / period)
                .truncatingRemainder(dividingBy: 1)
            let ox = pcx + Int((hash2(i, 83, seed) - 0.5) * Double(rx))
            let oy = pcy + Int((hash2(i, 84, seed) - 0.5) * Double(ry))
            let rad = 0.25 + ph * 0.75
            let steps = 16
            for s in 0..<steps {
                let a = Double(s) / Double(steps) * 2 * Double.pi
                let c = ox + Int((cos(a) * rad * Double(rx)).rounded())
                let r = oy + Int((sin(a) * rad * Double(ry)).rounded())
                guard r < rows, c >= 0, c < cols else { continue }
                let g = s % 2 == 0 ? sh.quote : sh.dot
                canvas.put(x: c, y: r, glyph: g, ink: Self.rimLight, density: Float(0.26 * (1 - ph)))
            }
        }
    }

    private func splashes(sh: Shades, plan: Plan, time: Double, canvas: inout GlyphCanvas) {
        let cols = canvas.cols
        let cap = plan.capRow
        let count = max(6, cols / 14)
        for i in 0..<count {
            let period = 1.5 + hash2(i, 61, seed) * 2.2
            let t = ((time + hash2(i, 62, seed) * period) / period)
                .truncatingRemainder(dividingBy: 1)
            if t > 0.22 { continue }
            let c = Int(hash2(i, 63, seed) * Double(cols))
            let p = t / 0.22
            let g: UInt8 = p < 0.35 ? sh.dot : (p < 0.72 ? sh.quote : sh.caret)
            let up = p > 0.45 ? 1 : 0
            canvas.put(x: c, y: cap - 1 - up, glyph: g, ink: Self.rimLight, density: 0.18)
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
            canvas.put(x: c, y: r - 1, glyph: g, ink: Self.rimLight, density: 0.16)
        }
    }
}
