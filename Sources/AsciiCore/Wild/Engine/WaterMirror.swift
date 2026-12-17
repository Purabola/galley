// Galley V2: depth-tested reflection coordinates for a horizontal water plane. A reusable helper a place's
// `finish` pass drives after the frame is resolved: it changes no colour and no glyph, only says which creature
// cell in the buffer is mirrored at each visible water cell.
import Foundation
#if canImport(simd)
import simd
#endif

/// Reflects visible creature cells across the horizontal plane `y = height` and records, for every visible water
/// cell, the creature cell whose mirror image lands there, nearest mirror view depth winning where two fall on
/// the same cell.
public final class WaterMirror {
    /// source creature cell index per cell of the last update, -1 where there is none
    private var src: [Int] = []
    /// nearest mirrored view depth kept at each cell of the last update
    private var best: [Float] = []
    private var cols = 0
    private var rows = 0
    private var count = 0
    /// false when the last update had no usable frame (empty buffer, invalid camera or plane)
    private var live = false

    public init() {}

    /// Recomputes the reflection map for one resolved frame. Reads `buf` only. An empty or malformed buffer, a
    /// camera or plane with non-finite or out-of-range values, or a frame with no visible reflection clears the map.
    public func update(_ buf: CellBuffer, cam: Camera, height: Float) {
        let w = buf.cols, h = buf.rows
        guard w > 0, h > 0 else { clear(); return }
        let (n, overflow) = w.multipliedReportingOverflow(by: h)
        guard !overflow, n > 0 else { clear(); return }
        guard buf.mat.count == n, buf.depth.count == n else { clear(); return }

        // Reuse the scratch arrays when the grid is the same; resize them when it is not.
        if w != cols || h != rows || src.count != n || best.count != n {
            cols = w
            rows = h
            count = n
            src = [Int](repeating: -1, count: n)
            best = [Float](repeating: .infinity, count: n)
        } else {
            for i in 0..<n {
                src[i] = -1
                best[i] = .infinity
            }
        }
        live = false

        guard height.isFinite, cameraOK(cam) else { return }

        let wF = Float(w), hF = Float(h)
        let pos = cam.pos, fwd = cam.fwd, right = cam.right, up = cam.up
        let cx = cam.cx, cy = cam.cy
        let focal = cam.focal, aspect = cam.aspect
        let fx = focal * aspect

        for r in 0..<h {
            let row = r * w
            let py = Float(r) + 0.5
            let ay = (cy - py) / focal
            for c in 0..<w {
                let i = row + c
                guard buf.mat[i] == Mat.creature else { continue }
                let z = buf.depth[i]
                guard z.isFinite, z > 0 else { continue }
                let px = Float(c) + 0.5
                // unproject the cell centre at its stored view depth
                let p = pos + fwd * z + right * (((px - cx) / fx) * z) + up * (ay * z)
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { continue }
                guard p.y >= height else { continue } // sources below the plane do not mirror
                let q = V3(p.x, 2 * height - p.y, p.z)
                guard q.x.isFinite, q.y.isFinite, q.z.isFinite else { continue }
                let viewDepth = simd_dot(q - pos, fwd)
                guard viewDepth.isFinite, viewDepth > 0.05 else { continue }
                let s = cam.project(q)
                guard s.x.isFinite, s.y.isFinite, s.z.isFinite else { continue }
                guard s.x >= 0, s.y >= 0, s.x < wF, s.y < hF else { continue }
                let j = Int(s.y) * w + Int(s.x)
                guard buf.mat[j] == Mat.water else { continue }
                let waterDepth = buf.depth[j]
                // the mirror image falls behind the visible water only when the water is no farther than it
                guard waterDepth.isFinite, waterDepth <= s.z else { continue }
                if s.z < best[j] {
                    best[j] = s.z
                    src[j] = i
                }
            }
        }
        live = true
    }

    /// The creature cell in the buffer whose reflection is shown at cell `i`, or nil when cell `i` is not a
    /// visible water cell with a reflection. Valid after `update` until the next one.
    public func source(at i: Int) -> Int? {
        guard live, i >= 0, i < count else { return nil }
        let s = src[i]
        return s >= 0 ? s : nil
    }

    /// Empties the map but keeps the scratch arrays for the next frame.
    private func clear() {
        for i in src.indices { src[i] = -1 }
        for i in best.indices { best[i] = .infinity }
        live = false
    }

    private func cameraOK(_ cam: Camera) -> Bool {
        let all: [Float] = [cam.pos.x, cam.pos.y, cam.pos.z,
                            cam.right.x, cam.right.y, cam.right.z,
                            cam.up.x, cam.up.y, cam.up.z,
                            cam.fwd.x, cam.fwd.y, cam.fwd.z,
                            cam.focal, cam.aspect, cam.cx, cam.cy]
        for v in all where !v.isFinite { return false }
        return cam.focal > 0 && cam.aspect > 0 && (cam.focal * cam.aspect).isFinite
            && simd_length_squared(cam.fwd) > 1e-12
            && simd_length_squared(cam.right) > 1e-12
            && simd_length_squared(cam.up) > 1e-12
    }
}
