import Foundation

/// The reference plate: a small school crossing a coral shelf just before dawn.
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
            top: Ink(0x0A1622),
            bottom: Ink(0x010306),
            light: Ink(r: 0.010, g: 0.024, b: 0.036),
            glowInk: Ink(0xC25E2E),
            lightCenter: SIMD2(0.50, 0.12),
            lightRadius: 1.1,
            vignette: 0.7
        )
    }

    public var glowStrength: Float { 0.11 }

    private static let bone = Ink(0xF4ECDC)
    private static let boneDim = Ink(0xC4BAAA)
    private static let amber = Ink(0xF08A4A)
    private static let amberDeep = Ink(0xB0522A)
    private static let rust = Ink(0x7E3520)
    private static let rustDim = Ink(0x4A2015)
    private static let steel = Ink(0x5E7180)
    private static let dim = Ink(0x1C2A34)

    private struct Swimmer {
        var x: Double
        var y: Double
        var length: Double
        var dir: Double
        var speed: Double
        var phase: Double
        var silver: Bool
        var angle: Double
    }

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        drawParticles(time: time, canvas: &canvas)

        drawCoral(time: time, canvas: &canvas, base: SIMD2(0.06, 1.05), size: 0.26, seed: seed &+ 11)
        drawCoral(time: time, canvas: &canvas, base: SIMD2(0.34, 1.08), size: 0.15, seed: seed &+ 23)
        drawCoral(time: time, canvas: &canvas, base: SIMD2(1.50, 1.05), size: 0.22, seed: seed &+ 37)
        drawAnemone(time: time, canvas: &canvas, base: SIMD2(0.72, 1.03), count: 26, seed: seed &+ 5)

        let swimmers = [
            Swimmer(x: 0.80, y: 0.47, length: 0.265, dir: 1, speed: 0.010, phase: 0.0, silver: false, angle: -0.05),
            Swimmer(x: 1.22, y: 0.61, length: 0.185, dir: -1, speed: 0.008, phase: 1.9, silver: true, angle: 0.08),
            Swimmer(x: 0.28, y: 0.60, length: 0.135, dir: 1, speed: 0.012, phase: 3.4, silver: false, angle: 0.05),
            Swimmer(x: 1.38, y: 0.33, length: 0.090, dir: -1, speed: 0.013, phase: 5.0, silver: true, angle: -0.10),
        ]

        for (i, f) in swimmers.enumerated() {
            let span = canvas.worldAspect + 1.2
            var x = f.x + f.dir * f.speed * time
            x = x.truncatingRemainder(dividingBy: span)
            if x < -0.6 { x += span }
            let bob = sin(time * 0.40 + f.phase) * 0.006
            drawFish(
                canvas: &canvas,
                center: SIMD2(x, f.y + bob),
                length: f.length,
                dir: f.dir,
                time: time + f.phase,
                silver: f.silver,
                angle: f.angle,
                seed: seed &+ UInt64(i * 97)
            )
        }

        drawBubbles(time: time, canvas: &canvas, x: 0.10, rate: 0.040, count: 9, seed: seed &+ 61)
        drawBubbles(time: time, canvas: &canvas, x: 0.34, rate: 0.055, count: 5, seed: seed &+ 71)
        drawBubbles(time: time, canvas: &canvas, x: 1.48, rate: 0.035, count: 8, seed: seed &+ 83)
    }

    // MARK: - Fish

    private func drawFish(
        canvas: inout GlyphCanvas,
        center: SIMD2<Double>,
        length: Double,
        dir: Double,
        time: Double,
        silver: Bool,
        angle: Double,
        seed: UInt64
    ) {
        let cw = canvas.cellW
        let ch = canvas.cellH
        let cx = center.x / cw
        let cy = center.y / ch
        let a = length / cw                 // cells, u in -1...1 across the body
        let b = 0.355 * length / ch          // cells, half height
        guard a >= 2, b >= 1 else { return }

        let rows = canvas.rows
        let cols = canvas.cols

        let warm = silver ? Self.boneDim : Self.amber
        let deep = silver ? Self.steel : Self.amberDeep
        let pale = Self.bone
        let shadeInk = silver ? Self.steel : Self.rust

        let rimSet: [Character] = ["#", "%", "@", "&"]
        let topSet: [Character] = ["O", "0", "8", "X", "N", "%", "#"]
        let bellySet: [Character] = ["0", "8", "O", "Q", "D", "&"]
        let midSet: [Character] = ["#", "%", "X", "N"]

        func run(_ set: [Character], _ row: Int, _ col: Int, _ width: Int) -> Character {
            let offset = Int(hash2(row, 31, seed) * Double(width))
            let segment = (col + offset) / max(1, width)
            let pick = Int(hash2(segment, row, seed &+ 5) * Double(set.count)) % set.count
            return set[pick]
        }

        /// Half height as a fraction of b, along the body.
        func profile(_ u: Double) -> Double {
            if u < -0.98 || u > 1.0 { return 0 }
            if u > 0.25 {
                let t = (u - 0.25) / 0.75
                return pow(max(0, 1 - t * t), 0.62)
            }
            let t = (0.25 - u) / 1.23
            return max(0, 1 - 0.82 * pow(t, 1.25))
        }

        let shear = -angle * b
        let r0 = max(0, Int(cy - b - 1.2))
        let r1 = min(rows - 1, Int(cy + b + 1.2))
        guard r0 <= r1 else { return }

        for r in r0...r1 {
            let t = (cy - (Double(r) + 0.5)) / b
            guard abs(t) <= 1 else { continue }
            let at = abs(t)

            // find the horizontal extent of the body at this row
            var uMin = 1.2
            var uMax = -1.2
            var u = -1.0
            while u <= 1.001 {
                if profile(u) >= at {
                    uMin = min(uMin, u)
                    uMax = max(uMax, u)
                }
                u += 0.02
            }
            guard uMax >= uMin else { continue }

            var left = uMin * a
            let right = uMax * a

            // fan tail with a notch
            var isTailSpan = false
            let tailReach = 0.42
            if at < 0.90 {
                let tailStart = (-0.98 - tailReach * (1 - at / 0.90)) * a
                if tailStart < left {
                    left = tailStart
                    isTailSpan = true
                }
            }

            let x0 = Int(ceil(cx + left * dir + shear))
            let x1 = Int(floor(cx + right * dir + shear))
            let lo = max(0, min(x0, x1))
            let hi = min(cols - 1, max(x0, x1))
            guard lo <= hi else { continue }

            for c in lo...hi {
                let local = (Double(c) + 0.5 - cx - shear) * dir
                let uu = local / a
                if uu < uMin || uu > uMax {
                    // tail, if this row has one
                    guard isTailSpan else { continue }
                    // V notch growing toward the trailing edge
                    let depth = (-uu - 0.98) / 0.42
                    if depth > 0.15 && at < 0.34 * depth { continue }
                    let edge = abs(t) > 0.62
                    let ink = edge ? deep : warm
                    let glyph: Character = edge
                        ? (t > 0 ? "\\" : "/")
                        : (abs(t) > 0.20 ? "N" : "X")
                    canvas.put(
                        x: c, y: r,
                        glyph: canvas.glyphIndex(of: glyph),
                        ink: ink, density: 0.55
                    )
                    continue
                }

                // carved eye, with a bright rim
                let eu = (uu - 0.62) / 0.07
                let et = (t - 0.18) / 0.26
                let eyeD = eu * eu + et * et
                if eyeD < 1.0 { continue }
                if eyeD < 2.6 {
                    canvas.put(x: c, y: r, glyph: canvas.glyphIndex(of: "@"), ink: pale, density: 1)
                    continue
                }

                // mouth: a short notch at the nose
                if uu > 0.965 && at < 0.09 { continue }

                // Smooth vertical shade, one glyph per row: the reference's
                // long horizontal runs come from this, not from random letters.
                let qt = (t + 1) * 0.5
                var shade = 0.93 - 0.34 * qt
                var ink = t > -0.46 ? warm : pale
                if abs(t) < 0.055 {
                    ink = shadeInk
                    shade = 0.44
                }
                if at > 0.95 {
                    ink = Self.boneDim
                    shade = 0.58
                }
                if t < -0.34 && t > -0.62 {
                    shade = 0.84
                }
                // a little row-to-row drift so the bands are not perfectly even
                shade += 0.012 * (hash2(r, 11, seed) - 0.5)

                canvas.put(
                    x: c, y: r,
                    glyph: canvas.glyphIndex(for: shade),
                    ink: ink, density: 1
                )
            }
        }

        // dorsal fin
        let finRows = max(1, Int(b * 0.30))
        for k in 1...finRows {
            let ft = Double(k) / Double(finRows)
            let t = 1.0 + ft * 0.30
            let r = Int((cy - t * b).rounded())
            guard r >= 0, r < rows else { continue }
            let u0 = -0.58 + 0.26 * ft
            let u1 = 0.02 - 0.16 * ft
            for c in 0..<cols {
                let local = (Double(c) + 0.5 - cx - shear) * dir / a
                guard local >= u0, local <= u1 else { continue }
                canvas.put(
                    x: c, y: r,
                    glyph: canvas.glyphIndex(of: run(rimSet, r, c, 6)),
                    ink: deep, density: 0.7
                )
            }
        }

        // ventral fin
        for k in 1...finRows {
            let ft = Double(k) / Double(finRows)
            let t = 1.0 + ft * 0.24
            let r = Int((cy + t * b).rounded())
            guard r >= 0, r < rows else { continue }
            let u0 = 0.12 + 0.08 * ft
            let u1 = 0.44 - 0.14 * ft
            for c in 0..<cols {
                let local = (Double(c) + 0.5 - cx - shear) * dir / a
                guard local >= u0, local <= u1 else { continue }
                canvas.put(
                    x: c, y: r,
                    glyph: canvas.glyphIndex(of: "="),
                    ink: deep, density: 0.6
                )
            }
        }
    }

    // MARK: - Coral

    private func drawCoral(time: Double, canvas: inout GlyphCanvas, base: SIMD2<Double>, size: Double, seed: UInt64) {
        var rng = Rand(seed: seed)

        // dark reef bed behind everything
        for i in 0..<Int(size * 400) {
            let x = base.x + rng.range(-size * 0.9, size * 0.9)
            let y = 0.94 + rng.range(0, 0.06)
            canvas.plot(x, y, character: rng.unit() > 0.5 ? ":" : ",", ink: Self.rustDim, density: 0.35)
        }

        for b in 0..<9 {
            let f = Double(b) / 8.0 - 0.5
            let angle = -Double.pi / 2 + f * 1.75
            branch(
                canvas: &canvas,
                point: base,
                angle: angle,
                length: size * (0.44 + 0.14 * hash2(b, 7, seed)),
                depth: 4,
                time: time,
                rng: &rng
            )
        }
    }

    private func branch(
        canvas: inout GlyphCanvas,
        point: SIMD2<Double>,
        angle: Double,
        length: Double,
        depth: Int,
        time: Double,
        rng: inout Rand
    ) {
        guard depth > 0, length > 0.007 else {
            canvas.plot(point.x, point.y, character: "o", ink: Self.rust, density: 0.7)
            return
        }
        let sway = sin(time * 0.30 + Double(depth) + point.x * 6) * 0.020
        let end = SIMD2(point.x + cos(angle + sway) * length, point.y + sin(angle + sway) * length)
        let ink = depth >= 3 ? Self.rust : Self.rustDim
        // two parallel passes read as a thicker branch at cell resolution
        canvas.stroke([point, end], ink: ink, density: 0.9)
        canvas.stroke([
            SIMD2(point.x + 0.003, point.y),
            SIMD2(end.x + 0.003, end.y),
        ], ink: ink, density: 0.8)

        if depth == 1 {
            canvas.plot(end.x, end.y, character: "o", ink: Self.rust, density: 0.6)
        }

        let children = depth > 2 ? 2 : 2
        for _ in 0..<children {
            let spread = rng.range(-0.50, 0.50)
            branch(
                canvas: &canvas,
                point: end,
                angle: angle + spread,
                length: length * rng.range(0.62, 0.78),
                depth: depth - 1,
                time: time,
                rng: &rng
            )
        }
    }

    // MARK: - Anemone

    private func drawAnemone(time: Double, canvas: inout GlyphCanvas, base: SIMD2<Double>, count: Int, seed: UInt64) {
        for i in 0..<count {
            let f = Double(i) / Double(count - 1) - 0.5
            let lean = f * 1.05
            let len = 0.085 + 0.045 * hash2(i, 3, seed)
            var points: [SIMD2<Double>] = []
            let steps = 7
            for s in 0...steps {
                let t = Double(s) / Double(steps)
                let sway = sin(time * 0.75 + Double(i) * 0.9 + t * 1.6) * 0.045 * t
                let x = base.x + lean * t * t + sway
                let y = base.y - len * t
                points.append(SIMD2(x, y))
            }
            canvas.stroke(points, ink: Self.rust, density: 0.55)
            if let tip = points.last {
                canvas.plot(tip.x, tip.y, character: "'", ink: Self.boneDim, density: 0.55)
            }
        }
    }

    // MARK: - Atmosphere

    private func drawParticles(time: Double, canvas: inout GlyphCanvas) {
        var rng = Rand(seed: seed &+ 101)
        for _ in 0..<90 {
            let bx = rng.range(0, canvas.worldAspect)
            let by = rng.range(0, 1)
            let phase = rng.range(0, 6.28)
            let speed = rng.range(0.001, 0.006)
            let x = bx + sin(time * 0.05 + phase) * 0.01
            let y = (by + time * speed).truncatingRemainder(dividingBy: 1.0)
            canvas.plot(x, y, character: ".", ink: Self.dim, density: 0.10)
        }
    }

    private func drawBubbles(time: Double, canvas: inout GlyphCanvas, x: Double, rate: Double, count: Int, seed: UInt64) {
        var rng = Rand(seed: seed)
        for i in 0..<count {
            let phase = rng.range(0, 1.4)
            let speed = rate * rng.range(0.8, 1.25)
            let big = rng.unit() > 0.55
            let drift = rng.range(0.004, 0.016)
            let y = 1.03 - ((time * speed + phase).truncatingRemainder(dividingBy: 1.15))
            guard y > -0.02, y < 1.03 else { continue }
            let xx = x + sin(time * 1.4 + Double(i)) * drift
            canvas.plot(xx, y, character: big ? "o" : ".", ink: Self.steel, density: big ? 0.45 : 0.3)
        }
    }
}
