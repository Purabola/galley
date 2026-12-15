// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// A heightfield ground for places: a height at each place, drawn as triangles in front of the eye, finer near and
/// coarser far, like the steps of depth the reef's seabed is drawn in.
public struct Terrain {
    public let xRange: ClosedRange<Float>
    public let zRange: ClosedRange<Float>
    /// the finest step of the mesh, near the eye
    public let step: Float
    /// the field sampled on a grid of `step`, for fast heights and slopes
    private let gx0: Float
    private let gz0: Float
    private let gdx: Float
    private let gdz: Float
    private let gnx: Int
    private let gnz: Int
    private let table: [Float]

    public init(height: @escaping (Float, Float) -> Float, xRange: ClosedRange<Float>, zRange: ClosedRange<Float>, step: Float) {
        let s = step.isFinite && step > 0 ? step : 0.25
        self.xRange = xRange
        self.zRange = zRange
        self.step = s
        let x0 = xRange.lowerBound, z0 = zRange.lowerBound
        let nx = min(max(Int(((xRange.upperBound - x0) / s).rounded(.up)) + 2, 2), 2049)
        let nz = min(max(Int(((zRange.upperBound - z0) / s).rounded(.up)) + 2, 2), 2049)
        gx0 = x0
        gz0 = z0
        gnx = nx
        gnz = nz
        gdx = (xRange.upperBound - x0) > 0 ? (xRange.upperBound - x0) / Float(nx - 1) : s
        gdz = (zRange.upperBound - z0) > 0 ? (zRange.upperBound - z0) / Float(nz - 1) : s
        var t = [Float](repeating: 0, count: nx * nz)
        for j in 0..<nz {
            let z = z0 + Float(j) * gdz
            for i in 0..<nx {
                let x = x0 + Float(i) * gdx
                let h = height(x, z)
                t[j * nx + i] = h.isFinite ? h : 0
            }
        }
        table = t
    }

    /// The height of the field at a place, read off the grid between its samples.
    @inline(__always) public func height(_ x: Float, _ z: Float) -> Float {
        let fx = clampf((x - gx0) / gdx, 0, Float(gnx - 1))
        let fz = clampf((z - gz0) / gdz, 0, Float(gnz - 1))
        let i = min(Int(fx), gnx - 2)
        let j = min(Int(fz), gnz - 2)
        let u = fx - Float(i), v = fz - Float(j)
        let k = j * gnx + i
        let a = lerp(table[k], table[k + 1], u)
        let b = lerp(table[k + gnx], table[k + gnx + 1], u)
        return lerp(a, b, v)
    }

    /// How steeply it rises to the right and towards the eye.
    public func slope(_ x: Float, _ z: Float) -> (x: Float, z: Float) {
        let d = max(step, 1e-3)
        return ((height(x + d, z) - height(x - d, z)) / (2 * d), (height(x, z + d) - height(x, z - d)) / (2 * d))
    }

    /// The step of depth the field is drawn in at distance `d` from the eye: the reef seabed's rule.
    @inline(__always) public func depthStep(_ d: Float) -> Float { max(step, d * 0.09) }

    /// Triangulates the field in front of the eye into `buf` as material `mat` and object `oid`. `Vtx.p` carries the
    /// world position and `lum` the light the slope takes from the place light.
    public func draw(_ buf: CellBuffer, cam: Camera, mat: UInt8, oid: UInt16) {
        let light = lightDir
        let x0 = xRange.lowerBound, x1 = xRange.upperBound
        let zNear = zRange.upperBound, zFar = zRange.lowerBound
        guard x1 > x0, zNear > zFar, step > 1e-5, gnx >= 2, gnz >= 2 else { return }
        let nx = min(Int(((x1 - x0) / step).rounded(.up)) + 1, 1024)
        guard nx >= 2 else { return }
        let dx = (x1 - x0) / Float(nx - 1)

        // rows of depth from the eye outwards, finer near
        var zs: [Float] = []
        zs.reserveCapacity(64)
        var z = zNear
        var guardCount = 0
        while z > zFar && guardCount < 512 {
            zs.append(z)
            let d = max(cam.pos.z - z, 0.1)
            z -= depthStep(d)
            guardCount += 1
        }
        zs.append(zFar)
        let nz = zs.count
        guard nz >= 2, nz <= 4096 else { return }

        let cols = buf.cols, rows = buf.rows
        let count = nx * nz
        var hs = [Float](repeating: 0, count: count)
        var pts = [Vtx](repeating: Vtx(s: .zero, lum: 0, p: .zero), count: count)
        var ok = [Bool](repeating: false, count: count)

        for j in 0..<nz {
            let zz = zs[j]
            for i in 0..<nx {
                hs[j * nx + i] = height(x0 + Float(i) * dx, zz)
            }
        }
        for j in 0..<nz {
            let zz = zs[j]
            let jN = j > 0 ? j - 1 : j
            let jF = j + 1 < nz ? j + 1 : j
            let zSpan = zs[jN] - zs[jF]
            for i in 0..<nx {
                let xx = x0 + Float(i) * dx
                let h = hs[j * nx + i]
                let iL = max(i - 1, 0), iR = min(i + 1, nx - 1)
                let span = Float(iR - iL) * dx
                let sx = span > 0 ? (hs[j * nx + iR] - hs[j * nx + iL]) / span : 0
                let sz = (jF > jN && zSpan > 1e-5) ? (hs[jN * nx + i] - hs[jF * nx + i]) / zSpan : 0
                let n = norm(V3(-sx, 1, -sz))
                let lum = 0.25 + 0.75 * max(0, simd_dot(n, light))
                let world = V3(xx, h, zz)
                let along = simd_dot(world - cam.pos, cam.fwd)
                let s = cam.project(world)
                pts[j * nx + i] = Vtx(s: s, lum: lum, p: world)
                ok[j * nx + i] = h.isFinite && along > 0.05 && s.x.isFinite && s.y.isFinite && s.z.isFinite
            }
        }
        let pad: Float = 1
        let colsF = Float(cols), rowsF = Float(rows)
        for j in 0..<(nz - 1) {
            for i in 0..<(nx - 1) {
                let a = j * nx + i, b = a + 1, c = (j + 1) * nx + i, d = c + 1
                guard ok[a], ok[b], ok[c], ok[d] else { continue }
                let sa = pts[a].s, sb = pts[b].s, sc = pts[c].s, sd = pts[d].s
                let minX = min(min(sa.x, sb.x), min(sc.x, sd.x))
                let maxX = max(max(sa.x, sb.x), max(sc.x, sd.x))
                if maxX < -pad || minX > colsF + pad { continue }
                let minY = min(min(sa.y, sb.y), min(sc.y, sd.y))
                let maxY = max(max(sa.y, sb.y), max(sc.y, sd.y))
                if maxY < -pad || minY > rowsF + pad { continue }
                buf.tri(pts[a], pts[b], pts[c], mat: mat, oid: oid)
                buf.tri(pts[b], pts[d], pts[c], mat: mat, oid: oid)
            }
        }
    }
}
