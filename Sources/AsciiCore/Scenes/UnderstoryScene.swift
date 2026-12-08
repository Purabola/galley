import Foundation

/// Fog, trunks and a mycelium pulse under the soil. First pass; the art pass
/// comes after the engine is settled.
public struct UnderstoryScene: Plate {
    public static let id = "understory"
    public static let title = "Understory"
    public static let subtitle = "05:40 · fog"

    public let seed: UInt64

    public init(seed: UInt64 = 0x5EED_0540) {
        self.seed = seed
    }

    public var background: Backdrop {
        Backdrop(
            top: Ink(0x080D0C),
            bottom: Ink(0x030504),
            light: Ink(r: 0.020, g: 0.030, b: 0.026),
            glowInk: Ink(0xD9A05B),
            lightCenter: SIMD2(0.42, 0.45),
            lightRadius: 0.75,
            vignette: 0.62
        )
    }

    public var glowStrength: Float { 0.4 }

    private static let mist = Ink(0xD7DEE0)
    private static let sage = Ink(0x6E8B5A)
    private static let lichen = Ink(0xC9D3B0)
    private static let bark = Ink(0x2A2E28)
    private static let amber = Ink(0xD9A05B)
    private static let fog = Ink(0x9AA8A6)

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let w = canvas.worldAspect

        // canopy band
        for y in 0..<Int(Double(canvas.rows) * 0.42) {
            for x in 0..<canvas.cols {
                let wx = (Double(x) + 0.5) / Double(canvas.cols) * w
                let wy = (Double(y) + 0.5) / Double(canvas.rows)
                let gust = sin(wx * 2.2 - time * 0.55) * 0.035
                let cover = 1.0 - smoothstep(0.02, 0.42, wy + gust)
                let n = hash2(x, y, seed) * 0.5 + 0.5
                let d = cover * n
                guard d > 0.30 else { continue }
                let ink = d > 0.75 ? Self.sage : Self.bark.mix(Self.sage, 0.3)
                canvas.put(x: x, y: y, glyph: canvas.glyphIndex(for: d), ink: ink, density: 0.4)
            }
        }

        // trunks
        let trunks: [(Double, Double, Double, Double)] = [
            (0.06, 0.16, 0.010, 0.9),
            (0.19, 0.09, 0.020, 0.55),
            (0.31, 0.12, 0.014, 0.35),
            (1.22, 0.13, 0.016, 0.45),
            (1.38, 0.10, 0.022, 0.6),
            (1.52, 0.15, 0.012, 0.85),
        ]
        for (x, _, width, depth) in trunks {
            let lean = sin(time * 0.12 + x * 9) * 0.004
            var pts: [SIMD2<Double>] = []
            for s in 0...10 {
                let t = Double(s) / 10
                pts.append(SIMD2(x + lean * t + width * 0.5 * sin(t * 2 + x * 5), 0.30 + t * 0.72))
            }
            let ink = Self.bark.mix(Self.mist, Float(0.18 * (1 - depth)))
            canvas.stroke(pts, ink: ink, density: 0.7, weight: width)
            canvas.stroke(pts, ink: Self.mist.mix(ink, 0.35), density: 0.4)
        }

        // ground
        for x in 0..<canvas.cols {
            let wx = (Double(x) + 0.5) / Double(canvas.cols) * w
            let h = 0.995 + sin(wx * 7) * 0.004
            canvas.plot(wx, h, character: ":", ink: Self.bark, density: 0.5)
        }

        // mycelium pulse
        var rng = Rand(seed: seed)
        for _ in 0..<26 {
            let x0 = rng.range(0.04, w - 0.04)
            let y0 = rng.range(0.90, 0.99)
            let x1 = x0 + rng.range(-0.09, 0.09)
            let y1 = y0 + rng.range(-0.03, 0.03)
            let pulse = pow(max(0, sin(time * 0.25 + x0 * 3)), 8)
            let ink = Self.bark.mix(Self.amber, Float(pulse))
            canvas.stroke([SIMD2(x0, y0), SIMD2(x1, y1)], ink: ink, density: 0.30 + 0.5 * pulse)
        }

        // fog
        for i in 0..<90 {
            let bx = hash2(i, 1, seed) * w
            let by = hash2(i, 2, seed) * 0.72 + 0.2
            let x = (bx + time * 0.0025 * (0.5 + hash2(i, 3, seed))).truncatingRemainder(dividingBy: w)
            canvas.plot(x, by, character: ",", ink: Self.fog, density: 0.10)
        }
    }
}
