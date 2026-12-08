import Foundation

/// A rooftop at 01:30, rain over a low skyline. First pass.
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
            top: Ink(0x04070C),
            bottom: Ink(0x080B11),
            light: Ink(r: 0.015, g: 0.018, b: 0.024),
            glowInk: Ink(0xD89A54),
            lightCenter: SIMD2(0.5, 0.62),
            lightRadius: 0.9,
            vignette: 0.58
        )
    }

    public var glowStrength: Float { 0.5 }

    private static let sodium = Ink(0xD89A54)
    private static let grey = Ink(0xC7CDD6)
    private static let slate = Ink(0x39424E)
    private static let deep = Ink(0x141A22)
    private static let red = Ink(0xB54A38)

    public func draw(time: Double, canvas: inout GlyphCanvas) {
        let w = canvas.worldAspect
        let horizon = 0.72

        // skyline band
        var x = 0.0
        var rng = Rand(seed: seed)
        while x < w {
            let bw = rng.range(0.035, 0.10)
            let bh = rng.range(0.025, 0.13)
            let top = horizon - bh
            let cols = max(1, Int(bw / canvas.cellW))
            let rows = max(1, Int(bh / canvas.cellH))
            for cy in 0..<rows {
                let wy = top + Double(cy) * canvas.cellH
                for cx in 0..<cols {
                    let wx = x + Double(cx) * canvas.cellW
                    let lit = hash2(Int(wx * 900), Int(wy * 900), seed) > 0.82
                    let ink = lit ? Self.sodium : Self.deep
                    let d = lit ? 0.85 : 0.35
                    canvas.plot(wx, wy, glyph: canvas.glyphIndex(for: d), ink: ink, density: lit ? 0.7 : 0.2)
                }
            }
            x += bw + rng.range(0.002, 0.01)
        }

        // horizon line
        canvas.stroke([SIMD2(0, horizon), SIMD2(w, horizon)], ink: Self.slate, density: 0.5)

        // parapet
        canvas.stroke([SIMD2(0, 0.92), SIMD2(w, 0.92)], ink: Self.grey.mix(Self.deep, 0.7), density: 0.8)
        for i in 0..<Int(w / 0.06) {
            canvas.plot(Double(i) * 0.06, 0.95, character: ":", ink: Self.deep, density: 0.4)
        }

        // water tank
        let tankX = 0.22
        let tankTop = 0.55
        let tankW = 0.20
        let tankH = 0.20
        canvas.stroke([
            SIMD2(tankX, tankTop), SIMD2(tankX + tankW, tankTop),
            SIMD2(tankX + tankW, tankTop + tankH), SIMD2(tankX, tankTop + tankH),
            SIMD2(tankX, tankTop),
        ], ink: Self.slate, density: 0.7)
        canvas.stroke([SIMD2(tankX + 0.02, tankTop - 0.04), SIMD2(tankX + tankW * 0.5, tankTop)],
                      ink: Self.slate, density: 0.6)
        canvas.stroke([SIMD2(tankX + tankW - 0.02, tankTop - 0.04), SIMD2(tankX + tankW * 0.5, tankTop)],
                      ink: Self.slate, density: 0.6)
        canvas.stroke([SIMD2(tankX + 0.03, tankTop + tankH), SIMD2(tankX + 0.03, 0.92)], ink: Self.deep, density: 0.5)
        canvas.stroke([SIMD2(tankX + tankW - 0.03, tankTop + tankH), SIMD2(tankX + tankW - 0.03, 0.92)],
                      ink: Self.deep, density: 0.5)

        // rain
        for i in 0..<260 {
            let bx = hash2(i, 5, seed) * (w + 0.2) - 0.1
            let speed = 0.22 + hash2(i, 6, seed) * 0.35
            let y = (hash2(i, 7, seed) + time * speed).truncatingRemainder(dividingBy: 1.0)
            let ink = y > horizon ? Self.grey : Self.slate
            canvas.plot(bx, y, character: "|", ink: ink, density: y > horizon ? 0.45 : 0.25)
        }
    }
}
