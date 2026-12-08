import Foundation

/// 04:12 at 18 m. A parrotfish sleeps inside the mucus cocoon it spun at
/// dusk, wedged on a boulder coral whose polyps are out to feed and glow a
/// faint green. A few cardinalfish, the night shift, hang in the dark above.
///
/// Everything is drawn as a shaded image: each cell is a pixel whose colour
/// carries the light and whose glyph weight follows it, so the subject reads
/// as a solid lit body rather than as line art.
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
            top: Ink(0x0A1C2B),
            bottom: Ink(0x010307),
            light: Ink(r: 0.020, g: 0.045, b: 0.060),
            glowInk: Ink(0x6FD8C8),
            lightCenter: SIMD2(0.40, 0.02),
            lightRadius: 0.85,
            vignette: 0.70
        )
    }

    public var glowStrength: Float { 2.1 }

    // MARK: - Palette

    private static let water = Ink(0x0B2131)
    private static let moon = Ink(0x9CC4D2)
    private static let snowInk = Ink(0x8FAAB4)

    // parrotfish
    private static let teal = Ink(0x2BC4AE)
    private static let tealDeep = Ink(0x0B4F5A)
    private static let tealLit = Ink(0x9AF5DD)
    private static let salmon = Ink(0xF2876A)
    private static let salmonDeep = Ink(0x8E3644)
    private static let belly = Ink(0x9ED8C4)
    private static let headMint = Ink(0x4FD6B0)
    private static let copper = Ink(0xF08A4E)
    private static let copperDeep = Ink(0x6A2414)
    private static let copperLit = Ink(0xFFC98E)
    private static let copperPale = Ink(0xF4B48C)
    private static let beak = Ink(0xA8EEDD)
    private static let beakLine = Ink(0x1E4A4A)
    private static let finBlue = Ink(0x4A8CEB)
    private static let finRose = Ink(0xF2708E)
    private static let iris = Ink(0xF2B444)
    private static let pupil = Ink(0x06090B)
    private static let spark = Ink(0xFFF8EC)

    // cocoon
    private static let mucus = Ink(0xA6E9EE)

    // cardinalfish
    private static let cardinal = Ink(0xE8683E)
    private static let cardinalDark = Ink(0x6E2014)
    private static let cardinalPale = Ink(0xF6B48A)

    // reef
    private static let boulder = Ink(0x3A3348)
    private static let boulderLit = Ink(0x9C8676)
    private static let polyp = Ink(0x7CF2B4)
    private static let fan = Ink(0x8E2440)
    private static let fanLit = Ink(0xF2785E)
    private static let fanTip = Ink(0xF6D2C4)
    private static let sponge = Ink(0x8C5CBC)
    private static let ridge = Ink(0x1C2E44)
    private static let sand = Ink(0x3A4C5A)

    // MARK: - Glyphs

    private struct Glyphs {
        let ladder: [UInt8]
        let dot, tick, colon, plus, star, slash, o: UInt8

        init(_ c: GlyphCanvas) {
            // solid tone ladder, light to heavy
            ladder = [".", ":", "+", "o", "*", "#", "&", "8", "%", "@"].map { c.glyphIndex(of: $0) }
            dot = c.glyphIndex(of: ".")
            tick = c.glyphIndex(of: "'")
            colon = c.glyphIndex(of: ":")
            plus = c.glyphIndex(of: "+")
            star = c.glyphIndex(of: "*")
            slash = c.glyphIndex(of: "/")
            o = c.glyphIndex(of: "o")
        }

        @inline(__always)
        func solid(_ lum: Double) -> UInt8 {
            let n = ladder.count - 1
            var i = Int(lum * Double(n) + 0.5)
            if i < 0 { i = 0 } else if i > n { i = n }
            return ladder[i]
        }
    }

    /// Write a cell outright. Unlike `canvas.put`, the density is replaced,
    /// so a dark object in front never keeps the glow of what it covers.
    @inline(__always)
    private func set(_ canvas: inout GlyphCanvas, _ c: Int, _ r: Int, _ g: UInt8, _ ink: Ink, _ d: Double) {
        guard c >= 0, c < canvas.cols, r >= 0, r < canvas.rows, g > 0 else { return }
        let i = r * canvas.cols + c
        canvas.cells[i].glyph = g
        canvas.cells[i].ink = ink
        canvas.cells[i].density = Float(max(0, min(1, d)))
    }

    // MARK: - Layout

    /// Where the sleeper lies. Everything else is placed around it.
    private struct Pose {
        let aspect: Double
        let x: Double          // body centre, world
        let y: Double
        let s: Double          // half body length, world
        let tilt: Double       // radians, nose down positive
        let cocoonX: Double
        let cocoonY: Double
        let cocoonRX: Double
        let cocoonRY: Double
        let floorY: Double     // sand level at the frame edges
    }

    private func pose(time: Double, canvas: GlyphCanvas) -> Pose {
        let aspect = canvas.worldAspect
        let length = min(0.50 * aspect, 0.80)
        let s = length / 2
        // a slow surge rocks the cocoon a hair; the fish itself does not swim
        let surge = sin(time * 0.21) * 0.0035 + sin(time * 0.13 + 1.1) * 0.0025
        let x = 0.515 * aspect + surge
        let y = 0.455 + sin(time * 0.17 + 0.4) * 0.0030
        let tilt = 0.070 + 0.012 * sin(time * 0.15)
        return Pose(
            aspect: aspect, x: x, y: y, s: s, tilt: tilt,
            cocoonX: x - 0.14 * s, cocoonY: y + 0.01 * s,
            cocoonRX: 1.34 * s, cocoonRY: 0.64 * s,
            floorY: 0.885
        )
    }

    // MARK: - Draw

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let g = Glyphs(canvas)
        let p = pose(time: time, canvas: canvas)

        drawShafts(time: time, canvas: &canvas, g: g)
        drawSnow(time: time, canvas: &canvas, g: g, layer: 0)
        drawRidge(time: time, canvas: &canvas, g: g, p: p)
        drawFan(time: time, canvas: &canvas, g: g, p: p)
        drawSponges(time: time, canvas: &canvas, g: g, p: p)
        drawCardinals(time: time, canvas: &canvas, g: g, p: p)
        drawBoulder(time: time, canvas: &canvas, g: g, p: p)
        drawSleeper(time: time, canvas: &canvas, g: g, p: p)
        drawSnow(time: time, canvas: &canvas, g: g, layer: 1)
    }

    // MARK: - The sleeper

    private struct Shade {
        var ink: Ink
        var lum: Double
        var density: Double
    }

    @inline(__always)
    private static func add(_ a: Ink, _ b: Ink, _ k: Float) -> Ink {
        Ink(r: a.r + b.r * k, g: a.g + b.g * k, b: a.b + b.b * k)
    }

    /// Light a surface point. `q` runs -1 (belly) to +1 (back), `gx` tips the
    /// normal forwards (+) or backwards (-) where the body rounds off.
    @inline(__always)
    private static func light(q: Double, gx: Double) -> (Double, Double, Double) {
        let nz = max(0, 1 - q * q).squareRoot()
        var nx = gx
        var ny = q * 0.95
        var nzz = nz
        let len = (nx * nx + ny * ny + nzz * nzz).squareRoot()
        nx /= len; ny /= len; nzz /= len
        // moon above, a touch towards the head
        let lx = 0.28, ly = 0.84, lz = 0.46
        let ndl = nx * lx + ny * ly + nzz * lz
        let wrap = max(0, (ndl + 0.30) / 1.30)
        // half vector with the viewer on +z
        let hx = lx, hy = ly, hz = lz + 1
        let hl = (hx * hx + hy * hy + hz * hz).squareRoot()
        let ndh = max(0, (nx * hx + ny * hy + nzz * hz) / hl)
        let spec = pow(ndh, 22)
        return (wrap, spec, nzz)
    }

    private func drawSleeper(time: Double, canvas: inout GlyphCanvas, g: Glyphs, p: Pose) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let ch = canvas.cellH
        let s = p.s

        let c0 = max(0, Int((p.cocoonX - p.cocoonRX * 1.04) / cw))
        let c1 = min(cols - 1, Int((p.cocoonX + p.cocoonRX * 1.04) / cw) + 1)
        let r0 = max(0, Int((p.cocoonY - p.cocoonRY * 1.06) / ch))
        let r1 = min(rows - 1, Int((p.cocoonY + p.cocoonRY * 1.06) / ch) + 1)
        guard c0 <= c1, r0 <= r1, s > 0.02 else { return }

        let ct = cos(p.tilt), st = sin(p.tilt)

        // breathing: the gill cover and pectoral fin are the only things awake
        let breath = sin(time * 1.05)
        let gillR = 0.355 + 0.010 * breath
        let finAng = Double.pi * 1.10 + 0.16 * sin(time * 0.92 + 0.6) + 0.05 * sin(time * 2.1)
        let finCos = cos(finAng), finSin = sin(finAng)
        let tailSway = 0.035 * sin(time * 0.55 + 0.3)

        // cocoon surface
        let cocoonPhase = time * 0.11

        for r in r0...r1 {
            let wy = (Double(r) + 0.5) * ch
            for c in c0...c1 {
                let wx = (Double(c) + 0.5) * cw

                // --- fish local frame
                let dx = (wx - p.x) / s
                let dy = (p.y - wy) / s
                let u = dx * ct + dy * st
                let v = -dx * st + dy * ct

                let shade: Shade? = fishShade(
                    u: u, v: v, time: time, gillR: gillR,
                    finCos: finCos, finSin: finSin, tailSway: tailSway, g: g
                )

                // --- cocoon
                let ex = (wx - p.cocoonX) / p.cocoonRX
                let ey = (p.cocoonY - wy) / p.cocoonRY
                let ang = atan2(ey, ex)
                let wob = 1 + 0.022 * sin(3 * ang + cocoonPhase * 1.3) + 0.012 * sin(5 * ang - cocoonPhase + 1.7)
                let rho = (ex * ex + ey * ey).squareRoot() / wob
                if rho > 1.035 && shade == nil { continue }

                // fresnel: the film is clear face-on and bright edge-on
                let fres = pow(smoothstep(0.80, 1.0, rho), 3.0)
                // a sheen that crawls slowly over the film
                let ripple = 0.5 + 0.5 * sin(ex * 7.0 + ey * 4.0 - time * 0.38) * sin(ex * 3.1 - ey * 6.3 + time * 0.23)
                // moon caught on the upper left, a small second glint low right
                let h1 = exp(-((ang - 2.15) * (ang - 2.15)) / 0.05) * smoothstep(0.90, 0.985, rho) * smoothstep(1.02, 0.975, rho)
                let h2 = exp(-((ang + 0.75) * (ang + 0.75)) / 0.035) * smoothstep(0.88, 0.99, rho) * smoothstep(1.03, 0.98, rho)

                if var sh = shade {
                    // seen through the film: a little cooler and hazier towards the rim
                    let k = Float(0.50 * fres + 0.10)
                    sh.ink = sh.ink.mix(Self.mucus.scaled(Float(0.25 + 0.6 * sh.lum)), k * 0.6)
                    let dither = (hash2(c, r, seed &+ 17) - 0.5) * 0.10
                    set(&canvas, c, r, g.solid(0.36 + 0.64 * sh.lum + dither), sh.ink.scaled(1.22), sh.density)
                    continue
                }

                var b = 0.03 + 0.42 * fres * (0.60 + 0.40 * ripple)
                if rho > 0.975 && rho <= 1.0 { b = max(b, 0.40 + 0.14 * ripple) }
                if rho > 1.0 {
                    // the soft outer skin, fading into water
                    b = 0.22 * smoothstep(1.03, 1.0, rho)
                }
                b += 0.75 * h1 + 0.45 * h2
                b = min(1, b)

                if b < 0.16 {
                    // the clear middle: a few suspended specks
                    let n = hash2(c, r, seed &+ 211)
                    if n > b * 1.8 { continue }
                    let ink = Self.mucus.scaled(Float(0.30 + 0.9 * b))
                    set(&canvas, c, r, n < b * 0.9 ? g.colon : g.dot, ink, 0.08)
                    continue
                }
                let ink = Self.mucus.scaled(Float(0.30 + 0.72 * b)).mix(Self.spark, Float(0.6 * (h1 + h2)))
                set(&canvas, c, r, g.solid(0.08 + 0.92 * b), ink, 0.10 + 0.75 * b)
            }
        }
    }

    // profile of the body, in half-length units
    @inline(__always)
    private static func centreLine(_ u: Double) -> Double {
        // the forehead is steep and the beak sits low
        -0.10 * pow(smoothstep(0.25, 1.0, u), 1.5)
    }

    @inline(__always)
    private static func topHalf(_ u: Double) -> Double {
        if u >= 0.10 {
            let t = (u - 0.10) / 0.90
            if t >= 1 { return 0 }
            return 0.385 * pow(max(0, 1 - pow(t, 1.7)), 0.62)
        }
        let t = min(1, (0.10 - u) / 0.96)
        return 0.088 + 0.297 * pow(cos(t * Double.pi / 2), 1.25)
    }

    @inline(__always)
    private static func bottomHalf(_ u: Double) -> Double {
        if u >= 0.10 {
            let t = (u - 0.10) / 0.90
            if t >= 1 { return 0 }
            return 0.330 * pow(max(0, 1 - pow(t, 1.9)), 0.55)
        }
        let t = min(1, (0.10 - u) / 0.96)
        return 0.080 + 0.250 * pow(cos(t * Double.pi / 2), 1.25)
    }

    /// Fin membrane: teal at the root, rose through the middle, a blue margin.
    @inline(__always)
    private static func finInk(_ outer: Double, ray: Double, lit: Double) -> (Ink, Double) {
        var ink = Self.teal.mix(Self.finRose, Float(smoothstep(0.10, 0.45, outer)))
        ink = ink.mix(Self.finBlue, Float(smoothstep(0.70, 0.90, outer)))
        let lum = 0.42 + 0.20 * ray + 0.22 * lit - 0.10 * smoothstep(0.8, 1.0, outer)
        return (ink.scaled(Float(0.30 + 0.85 * lum)), lum)
    }

    private func fishShade(
        u: Double, v: Double, time: Double, gillR: Double,
        finCos: Double, finSin: Double, tailSway: Double, g: Glyphs
    ) -> Shade? {
        guard u > -1.40, u < 1.06, abs(v) < 0.60 else { return nil }
        let cl = Self.centreLine(u)
        let top = Self.topHalf(u)
        let bot = Self.bottomHalf(u)
        var inBody = u > -0.90 && v <= cl + top && v >= cl - bot
        // the beak juts a little past the round forehead
        let bv0 = v - cl
        let beakHalf = 0.085 * max(0, 1 - pow(max(0, u - 0.86) / 0.19, 2)).squareRoot()
        if u > 0.86 && u < 1.05 && abs(bv0 + 0.005) < beakHalf { inBody = true }

        // ---- pectoral fin, a translucent paddle over the flank
        let pu0 = u - 0.40
        let pv0 = v - (cl - 0.07)
        let pu = pu0 * finCos + pv0 * finSin
        let pv = -pu0 * finSin + pv0 * finCos
        // pu runs out along the fin (positive), pv across it
        if pu > 0 && pu < 0.32 {
            let w = 0.030 + 0.085 * sin(Double.pi * min(1, pu / 0.32 * 0.90 + 0.05))
            if abs(pv) < w {
                let ray = 0.5 + 0.5 * cos(atan2(pv, pu + 0.03) * 24)
                let outer = pu / 0.32
                var ink = Self.iris.mix(Self.finRose, Float(smoothstep(0.15, 0.75, outer)))
                ink = ink.mix(Self.finBlue, Float(smoothstep(0.82, 0.98, outer) * 0.7))
                let lum = 0.55 + 0.20 * ray - 0.10 * outer
                ink = ink.scaled(Float(0.30 + 0.80 * lum))
                if inBody, let under = bodyShade(u: u, v: v, cl: cl, top: top, bot: bot, gillR: gillR) {
                    // the flank shows through
                    return Shade(ink: under.ink.mix(ink, 0.62), lum: max(0.45, under.lum * 0.4 + lum * 0.6), density: 0.8)
                }
                return Shade(ink: ink, lum: lum, density: 0.65)
            }
        }

        if inBody {
            return bodyShade(u: u, v: v, cl: cl, top: top, bot: bot, gillR: gillR)
        }

        // ---- tail fin: a broad, lunate fan behind the peduncle
        if u <= -0.84 {
            let k = smoothstep(-0.86, -1.22, u)
            let vv = v - tailSway * k * k - cl
            let half = 0.085 + 0.34 * pow(k, 0.85)
            let end = -1.16 - 0.20 * pow(min(1, abs(vv) / 0.42), 2.2)
            if abs(vv) < half && u > end {
                let ang = atan2(vv, -(u + 0.78))
                let ray = 0.5 + 0.5 * cos(ang * 20)
                let outer = 1 - (u - end) / max(0.05, -0.84 - end)    // 0 at root, 1 at the edge
                let lit = 0.5 + 0.5 * (vv / max(0.1, half))
                let (ink, lum) = Self.finInk(outer, ray: ray, lit: lit)
                return Shade(ink: ink, lum: lum, density: 0.7)
            }
            return nil
        }

        // ---- dorsal, anal and pelvic fins
        var height = 0.0
        var lower = false
        var dist = 0.0
        if v > cl {
            if u < 0.46 && u > -0.70 {
                let t = (0.46 - u) / 1.16
                height = 0.110 * pow(sin(Double.pi * min(1, t * 0.86 + 0.04)), 0.5) * (1 + 0.25 * smoothstep(0.4, 0.85, t))
                dist = v - cl - top
            }
        } else {
            if u < -0.10 && u > -0.70 {
                let t = (-0.10 - u) / 0.60
                height = 0.100 * pow(sin(Double.pi * min(1, t * 0.88 + 0.06)), 0.55)
                dist = cl - v - bot
                lower = true
            } else if u < 0.38 && u > 0.06 {
                // pelvic fin, swept back
                let t = (0.38 - u) / 0.32
                height = 0.10 * sin(Double.pi * pow(t, 0.7)) * (1 - 0.35 * t)
                dist = cl - v - bot
                lower = true
            }
        }
        guard height > 0.01, dist >= 0, dist < height else { return nil }
        let outer = dist / height
        let ray = 0.5 + 0.5 * cos(u * 52)
        let (ink, lum) = Self.finInk(outer, ray: ray, lit: lower ? 0.15 : 0.75)
        return Shade(ink: ink, lum: lum, density: 0.65)
    }

    private func bodyShade(u: Double, v: Double, cl: Double, top: Double, bot: Double, gillR: Double) -> Shade? {
        let q = v >= cl ? (v - cl) / max(0.01, top) : (v - cl) / max(0.01, bot)
        // the normal leans forwards on the head and back along the taper
        let upper = v >= cl
        let rA = upper ? Self.topHalf(u - 0.025) : Self.bottomHalf(u - 0.025)
        let rB = upper ? Self.topHalf(u + 0.025) : Self.bottomHalf(u + 0.025)
        let slope = max(-3.0, min(3.0, -(rB - rA) / 0.05))
        let gx = slope * max(0, 1 - q * q).squareRoot() * 0.8
        let (wrap, spec, nz) = Self.light(q: q, gx: gx)

        // gill cover edge, opening and closing with each breath
        let gu = u - 0.80
        let gv = (v - cl + 0.02) * 0.92
        let gRad = (gu * gu + gv * gv).squareRoot()
        let gd = abs(gRad - gillR)
        let onHead = gRad < gillR

        // ---- base colour: a warm copper front, a green back half
        let warmth = smoothstep(0.02, 0.42, u + 0.06 * q)
        var base = Self.teal.mix(Self.copper, Float(warmth))

        // belly pales out
        base = base.mix(Self.belly.mix(Self.copperPale, Float(warmth)), Float(smoothstep(-0.35, -0.90, q) * 0.50))

        // scales: offset rows of crescents, the free edge towards the tail
        var scale = 0.0
        if !onHead {
            let sw = 0.150, shh = 0.118
            let rowF = (v - cl) / shh + 0.5
            let row = Int(floor(rowF))
            let fy = rowF - floor(rowF)
            let su = u / sw + (row & 1 == 0 ? 0 : 0.5)
            let fx = su - floor(su)
            let bend = 0.08 + 0.46 * (2 * fy - 1) * (2 * fy - 1)
            let d = fx - bend
            let edge = d >= 0 ? smoothstep(0.26, 0.04, d) : smoothstep(-0.08, 0.0, d)
            let fade = smoothstep(-0.95, -0.72, u) * (1 - 0.5 * smoothstep(-0.4, -0.95, q))
            scale = edge * fade
            base = base.mix(warmth > 0.5 ? Self.salmonDeep : Self.salmon, Float(scale * 0.55))
        }

        // head: a green muzzle round the beak, and a green line back to the eye
        if u > 0.50 {
            let mu = (u - 0.98) / 0.22
            let mv = (v - cl + 0.01) / 0.150
            let muzzle = smoothstep(1.0, 0.80, (mu * mu + mv * mv).squareRoot())
            let e1 = abs(v - (0.105 + (u - 0.62) * -0.38))
            let line = smoothstep(0.040, 0.020, e1) * smoothstep(0.66, 0.72, u) * smoothstep(0.95, 0.86, u)
            base = base.mix(Self.headMint, Float(max(muzzle, line) * 0.92))
        }

        if gd < 0.030 && u < 0.66 {
            base = base.mix(Self.salmonDeep, Float(smoothstep(0.030, 0.010, gd) * 0.9))
        }

        var lum = (0.26 + 0.74 * wrap) * (1 - 0.16 * scale)
        let deep = Self.tealDeep.mix(Self.copperDeep, Float(warmth))
        var ink = deep.mix(base, Float(smoothstep(0.02, 0.55, lum)))
        ink = ink.mix(Self.tealLit.mix(Self.copperLit, Float(warmth)), Float(smoothstep(0.78, 1.0, lum) * 0.28))
        ink = ink.scaled(Float(0.34 + 0.80 * lum))
        ink = Self.add(ink, Self.spark, Float(spec * 0.50))
        // a cool bounce from the film along the silhouette
        ink = Self.add(ink, Self.mucus, Float(pow(1 - nz, 3) * 0.14))
        // and a faint green uplight from the polyps below
        ink = Self.add(ink, Self.polyp, Float(0.12 * smoothstep(-0.15, -1.0, q)))

        // beak: fused teeth, pale, with the jaw line
        let bv = v - cl
        let beakHalf = 0.090 * max(0, 1 - pow(max(0, u - 0.86) / 0.19, 2)).squareRoot()
        if u > 0.86 && abs(bv + 0.005) < beakHalf {
            let jaw = abs(bv + 0.004)
            let shine = smoothstep(-0.06, 0.08, bv)
            ink = Self.beak.scaled(Float(0.55 + 0.50 * shine))
            lum = 0.55 + 0.40 * shine
            if jaw < 0.014 && u > 0.88 {
                ink = Self.beakLine
                lum = 0.35
            }
        }

        // eye: gold ring, black pupil, the moon in it
        let eu = u - 0.615
        let ev = v - 0.110
        let er = (eu * eu + ev * ev).squareRoot()
        if er < 0.100 {
            let su = eu + 0.026, sv = ev - 0.030
            if su * su + sv * sv < 0.030 * 0.030 {
                return Shade(ink: Self.spark, lum: 1.0, density: 1.0)
            }
            if er < 0.058 {
                return Shade(ink: Self.pupil, lum: 0.95, density: 0.1)
            }
            let ring = Self.iris.mix(Self.spark, Float(0.25 * smoothstep(0.0, 0.08, ev)))
            return Shade(ink: ring.scaled(Float(0.80 + 0.30 * wrap)), lum: 0.9, density: 1.0)
        }
        if er < 0.118 {
            // a thin dark rim of skin round the eye makes it pop
            ink = ink.mix(deep.scaled(0.4), 0.75)
            lum *= 0.7
        }

        return Shade(ink: ink, lum: min(1, lum), density: 0.45 + 0.55 * lum)
    }

    // MARK: - Boulder coral

    private func drawBoulder(time: Double, canvas: inout GlyphCanvas, g: Glyphs, p: Pose) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let ch = canvas.cellH

        // a half-buried ball of coral; the cocoon lies in a dip on its crown
        let bx = p.cocoonX + 0.10 * p.s
        let bw = min(1.70 * p.s, 0.50 * p.aspect)
        let crown = p.cocoonY + p.cocoonRY * 0.55
        let bh = p.floorY + 0.02 - crown
        let r0 = max(0, Int((crown - 0.03) / ch))

        // moon from the upper left, a little in front
        let lx = -0.38, ly = 0.78, lz = 0.50

        for r in r0..<rows {
            let wy = (Double(r) + 0.5) * ch
            for c in 0..<cols {
                let wx = (Double(c) + 0.5) * cw
                if wy >= p.floorY {
                    drawSandCell(canvas: &canvas, g: g, c: c, r: r, wx: wx, wy: wy, depth: wy - p.floorY, time: time)
                }
                let ex = (wx - bx) / bw
                guard abs(ex) < 1.05 else { continue }
                // lumpy outline
                let lumps = 0.035 * sin(ex * 9.0 + 1.3) + 0.020 * sin(ex * 23.0 + 0.4)
                let ey = (p.floorY + 0.02 - wy) / bh
                let rr = ex * ex + ey * ey
                let edge = 1 + lumps * max(0, ey)
                guard ey > -0.1, rr < edge * edge else { continue }

                // ball normal, roughened by the knobbly surface
                let knobA = sin(wx * 61.0 + sin(wy * 37.0) * 1.7)
                let knobB = sin(wy * 53.0 + wx * 11.0)
                var nx = ex + 0.10 * knobA
                var ny = max(0, ey) + 0.10 * knobB
                var nz = max(0, 1 - ex * ex - ey * ey).squareRoot() + 0.15
                let nl = (nx * nx + ny * ny + nz * nz).squareRoot()
                nx /= nl; ny /= nl; nz /= nl
                var lum = max(0, nx * lx + ny * ly + nz * lz)
                lum = 0.03 + 0.62 * pow(lum, 1.4)

                // shadow and occlusion under the cocoon
                let ox = (wx - p.cocoonX) / (p.cocoonRX * 0.95)
                let oy = (wy - (p.cocoonY + p.cocoonRY * 0.90)) / 0.10
                let occ = exp(-(ox * ox * 1.8 + oy * oy))
                lum *= 1 - 0.65 * occ
                // the base sinks into the dark sand
                lum *= 0.08 + 0.92 * smoothstep(0.0, 0.55, ey)

                var ink = Self.boulder.mix(Self.boulderLit, Float(smoothstep(0.12, 0.75, lum)))
                ink = ink.scaled(Float(0.30 + 0.90 * lum))
                // light from the cocoon film on the rock just below it
                ink = Self.add(ink, Self.mucus, Float(0.16 * occ))
                let dither = (hash2(c, r, seed &+ 19) - 0.5) * 0.10
                var glyph = g.solid(0.04 + 0.95 * lum + dither)
                var dens = 0.05 + 0.25 * lum

                // polyps out to feed: green fluorescent points, thickest on
                // the crown, twinkling slowly
                let h = hash2(c, r, seed &+ 401)
                let crownBand = smoothstep(0.55, 0.95, ey) * (1 - 0.8 * occ)
                if h > 1 - 0.30 * crownBand - 0.015 {
                    let tw = 0.5 + 0.5 * sin(time * (0.30 + 0.30 * hash2(r, c, seed &+ 9)) + h * 40)
                    let bright = (0.30 + 0.70 * tw) * (0.30 + 0.70 * crownBand)
                    ink = Self.polyp.scaled(Float(0.30 + 0.85 * bright))
                    glyph = h > 0.975 ? g.star : (h > 0.90 ? g.plus : g.colon)
                    dens = 0.30 + 0.60 * bright
                } else if lum < 0.05 {
                    continue
                }
                set(&canvas, c, r, glyph, ink, dens)
            }
        }
    }

    private func drawSandCell(
        canvas: inout GlyphCanvas, g: Glyphs, c: Int, r: Int,
        wx: Double, wy: Double, depth: Double, time: Double
    ) {
        let ripple = 0.5 + 0.5 * sin(wx * 26.0 + sin(wy * 19.0 + wx * 3.0) * 1.4 + wy * 60.0)
        let grain = hash2(c, r, seed &+ 5)
        let lip = 1 - smoothstep(0.0, 0.025, depth)
        let b = (0.06 + 0.10 * ripple + 0.14 * lip) * (1 - 0.40 * smoothstep(0.02, 0.12, depth))
        if grain > 0.10 + 1.7 * b { return }
        let glyph = b > 0.20 || grain < 0.06 ? g.colon : g.dot
        set(&canvas, c, r, glyph, Self.sand.scaled(Float(0.50 + 1.5 * b)), 0.03)
    }

    // MARK: - Far reef

    private func drawRidge(time: Double, canvas: inout GlyphCanvas, g: Glyphs, p: Pose) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let ch = canvas.cellH
        for c in 0..<cols {
            let wx = (Double(c) + 0.5) * cw
            // coral heads on the far slope, softened by distance
            let heads = abs(sin(wx * 7.3 + 0.8)) * 0.030 + abs(sin(wx * 15.1 + 2.0)) * 0.014
            let top = 0.775 - heads + 0.020 * sin(wx * 2.3 + 0.4)
            let rTop = max(0, Int(top / ch))
            guard rTop < rows else { continue }
            for r in rTop..<rows {
                let wy = (Double(r) + 0.5) * ch
                if wy > p.floorY + 0.01 { break }
                let depth = wy - top
                let rim = 1 - smoothstep(0.0, 0.025, depth)
                let tex = hash2(c, r, seed &+ 33)
                let lum = 0.04 + 0.08 * rim + 0.05 * tex
                if lum < 0.08 && tex > 0.55 { continue }
                let ink = Self.ridge.mix(Self.moon, Float(0.12 * rim)).scaled(Float(0.80 + 1.2 * lum))
                set(&canvas, c, r, g.solid(lum), ink, 0.02)
            }
        }
    }

    /// A sea rod, a branching soft coral: thick round limbs, lit from the
    /// upper left, swaying a little in the surge.
    private func drawFan(time: Double, canvas: inout GlyphCanvas, g: Glyphs, p: Pose) {
        let aspect = p.aspect
        let baseX = min(0.115 * aspect, p.cocoonX - p.cocoonRX * 0.92)
        let baseY = 0.86
        let scale = min(1.0, 0.70 + 0.25 * aspect) * 0.42
        var rng = Rand(seed: seed &+ 0xFA4)
        limb(
            canvas: &canvas, g: g, time: time,
            ax: baseX, ay: baseY, angle: -Double.pi / 2 + 0.06,
            length: scale * 0.34, radius: scale * 0.050, depth: 4, rng: &rng, phase: 0.3
        )
    }

    private func limb(
        canvas: inout GlyphCanvas, g: Glyphs, time: Double,
        ax: Double, ay: Double, angle: Double, length: Double, radius: Double,
        depth: Int, rng: inout Rand, phase: Double
    ) {
        let level = Double(4 - depth)
        let bend = (0.045 * sin(time * 0.23 + phase) + 0.020 * sin(time * 0.51 + phase * 2)) * (level + 1) * 0.6
        let a = angle + bend
        let bx = ax + cos(a) * length
        let by = ay + sin(a) * length
        let tip = radius * 0.72
        capsule(canvas: &canvas, g: g, ax: ax, ay: ay, bx: bx, by: by, r0: radius, r1: tip, depthK: level / 4)
        guard depth > 1 else {
            // polyp-tufted tip
            let c = Int(bx / canvas.cellW)
            let r = Int(by / canvas.cellH)
            set(&canvas, c, r, g.o, Self.fanTip, 0.45)
            return
        }
        let forks = depth == 4 ? 3 : 2
        for k in 0..<forks {
            let spread: Double
            if forks == 3 {
                spread = (Double(k) - 1) * rng.range(0.42, 0.62)
            } else {
                spread = (k == 0 ? -1 : 1) * rng.range(0.30, 0.55)
            }
            limb(
                canvas: &canvas, g: g, time: time,
                ax: bx, ay: by, angle: angle + spread,
                length: length * rng.range(0.66, 0.84), radius: tip * 0.92,
                depth: depth - 1, rng: &rng, phase: phase + Double(k) * 1.3 + level
            )
        }
    }

    private func capsule(
        canvas: inout GlyphCanvas, g: Glyphs,
        ax: Double, ay: Double, bx: Double, by: Double, r0: Double, r1: Double, depthK: Double
    ) {
        let cw = canvas.cellW
        let ch = canvas.cellH
        let rMax = max(r0, r1) + max(cw, ch)
        let c0 = max(0, Int((min(ax, bx) - rMax) / cw))
        let c1 = min(canvas.cols - 1, Int((max(ax, bx) + rMax) / cw) + 1)
        let rr0 = max(0, Int((min(ay, by) - rMax) / ch))
        let rr1 = min(canvas.rows - 1, Int((max(ay, by) + rMax) / ch) + 1)
        guard c0 <= c1, rr0 <= rr1 else { return }
        let dx = bx - ax, dy = by - ay
        let l2 = dx * dx + dy * dy
        guard l2 > 1e-10 else { return }
        let len = l2.squareRoot()
        // unit normal, pointing to the left of the limb on screen
        let nx = dy / len, ny = -dx / len
        let towardsLight = nx * -0.6 + ny * -0.8 > 0 ? 1.0 : -1.0
        for r in rr0...rr1 {
            let py = (Double(r) + 0.5) * ch - ay
            for c in c0...c1 {
                let px = (Double(c) + 0.5) * cw - ax
                var t = (px * dx + py * dy) / l2
                if t < 0 { t = 0 } else if t > 1 { t = 1 }
                let ox = px - dx * t, oy = py - dy * t
                let rad = r0 + (r1 - r0) * t
                // keep thin limbs at least one cell wide
                let reach = max(rad, 0.55 * cw)
                let d = (ox * ox + oy * oy).squareRoot()
                if d > reach { continue }
                let across = (ox * nx + oy * ny) / reach * towardsLight   // +1 lit side
                let cyl = max(0, 1 - across * across).squareRoot()
                let lum = (0.20 + 0.50 * cyl + 0.24 * max(0, across)) * (0.75 + 0.25 * depthK)
                var ink = Self.fan.mix(Self.fanLit, Float(smoothstep(0.35, 0.85, lum)))
                ink = ink.mix(Self.water, 0.22).scaled(Float(0.40 + 0.80 * lum))
                set(&canvas, c, r, g.solid(0.18 + 0.80 * lum), ink, 0.12 + 0.30 * lum)
            }
        }
    }

    /// Tube sponges: open-mouthed cylinders, lit from the left.
    private func drawSponges(time: Double, canvas: inout GlyphCanvas, g: Glyphs, p: Pose) {
        let aspect = p.aspect
        let cw = canvas.cellW
        let ch = canvas.cellH
        let anchor = max(0.86 * aspect, p.cocoonX + p.cocoonRX * 0.86)
        let tubes: [(Double, Double, Double)] = [
            (-0.050, 0.17, 0.020),
            (0.000, 0.27, 0.026),
            (0.052, 0.21, 0.022),
            (0.095, 0.12, 0.017),
        ]
        let baseY = 0.83
        for (i, t) in tubes.enumerated() {
            let tx = anchor + t.0
            let height = t.1
            let rad = t.2
            let lean = (Double(i) - 1.4) * 0.012
            let c0 = max(0, Int((tx - rad * 1.6 + min(0, lean)) / cw))
            let c1 = min(canvas.cols - 1, Int((tx + rad * 1.6 + max(0, lean)) / cw) + 1)
            let r0 = max(0, Int((baseY - height - rad) / ch))
            let r1 = min(canvas.rows - 1, Int(baseY / ch))
            guard c0 <= c1, r0 <= r1 else { continue }
            for r in r0...r1 {
                let wy = (Double(r) + 0.5) * ch
                let h = (baseY - wy) / height
                guard h >= 0 else { continue }
                let cx = tx + lean * h
                let flare = 1 + 0.18 * smoothstep(0.80, 1.0, h)
                let rr = rad * flare
                for c in c0...c1 {
                    let wx = (Double(c) + 0.5) * cw
                    let xn = (wx - cx) / rr
                    if abs(xn) > 1 { continue }
                    // rim ellipse at the top
                    let my = (wy - (baseY - height)) / (rr * 0.55)
                    if h > 1 && xn * xn + my * my > 1 { continue }
                    let mouth = xn * xn + my * my < 0.55
                    var lum: Double
                    var ink: Ink
                    if mouth {
                        lum = 0.10
                        ink = Self.sponge.scaled(0.18)
                    } else {
                        let cyl = (1 - xn * xn).squareRoot()
                        lum = 0.18 + 0.50 * cyl * (0.55 + 0.45 * (1 - xn) * 0.5) + 0.18 * smoothstep(0.75, 1.0, h)
                        lum *= 0.75 + 0.25 * sin(wy * 120 + Double(i))
                        ink = Self.sponge.mix(Self.water, 0.35).scaled(Float(0.40 + 0.9 * lum))
                    }
                    set(&canvas, canvas.cols > 0 ? c : 0, r, g.solid(0.15 + 0.8 * lum), ink, 0.08)
                }
            }
        }
    }

    // MARK: - Cardinalfish

    private func drawCardinals(time: Double, canvas: inout GlyphCanvas, g: Glyphs, p: Pose) {
        let cw = canvas.cellW
        let ch = canvas.cellH
        let aspect = p.aspect
        let count = 5
        let len0 = max(0.10, 0.30 * p.s)

        // the group hangs above the sleeper's tail, drifting a little
        let gx = p.cocoonX - p.cocoonRX * 0.42 + 0.025 * sin(time * 0.045)
        let gy = max(0.11, p.cocoonY - p.cocoonRY - 0.065) + 0.010 * sin(time * 0.061 + 0.5)
        let slots: [(Double, Double)] = [(-0.10, 0.02), (0.06, -0.05), (0.16, 0.05), (-0.22, -0.06), (0.30, -0.02)]

        for i in 0..<count {
            let h1 = hash2(i, 11, seed)
            let h2 = hash2(i, 23, seed)
            let depthK = i < 3 ? 1.0 - 0.15 * Double(i) : 0.45 - 0.1 * Double(i - 3)   // 1 near, ~0.35 far
            let len = len0 * (0.62 + 0.38 * depthK)
            let spread = min(1.0, aspect / 1.5)
            let ox = slots[i].0 * spread + 0.018 * sin(time * (0.08 + 0.04 * h2) + h1 * 6.28)
            let oy = slots[i].1 + 0.010 * sin(time * (0.10 + 0.04 * h1) + h2 * 6.28)
            let fx = gx + ox
            let fy = gy + oy
            let facing: Double = i == 2 ? 1 : -1
            let pitch = 0.07 * sin(time * 0.07 + h1 * 9)
            let beat = sin(time * (1.4 + 0.5 * h2) + h1 * 20)
            let fog = Float(0.70 * (1 - depthK))
            let cp = cos(pitch), sp = sin(pitch)

            let hl = len / 2
            let c0 = max(0, Int((fx - hl * 1.6) / cw))
            let c1 = min(canvas.cols - 1, Int((fx + hl * 1.6) / cw) + 1)
            let r0 = max(0, Int((fy - hl * 0.9) / ch))
            let r1 = min(canvas.rows - 1, Int((fy + hl * 0.9) / ch) + 1)
            guard c0 <= c1, r0 <= r1 else { continue }

            for r in r0...r1 {
                let wy = (Double(r) + 0.5) * ch
                for c in c0...c1 {
                    let wx = (Double(c) + 0.5) * cw
                    let du = (wx - fx) / hl * facing
                    let dv = (fy - wy) / hl
                    let u = du * cp + dv * sp
                    let v = -du * sp + dv * cp
                    var ink: Ink
                    var lum: Double
                    // deep body, big head
                    let half = 0.46 * pow(max(0, 1 - pow(abs(u - 0.08) / 0.92, 2.0)), 0.6)
                    if u > -0.84 && u < 1.0 && abs(v) < half {
                        let q = v / max(0.02, half)
                        lum = 0.30 + 0.62 * smoothstep(-1.0, 0.85, q)
                        ink = Self.cardinal.mix(Self.cardinalPale, Float(smoothstep(0.3, 1.0, q) * 0.5))
                        // a dark bar through the eye, and a dusky saddle
                        let bar = abs(v - 0.06 - (u - 0.55) * -0.15)
                        if u > 0.25 && bar < 0.07 { ink = ink.mix(Self.cardinalDark, 0.8) }
                        // eye: big and dark, with a bright ring
                        let eu = u - 0.55, ev = v - 0.07
                        let e2 = eu * eu + ev * ev
                        if e2 < 0.18 * 0.18 {
                            ink = e2 < 0.10 * 0.10 ? Self.pupil : Self.iris
                            lum = 0.85
                        }
                    } else if u <= -0.74 && u > -1.36 {
                        // forked tail, beating
                        let k = (-0.74 - u) / 0.62
                        let vv = v - 0.08 * beat * k
                        let fork = abs(abs(vv) - 0.22 * k - 0.02)
                        guard fork < 0.09 + 0.05 * k else { continue }
                        ink = Self.cardinal.mix(Self.finRose, 0.35)
                        lum = 0.45
                    } else if v > 0 && u > -0.5 && u < 0.35 && v < half + 0.14 * sin(Double.pi * (u + 0.5) / 0.85) {
                        // the two dorsal fins, as one soft crest
                        ink = Self.cardinal.mix(Self.finRose, 0.5)
                        lum = 0.40
                    } else {
                        continue
                    }
                    ink = ink.scaled(Float(0.40 + 0.85 * lum)).mix(Self.water, fog)
                    set(&canvas, c, r, g.solid(0.28 + 0.66 * lum * (0.55 + 0.45 * depthK)), ink, 0.25 + 0.45 * depthK)
                }
            }
        }
    }

    // MARK: - Water and light

    private func drawShafts(time: Double, canvas: inout GlyphCanvas, g: Glyphs) {
        let cols = canvas.cols
        let rows = canvas.rows
        let cw = canvas.cellW
        let ch = canvas.cellH
        let aspect = canvas.worldAspect

        for b in 0..<4 {
            let topX = (0.18 + 0.24 * Double(b) + 0.06 * hash2(b, 3, seed)) * aspect
            let width = (0.050 + 0.040 * hash2(b, 5, seed)) * aspect
            let slope = 0.22 + 0.10 * hash2(b, 7, seed)
            let phase = hash2(b, 9, seed) * 6.28
            let breathe = 0.55 + 0.45 * sin(time * 0.045 + phase)
            let strength = 0.08 + 0.05 * hash2(b, 11, seed)

            for r in 0..<rows {
                let wy = (Double(r) + 0.5) * ch
                let fade = (1 - 0.6 * wy) * smoothstep(0.80, 0.50, wy)
                guard fade > 0.03 else { continue }
                let centre = topX - slope * wy
                let c0 = max(0, Int((centre - width) / cw))
                let c1 = min(cols - 1, Int((centre + width) / cw) + 1)
                guard c0 <= c1 else { continue }
                for c in c0...c1 {
                    let wx = (Double(c) + 0.5) * cw
                    let off = abs(wx - centre) / width
                    if off > 1 { continue }
                    let edge = (1 - off * off)
                    let d = strength * edge * edge * fade * breathe
                    // sparse streaks along the beam
                    let streak = hash2(c, Int(Double(r) * 0.34 + Double(c) * 0.12), seed &+ UInt64(b * 7 + 1))
                    if streak > d * 2.8 { continue }
                    let ink = Self.moon.mix(Self.water, 0.55).scaled(Float(0.5 + 1.6 * d))
                    set(&canvas, c, r, g.slash, ink, 0.02)
                }
            }
        }
    }

    /// Marine snow. Layer 0 is far and faint, layer 1 drifts in front.
    private func drawSnow(time: Double, canvas: inout GlyphCanvas, g: Glyphs, layer: Int) {
        let cols = canvas.cols
        let rows = canvas.rows
        let aspect = canvas.worldAspect
        let count = layer == 0 ? 120 : 26
        let salt: UInt64 = layer == 0 ? 71 : 171
        for i in 0..<count {
            let hx = hash2(i, 71, seed &+ salt)
            let hy = hash2(i, 79, seed &+ salt)
            let hs = hash2(i, 83, seed &+ salt)
            let speed = (layer == 0 ? 0.003 : 0.007) + 0.006 * hs
            let x = hx * aspect + sin(time * 0.07 + Double(i) * 1.7) * 0.010 * aspect
            var y = hy + time * speed
            y -= floor(y)
            let fade = smoothstep(0.0, 0.10, y) * smoothstep(1.0, 0.86, y)
            let b = (layer == 0 ? 0.22 : 0.45) * (0.5 + 0.5 * hs) * fade
            guard b > 0.04 else { continue }
            let c = Int(x / aspect * Double(cols))
            let r = Int(y * Double(rows))
            guard c >= 0, c < cols, r >= 0, r < rows else { continue }
            if layer == 0 && canvas.cells[r * cols + c].glyph > 0 { continue }
            let glyph = layer == 1 && hs > 0.6 ? g.tick : g.dot
            set(&canvas, c, r, glyph, Self.snowInk.scaled(Float(0.4 + b)), Double(b) * 0.2)
        }
    }
}
