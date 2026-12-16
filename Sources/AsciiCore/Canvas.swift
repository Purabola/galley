import Foundation

public struct Cell {
    public var ink: Ink = .clear
    /// 1-based glyph index into the ramp. 0 means an empty cell.
    public var glyph: UInt8 = 0
    public var density: Float = 0
    /// Extra light this cell gives the glow, apart from its own ink: a soft halo behind a glyph (an animal's eyeshine)
    /// that does not change the glyph's colour. Clear for almost every cell.
    public var glow: Ink = .clear

    public init() {}
}

/// The low-resolution character grid that a scene paints into.
/// Scenes work in world units: x runs 0...worldAspect, y runs 0...1, so a
/// circle stays round whatever the display shape.
public struct GlyphCanvas {
    public let cols: Int
    public let rows: Int
    public let cellAspect: Double
    public let worldAspect: Double
    public let ramp: [Character]
    public var cells: [Cell]

    public init(cols: Int, rows: Int, cellAspect: Double, ramp: [Character]) {
        self.cols = max(1, cols)
        self.rows = max(1, rows)
        self.cellAspect = cellAspect
        self.worldAspect = Double(self.cols) / Double(self.rows) * cellAspect
        self.ramp = ramp
        self.cells = Array(repeating: Cell(), count: self.cols * self.rows)
    }

    public var cellW: Double { worldAspect / Double(cols) }
    public var cellH: Double { 1.0 / Double(rows) }

    @inline(__always)
    public func cellIndex(_ x: Int, _ y: Int) -> Int? {
        guard x >= 0, x < cols, y >= 0, y < rows else { return nil }
        return y * cols + x
    }

    @inline(__always)
    public func glyphIndex(for density: Double) -> UInt8 {
        let d = max(0, min(1, density))
        let n = ramp.count
        guard n > 0 else { return 0 }
        return UInt8(Int((d * Double(n - 1)).rounded()) + 1)
    }

    public func glyphIndex(of character: Character) -> UInt8 {
        guard let idx = ramp.firstIndex(of: character) else { return 0 }
        return UInt8(idx + 1)
    }

    public mutating func put(x: Int, y: Int, glyph: UInt8, ink: Ink, density: Float = 1) {
        guard let i = cellIndex(x, y), glyph > 0 else { return }
        cells[i].glyph = glyph
        cells[i].ink = ink
        cells[i].density = max(cells[i].density, density)
    }

    public mutating func put(x: Int, y: Int, character: Character, ink: Ink, density: Float = 1) {
        guard let idx = ramp.firstIndex(of: character) else { return }
        put(x: x, y: y, glyph: UInt8(idx + 1), ink: ink, density: density)
    }

    /// World coordinates in, cell out.
    public mutating func plot(_ x: Double, _ y: Double, glyph: UInt8, ink: Ink, density: Float = 1) {
        let cx = Int((x / worldAspect) * Double(cols))
        let cy = Int(y * Double(rows))
        put(x: cx, y: cy, glyph: glyph, ink: ink, density: density)
    }

    public mutating func plot(_ x: Double, _ y: Double, glyph: Double, ink: Ink, density: Float = 1) {
        plot(x, y, glyph: glyphIndex(for: glyph), ink: ink, density: density)
    }

    public mutating func plot(_ x: Double, _ y: Double, character: Character, ink: Ink, density: Float = 1) {
        guard let idx = ramp.firstIndex(of: character) else { return }
        plot(x, y, glyph: UInt8(idx + 1), ink: ink, density: density)
    }

    public mutating func text(_ x: Double, _ y: Double, _ string: String, ink: Ink, density: Float = 1) {
        var cx = Int((x / worldAspect) * Double(cols))
        let cy = Int(y * Double(rows))
        for ch in string {
            if ch != " " {
                if let idx = ramp.firstIndex(of: ch) {
                    put(x: cx, y: cy, glyph: UInt8(idx + 1), ink: ink, density: density)
                }
            }
            cx += 1
        }
    }

    /// A polyline. Glyph is picked from the segment angle so it reads as a stroke.
    public mutating func stroke(_ points: [SIMD2<Double>], ink: Ink, density: Double = 1, weight: Double = 0) {
        guard points.count >= 2 else { return }
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 1e-9 else { continue }
            let glyph = directionGlyph(dx: dx, dy: dy)
            let step = min(cellW * 0.5, cellH * 0.5)
            let n = max(1, Int((len / step).rounded(.up)))
            let nx = -dy / len
            let ny = dx / len
            for s in 0...n {
                let t = Double(s) / Double(n)
                let px = a.x + dx * t
                let py = a.y + dy * t
                plot(px, py, character: glyph, ink: ink, density: Float(density))
                if weight > 0 {
                    let steps = Int((weight / cellH).rounded(.up))
                    if steps >= 1 {
                        for w in 1...steps {
                            let off = Double(w) * cellH
                            plot(px + nx * off, py + ny * off, character: glyph, ink: ink, density: Float(density))
                            plot(px - nx * off, py - ny * off, character: glyph, ink: ink, density: Float(density))
                        }
                    }
                }
            }
        }
    }

    public func directionGlyph(dx: Double, dy: Double) -> Character {
        let angle = atan2(dy, dx)
        let a = (angle * 180 / .pi).truncatingRemainder(dividingBy: 180)
        let absA = abs(a)
        if absA < 22.5 || absA > 157.5 { return "-" }
        if absA < 67.5 { return "/" }
        if absA < 112.5 { return "|" }
        return "\\"
    }
}

/// Deterministic hash noise. Same input, same look on every machine.
@inline(__always)
public func hash2(_ x: Int, _ y: Int, _ seed: UInt64 = 0) -> Double {
    var h = UInt64(bitPattern: Int64(x &* 374_761_393 &+ y &* 668_265_263)) ^ (seed &* 0x9E37_79B9_7F4A_7C15)
    h ^= h >> 13
    h = h &* 1_274_126_177
    h ^= h >> 16
    return Double(h & 0xFFFF) / 65535.0
}

public struct Rand {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    public mutating func range(_ a: Double, _ b: Double) -> Double {
        a + (b - a) * unit()
    }
}
