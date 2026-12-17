// Galley V2: a snapshot of the static scenery a place rasters into the cell buffer, so that the triangles and
// threads of the terrain, trunks, foliage and rocks are drawn once and restored each frame instead of being
// rasterised again. Dynamic parts (sway, water, night sky, animals) are still drawn every frame.
import Foundation
#if canImport(simd)
import simd
#endif

/// A place whose draw splits into a static part (the scenery that does not move with time) and a dynamic part
/// (the scenery that does, and the animals). `WildScene` rasterises the static part into a `SceneryCache` and
/// restores it each frame, drawing only the dynamic part on top.
public protocol SceneryCaching: Habitat {
    /// Draws the scenery that does not depend on `t`: terrain and static meshes, with the place's current camera and
    /// light. Must not draw animals.
    func drawStatic(_ buf: CellBuffer)
    /// Draws everything in the place that changes from frame to frame (swaying bamboo and grass, night sky, the
    /// pool ring map) and then calls `cast` to draw the animals into `buf`. Must not redraw the static scenery.
    func drawDynamic(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void)
}

/// The CellBuffer state of a place's static draw, captured once and copied back each frame with memcpy speed.
public final class SceneryCache {
    /// how many times the snapshot has been built, and how many times it has been restored instead
    public private(set) var rebuilds = 0
    public private(set) var hits = 0
    /// whether a snapshot is held right now
    public private(set) var valid = false

    private var cols = 0
    private var rows = 0
    private var depth: [Float] = []
    private var mat: [UInt8] = []
    private var oid: [UInt16] = []
    private var lum: [Float] = []
    private var par: [V3] = []
    private var glyph: [UInt8] = []
    private var color: [V3] = []

    /// the inputs the static rasterisation was built with
    private var cam = Camera()
    private var light = V3.zero
    private var placeID: ObjectIdentifier? = nil
    private var flightChars: Float = 0
    /// world points on the nearest scenery, used to measure how far the camera has moved in screen cells
    private var refs: [V3] = []

    public init() {}

    /// For checks and tools: starts the rebuild and hit counters again from zero.
    public func resetStats() {
        rebuilds = 0
        hits = 0
    }

    /// Drops the snapshot: the next frame builds it again. Called when the place is rebuilt or the grid changes.
    public func invalidate() {
        valid = false
        cols = 0
        rows = 0
        depth.removeAll(keepingCapacity: false)
        mat.removeAll(keepingCapacity: false)
        oid.removeAll(keepingCapacity: false)
        lum.removeAll(keepingCapacity: false)
        par.removeAll(keepingCapacity: false)
        glyph.removeAll(keepingCapacity: false)
        color.removeAll(keepingCapacity: false)
        placeID = nil
        refs.removeAll(keepingCapacity: false)
    }

    /// Restores the snapshot into `buf` when it is still valid for this frame: same grid, place, drift and light,
    /// the same lens, and the camera has moved less than `tolerance` cells over the reference scenery (`tolerance`
    /// 0 means the camera position must be exactly the same). Returns false when the caller must rebuild.
    func restore(into buf: CellBuffer,
                 cam: Camera,
                 light: V3,
                 placeID: ObjectIdentifier,
                 flightChars: Float,
                 tolerance: Float) -> Bool {
        guard usable(buf: buf, cam: cam, light: light, placeID: placeID,
                     flightChars: flightChars, tolerance: tolerance) else { return false }
        let n = cols * rows
        guard depth.count == n, mat.count == n, oid.count == n, lum.count == n,
              par.count == n, glyph.count == n, color.count == n else { return false }
        copy(depth, to: &buf.depth)
        copy(mat, to: &buf.mat)
        copy(oid, to: &buf.oid)
        copy(lum, to: &buf.lum)
        copy(par, to: &buf.par)
        copy(glyph, to: &buf.glyph)
        copy(color, to: &buf.color)
        hits += 1
        return true
    }

    private func usable(buf: CellBuffer,
                        cam: Camera,
                        light: V3,
                        placeID: ObjectIdentifier,
                        flightChars: Float,
                        tolerance: Float) -> Bool {
        guard valid, buf.cols == cols, buf.rows == rows, buf.count == cols * rows else { return false }
        guard self.placeID == placeID else { return false }
        // a changed drift setting (the flight's reach) is a camera change even before the eye has moved
        guard self.flightChars == flightChars else { return false }
        guard self.light == light else { return false }
        guard SceneryCache.sameLens(self.cam, cam) else { return false }
        if self.cam.pos == cam.pos { return true }
        // any move at all is a miss when no tolerance is given
        guard tolerance.isFinite, tolerance > 0 else { return false }
        guard !refs.isEmpty else { return false }
        for p in refs {
            guard simd_dot(p - cam.pos, cam.fwd) > 0.15 else { return false }
            let s0 = self.cam.project(p)
            let s1 = cam.project(p)
            guard s0.z.isFinite, s1.z.isFinite, s0.z > 0.05, s1.z > 0.05,
                  s0.x.isFinite, s0.y.isFinite, s1.x.isFinite, s1.y.isFinite else { return false }
            let dx = abs(s1.x - s0.x), dy = abs(s1.y - s0.y)
            if !(dx.isFinite && dy.isFinite) || max(dx, dy) > tolerance { return false }
        }
        return true
    }

    /// Stores the state of `buf` (just after the static draw) as the snapshot to restore on the next frames.
    func capture(_ buf: CellBuffer,
                 cam: Camera,
                 light: V3,
                 placeID: ObjectIdentifier,
                 flightChars: Float,
                 refs: [V3]) {
        let n = buf.count
        if cols != buf.cols || rows != buf.rows || depth.count != n {
            cols = buf.cols
            rows = buf.rows
            depth = [Float](repeating: 0, count: n)
            mat = [UInt8](repeating: 0, count: n)
            oid = [UInt16](repeating: 0, count: n)
            lum = [Float](repeating: 0, count: n)
            par = [V3](repeating: .zero, count: n)
            glyph = [UInt8](repeating: 0, count: n)
            color = [V3](repeating: .zero, count: n)
        }
        copy(buf.depth, to: &depth)
        copy(buf.mat, to: &mat)
        copy(buf.oid, to: &oid)
        copy(buf.lum, to: &lum)
        copy(buf.par, to: &par)
        copy(buf.glyph, to: &glyph)
        copy(buf.color, to: &color)
        self.cam = cam
        self.light = light
        self.placeID = placeID
        self.flightChars = flightChars
        self.refs = refs
        valid = true
        rebuilds += 1
    }

    /// The lens and orientation must match exactly; only the eye position may drift within the tolerance.
    private static func sameLens(_ a: Camera, _ b: Camera) -> Bool {
        a.right == b.right && a.up == b.up && a.fwd == b.fwd
            && a.focal == b.focal && a.aspect == b.aspect
            && a.cx == b.cx && a.cy == b.cy && a.hazeFrom == b.hazeFrom
    }

    private func copy<T>(_ src: [T], to dst: inout [T]) {
        let n = min(src.count, dst.count)
        guard n > 0 else { return }
        src.withUnsafeBufferPointer { s in
            dst.withUnsafeMutableBufferPointer { d in
                if let sb = s.baseAddress, let db = d.baseAddress {
                    memcpy(db, sb, n * MemoryLayout<T>.stride)
                }
            }
        }
    }

    /// World points on the nearest scenery visible from `cam`: the base and top of each trunk and perch, and the
    /// points where rays through the lower part of the picture meet the ground. The camera is measured against
    /// these in projected cells so that the snapshot is only reused while its error stays under the tolerance.
    static func referencePoints(place: Habitat, cam: Camera, cols: Int, rows: Int) -> [V3] {
        var pts: [V3] = []
        guard cols > 0, rows > 0, cam.focal > 0, cam.focal.isFinite, cam.aspect > 0, cam.aspect.isFinite else { return pts }
        let room = place.room
        for kind in [Landmark.Kind.trunk, .perch] {
            for lm in room.landmarks(kind) {
                for p in [lm.a, lm.b] {
                    guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { continue }
                    let depth = simd_dot(p - cam.pos, cam.fwd)
                    if depth > 0.3 && depth < 80 { pts.append(p) }
                }
            }
        }
        // where rays through the lower rows meet the ground
        let fCols = Float(cols), fRows = Float(rows)
        let samples: [(Float, Float)] = [(0.5, 1.0), (0.2, 1.0), (0.8, 1.0), (0.5, 0.85), (0.5, 0.65),
                                         (0.05, 0.95), (0.95, 0.95)]
        for (u, v) in samples {
            let along = cam.fwd
                + cam.right * ((u * fCols - cam.cx) / (cam.focal * cam.aspect))
                + cam.up * ((cam.cy - v * fRows) / cam.focal)
            guard along.y.isFinite, along.y < -0.02 else { continue }
            var z: Float = max(0.5, abs(cam.pos.y - room.ground(cam.pos.x, cam.pos.z)) / max(-along.y, 0.02))
            z = clampf(z, 0.2, 80)
            var ok = false
            for _ in 0..<10 {
                let p = cam.pos + along * z
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { break }
                let g = room.ground(p.x, p.z)
                guard g.isFinite else { break }
                let dy = p.y - g
                if abs(dy) < 1e-3 { ok = true; break }
                z += dy / -along.y
                if !(z > 0.05 && z < 80) { break }
                ok = true
            }
            guard ok, z > 0.05, z < 80 else { continue }
            let p = cam.pos + along * z
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { continue }
            if simd_dot(p - cam.pos, cam.fwd) > 0.25 { pts.append(p) }
        }
        return pts
    }
}
