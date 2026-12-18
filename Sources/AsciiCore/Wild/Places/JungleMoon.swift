import Foundation

/// The gap above the langur's branch and its broken image in the pool.
/// All lengths are in cell heights, including the horizontal ones.
struct JungleMoon {
    static let gap = SIMD2<Float>(0.738, 0.128)
    private var axis: Float = 0
    private var strength: Float = 0

    mutating func draw(_ buf: CellBuffer, center: V3, aspect: Float, strength: Float, time: Float) {
        self.strength = 0
        guard center.x.isFinite, center.y.isFinite, aspect > 0, center.z > 0,
              center.x >= 0, center.x < Float(buf.cols), center.y >= 0, center.y < Float(buf.rows) else { return }
        self.strength = strength
        axis = center.x
        let radius = max(1.35, Float(buf.rows) * 0.028)
        let drift = 0.07 * sin(0.57 * time) + 0.035 * sin(1.37 * time)
        let pearl = rgb(228,248,255), haze = rgb(92,179,255)
        // A few fans of light separated by the hanging leaves. Wind moves
        // the edges of the beams across a fixed pattern of mist.
        for r in 0..<buf.rows {
            let y = (Float(r) + 0.5 - center.y) / radius
            if y > 24 { break }
            if y < -5 { continue }
            let reach = radius * aspect
            let left = max(0, Int(axis - max(5, 1.35 * y) * reach))
            let right = min(buf.cols, Int(axis + max(5, 0.35 * y) * reach) + 1)
            let fade = smooth(24, 5, y) * smooth(0.7, 3.7, y)
            let w = 0.43 + 0.087 * max(y, 0)
            for c in left..<right {
                guard buf.mat[r * buf.cols + c] == Mat.empty else { continue }
                let x = (Float(c) + 0.5 - axis) / reach
                let d = (x*x + y*y).squareRoot()
                let h = hash01(c &* 17, r &* 29)
                let g: UInt8
                let color: V3
                if d <= 1.01 {
                    let sea = smooth(0.38, 0.72, vnoise(2.9 * x + 1.5, 3.8 * y))
                    let rim = smooth(0.73, 1.03, d)
                    let value = 1 - 0.52 * sea * (1 - rim)
                    g = d > 0.96 ? (abs(y) > 0.74 ? ch("=") : ch("|")) :
                        (sea > 0.81 && rim < 0.42 ? ch("+") : h > value - 0.26 ? ch("#") : ch("@"))
                    color = lerp(haze, pearl, value)
                } else {
                    let mist = smooth(4.8, 0.95, d)
                    let a = smooth(w, 0, abs(x + y * 0.79 + drift))
                    let b = smooth(w * 0.61, 0, abs(x + y * 0.47 - 0.53 - drift))
                    let cut = smooth(w * 0.43, 0, abs(x + y * 1.11 + 0.35))
                    let dust = 0.86 + 0.14 * sin(2.83 * y - 1.3 * x + 0.37 * time)
                    let ray = (a + 0.88 * b + 0.61 * cut) * fade * dust
                    let light = 0.63 * mist + 1.60 * ray
                    guard h < min(0.90, light * 1.10) else { continue }
                    g = ray > 0.16 && h > 0.17 ? (h > 0.72 ? ch("+") : ch("/")) :
                        h > 0.54 ? ch("+") : h > 0.23 ? ch(":") : ch(".")
                    color = haze * (0.27 + 0.68 * light) * (0.82 + 0.18 * h)
                }
                buf.plot(V3(Float(c), Float(r), 1e5), g, color * strength)
            }
        }
    }

    /// Each surface ripple borrows a different slice of the disc. The
    /// broken column widens towards the viewer. Keep toes and rings clear.
    func reflect(_ buf: CellBuffer, time: Float, tags: [UInt8]) {
        guard strength > 0, tags.count == buf.cols * buf.rows else { return }
        let unit = Float(buf.cols) * 0.032
        let start = max(0, Int(axis - 5 * unit))
        let end = min(buf.cols, Int(axis + 5 * unit) + 1)
        for r in 0..<buf.rows {
            let v = Float(r) / Float(buf.rows)
            let h = hash01(r, 941)
            let wave = sin(1.27 * time + h * 14 + v * 96)
            let crest = 0.55 + 0.45 * sin(1.91 * time - v * 172 + h * 7)
            let width = unit * (0.62 + 0.88 * smooth(0.76, 1, v))
            let mid = axis + width * (0.48 * wave + 0.86 * (h - 0.5))
            for c in start..<end {
                let i = r * buf.cols + c
                guard buf.mat[i] == Mat.water, tags[i] == 0 else { continue }
                let x = (Float(c) + 0.5 - mid) / width
                let band = x * (1.25 + h) + 0.48 * wave + h * 4
                let f = abs(band - band.rounded())
                let split = smooth(0.5, 0.29, f)
                let scatter = smooth(3.6, 0.25, abs(x)) * (0.2 + 0.6 * crest)
                let path = smooth(1.13 + h, 0.12, abs(x)) * (0.22 + 0.85 * crest)
                let value = (path + 0.38 * scatter) * split
                guard value > 0.10 else { continue }
                let tone = lerp(rgb(42,136,248), rgb(219,248,255), smooth(0.22, 1.1, value))
                let shine = tone * min(1, 0.27 + value)
                buf.color[i] = lerp(buf.color[i], shine, strength * smooth(0.1, 0.36, value))
                if buf.glyph[i] == 0 || strength > 0.5 {
                    buf.glyph[i] = value > 0.60 ? ch("=") : value > 0.25 ? ch("-") : ch("_")
                }
            }
        }
    }
}
