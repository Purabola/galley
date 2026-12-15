// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

public enum Mat {
    public static let empty: UInt8 = 0
    public static let direct: UInt8 = 1  // glyph and colour already final
    public static let ground: UInt8 = 6  // the ground, shaded later from where on it the cell is
    public static let rock: UInt8 = 7    // a rock, a bank, a stone
    public static let water: UInt8 = 8   // a pool of water
    public static let trunk: UInt8 = 9   // the trunk of a tree or a bamboo culm
    public static let foliage: UInt8 = 10  // leaves and needles
    public static let grass: UInt8 = 11  // a blade of grass
    public static let sky: UInt8 = 12    // the sky behind everything
    public static let prop: UInt8 = 13   // a bear cable, a bag hung up, a log
    public static let creature: UInt8 = 15  // an animal of a species in Creatures: it says itself what each of its cells is
}

public struct Vtx {
    public var s: V3      // column, row, depth
    public var lum: Float
    public var p: V3      // material parameters, interpolated across the triangle

    public init(s: V3, lum: Float, p: V3) {
        self.s = s
        self.lum = lum
        self.p = p
    }
}

/// Which character continues a stroke running in the given grid direction.
@inline(__always) public func strokeGlyph(_ dx: Float, _ dy: Float) -> UInt8 {
    let ax = abs(dx), ay = abs(dy)
    if ay < 0.42 * ax { return ch("-") }
    if ax < 0.42 * ay { return ch("|") }
    return dx * dy < 0 ? ch("/") : ch("\\")
}

/// The character grid everything is drawn into: a tiny depth-buffered
/// rasterizer whose pixels are text cells.
public final class CellBuffer {
    public let cols: Int
    public let rows: Int
    public let count: Int

    public var depth: [Float]
    public var mat: [UInt8]
    public var oid: [UInt16]
    public var lum: [Float]
    public var par: [V3]
    public var glyph: [UInt8]
    public var color: [V3]
    /// For a map of what a light reaches: keeps the depth alone, and of the farthest surface, the underside of what
    /// is between the light and the floor, as the negative of it so that the nearest still wins
    public var undersides = false
    /// For a map of what stands between a light and the floor: keeps the depth alone, of the nearest surface
    public var depthOnly = false

    public init(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
        count = cols * rows
        depth = [Float](repeating: .greatestFiniteMagnitude, count: count)
        mat = [UInt8](repeating: 0, count: count)
        oid = [UInt16](repeating: 0, count: count)
        lum = [Float](repeating: 0, count: count)
        par = [V3](repeating: .zero, count: count)
        glyph = [UInt8](repeating: 0, count: count)
        color = [V3](repeating: .zero, count: count)
    }

    /// A map of depths alone, for `depthOnly`: nothing else is kept, so it is never cleared or resolved.
    public init(depths cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
        count = cols * rows
        depth = [Float](repeating: .greatestFiniteMagnitude, count: count)
        mat = []
        oid = []
        lum = []
        par = []
        glyph = []
        color = []
        depthOnly = true
    }

    public func clear() {
        for i in 0..<count {
            depth[i] = .greatestFiniteMagnitude
            mat[i] = 0
            oid[i] = 0
            glyph[i] = 0
            color[i] = .zero
        }
    }

    /// One finished character at a projected point.
    @inline(__always) public func plot(_ s: V3, _ g: UInt8, _ c: V3) {
        guard s.x >= 0, s.y >= 0, s.x < Float(cols), s.y < Float(rows) else { return }
        let i = Int(s.y) * cols + Int(s.x)
        let z = undersides ? -s.z : s.z
        if z >= depth[i] { return }
        depth[i] = z
        if undersides || depthOnly { return }
        mat[i] = Mat.direct
        oid[i] = 0
        glyph[i] = g
        color[i] = c
    }

    /// A stroke between two projected points, drawn with the character that
    /// follows its direction.
    public func stroke(_ a: V3, _ b: V3, _ c: V3, glyph g: UInt8 = 0) {
        let dx = b.x - a.x, dy = b.y - a.y
        if !(dx.isFinite && dy.isFinite) { return }
        let span = max(abs(dx), abs(dy))
        if span > 4000 { return }
        let n = max(Int(span.rounded(.up)), 1)
        let gl = g != 0 ? g : strokeGlyph(dx, dy)
        for k in 0...n {
            let t = Float(k) / Float(n)
            plot(V3(a.x + dx * t, a.y + dy * t, a.z + (b.z - a.z) * t), gl, c)
        }
    }

    /// A thin line that belongs to a shaded object (keeps whiskers and tail ribbons that are
    /// narrower than one cell from breaking up).
    public func thread(_ a: V3, _ b: V3, mat m: UInt8, oid id: UInt16, lumA: Float, lumB: Float, par p: V3) {
        let dx = b.x - a.x, dy = b.y - a.y
        if !(dx.isFinite && dy.isFinite) { return }
        let span = max(abs(dx), abs(dy))
        if span > 4000 { return }
        let n = max(Int(span.rounded(.up)), 1)
        let only = undersides || depthOnly, flip = undersides
        for k in 0...n {
            let t = Float(k) / Float(n)
            let x = a.x + dx * t, y = a.y + dy * t
            guard x >= 0, y >= 0, x < Float(cols), y < Float(rows) else { continue }
            let i = Int(y) * cols + Int(x)
            let along = a.z + (b.z - a.z) * t
            let z = flip ? -along : along
            if z >= depth[i] { continue }
            depth[i] = z
            if only { continue }
            mat[i] = m
            oid[i] = id
            lum[i] = lumA + (lumB - lumA) * t
            par[i] = p
        }
    }

    /// how much nearer than it is a dot is kept, as a share of its depth: about 0.012 in the middle of the picture
    public static let lift: Float = 0.0022

    /// One cell of a shaded object, for a feature smaller than a cell. In the picture it is kept `lift` of its depth
    /// nearer than it is, so that it shows on the surface it sits on, which is sampled at the middle of the cell; in a
    /// map of the light it is where it is.
    @inline(__always) public func dot(_ s: V3, mat m: UInt8, oid id: UInt16, lum l: Float, par p: V3) {
        guard s.x >= 0, s.y >= 0, s.x < Float(cols), s.y < Float(rows) else { return }
        let i = Int(s.y) * cols + Int(s.x)
        let near = undersides || depthOnly ? s.z : s.z * (1 - CellBuffer.lift)
        let z = undersides ? -near : near
        // a depth that is not a number never passes
        if !(z < depth[i]) { return }
        depth[i] = z
        if undersides || depthOnly { return }
        mat[i] = m
        oid[i] = id
        lum[i] = l
        par[i] = p
    }

    /// A filled triangle, sampled at cell centres.
    public func tri(_ a: Vtx, _ b: Vtx, _ c: Vtx, mat m: UInt8, oid id: UInt16) {
        let x0 = a.s.x, y0 = a.s.y, x1 = b.s.x, y1 = b.s.y, x2 = c.s.x, y2 = c.s.y
        let area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if !(abs(area) > 1e-5) || !area.isFinite { return }
        let minX = min(x0, min(x1, x2)), maxX = max(x0, max(x1, x2))
        let minY = min(y0, min(y1, y2)), maxY = max(y0, max(y1, y2))
        if maxX < 0 || maxY < 0 || minX > Float(cols) || minY > Float(rows) { return }
        let c0 = max(0, Int((max(minX, -1) - 0.5).rounded(.up)))
        let c1 = min(cols - 1, Int((min(maxX, Float(cols) + 1) - 0.5).rounded(.down)))
        let r0 = max(0, Int((max(minY, -1) - 0.5).rounded(.up)))
        let r1 = min(rows - 1, Int((min(maxY, Float(rows) + 1) - 0.5).rounded(.down)))
        if c0 > c1 || r0 > r1 { return }
        let inv = 1 / area
        let e: Float = -1e-4
        let only = undersides || depthOnly, flip = undersides
        for r in r0...r1 {
            let py = Float(r) + 0.5
            for cc in c0...c1 {
                let px = Float(cc) + 0.5
                let w0 = ((x1 - px) * (y2 - py) - (x2 - px) * (y1 - py)) * inv
                let w1 = ((x2 - px) * (y0 - py) - (x0 - px) * (y2 - py)) * inv
                let w2 = 1 - w0 - w1
                if w0 < e || w1 < e || w2 < e { continue }
                let at = w0 * a.s.z + w1 * b.s.z + w2 * c.s.z
                let z = flip ? -at : at
                let i = r * cols + cc
                if z >= depth[i] { continue }
                depth[i] = z
                if only { continue }
                mat[i] = m
                oid[i] = id
                lum[i] = w0 * a.lum + w1 * b.lum + w2 * c.lum
                par[i] = a.p * w0 + b.p * w1 + c.p * w2
            }
        }
    }

    /// Is this cell on the visible rim of its object, and which way does the
    /// rim run? The gradient points into the object.
    @inline(__always) public func rim(_ c: Int, _ r: Int) -> (edge: Bool, gx: Float, gy: Float) {
        let i = r * cols + c
        let id = oid[i]
        let z = depth[i]

        @inline(__always) func inside(_ dc: Int, _ dr: Int) -> Float {
            let cc = c + dc, rr = r + dr
            if cc < 0 || rr < 0 || cc >= cols || rr >= rows { return 1 }
            let j = rr * cols + cc
            if oid[j] == id && mat[j] == mat[i] { return 1 }
            // something nearer covers that cell: the rim there is not ours
            if mat[j] != Mat.empty && depth[j] < z - 0.02 { return 1 }
            return 0
        }

        let l = inside(-1, 0), rt = inside(1, 0), u = inside(0, -1), d = inside(0, 1)
        var edge = l == 0 || rt == 0
        if !edge {
            // a flat rim only gets an outline if the shape is thick enough
            // to still have a filling under it
            if u == 0 && d == 0 { return (false, 0, 0) }
            if u == 0 { edge = inside(0, 2) == 1 && inside(0, 3) == 1 }
            if d == 0 { edge = inside(0, -2) == 1 && inside(0, -3) == 1 }
        }
        if !edge { return (false, 0, 0) }
        let ul = inside(-1, -1), ur = inside(1, -1), dl = inside(-1, 1), dr = inside(1, 1)
        let gx = (ur + 2 * rt + dr) - (ul + 2 * l + dl)
        let gy = (dl + 2 * d + dr) - (ul + 2 * u + ur)
        return (true, gx, gy)
    }
}

/// A filling from light to heavy for a hard surface: a rock, a trunk, a blade of grass drawn like them.
public let shellRamp: [UInt8] = Array(":=+x#%@".utf8)

/// Character for a rim cell given the inward gradient.
@inline(__always) public func rimGlyph(_ gx: Float, _ gy: Float, round: Bool) -> UInt8 {
    let tx = -gy, ty = gx
    let ax = abs(tx), ay = abs(ty)
    if ay < 0.42 * ax { return gy > 0 ? ch("-") : ch("_") }
    if ax < 0.42 * ay { return round ? (gx > 0 ? ch("(") : ch(")")) : ch("|") }
    return tx * ty < 0 ? ch("/") : ch("\\")
}
