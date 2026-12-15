// Galley V2 art. Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// A dry stream bed in central Indian sal and bamboo forest in the hot season, built on the Blender layout
/// `assets/export/places/jungle.glb`. The eye stands low on the sand and looks across the last shallow pool to a cut
/// bank of broken rock, straight sal trunks and arching clumps of bamboo.
///
/// Mostly dark: the sal trunks are outlines with a few marks of bark, bamboo culms and leaves are thin strokes that
/// sway, the sand of the bed is a pale grain in every other laid column and the forest floor a darker, sparser one
/// with dry leaves. By day dusty light falls in a few slanted lanes; at dusk the light is low and warm; at night the
/// moon is up and a few fireflies blink over the bed. Anything that stands or lies in the pool rings the water.
final class Jungle: ModelPlace {
    override class var place: Place {
        Place(key: "jungle", title: "Jungle",
              about: "A dry stream bed in sal and bamboo forest in the hot season, with the last pool of water in it.")
    }

    override var kind: SceneKind { .jungle }
    override var glowStrength: Float { 0.3 }

    // MARK: what each scenery mesh is

    private enum Role: UInt8 { case other, sal, bamboo, bambooLeaf, salLeaf, grass, rock, water }

    /// the role of each scenery mesh, in the order of `layout.scenery`
    private var roles: [Role] = []
    /// for an object id, its role (index = oid); terrain and unknown ids are `.other`
    private var roleByOid: [Role] = []

    /// A sal trunk's axis, for the bark marks that go round it: the foot and the lean per metre of height.
    private struct Axis { var x: Float; var y: Float; var z: Float; var leanX: Float; var leanZ: Float }
    private var axes: [Axis] = []

    /// A clump of bamboo: where its culms stand and how high they reach, so the tips sway and the feet stay put.
    private struct Clump { var foot: Float; var height: Float; var phase: Float; var cx: Float }
    private var clumps: [Int: Clump] = [:]
    /// the clump number of each bamboo mesh (culms and leaves alike), -1 for others
    private var clumpOf: [Int] = []

    // MARK: the pool

    private var poolAt = V3(-0.6, -0.1, 0.6)
    private var poolR = SIMD2<Float>(1.4, 0.75)

    // a map of the pool from above, of how low anything is over it, for the rings it makes in the water
    private let mapCols = 64, mapRows = 34
    private let mapCell: Float = 0.06
    private var map = CellBuffer(depths: 64, rows: 34)
    private var seedAt = [SIMD2<Float>](repeating: .zero, count: 64 * 34)
    private var seedD = [Float](repeating: .greatestFiniteMagnitude, count: 64 * 34)
    private var stirred = false

    // MARK: the sky

    private struct Fly { var home: V3; var ph: Float; var sp: Float }
    private var flies: [Fly] = []
    private var moonAt = V3(0, 20, -60)
    private var lanes = SIMD2<Float>.zero

    required init(grid: Grid, seed: UInt64) {
        super.init(grid: grid, seed: seed)
        // the haze starts past the bed: the bank and the first trunks stay clear, the forest behind sinks into it
        cam.hazeFrom = 9
        firstEye.hazeFrom = 9
        map.undersides = true
        var dice = RNG(seed ^ 0x7A_6E1E)

        if let w = room.landmarks(.water).first {
            poolAt = w.at
            poolR = SIMD2(max(w.across.x, 0.3), max(w.across.y, 0.2))
        }

        let trunks = room.landmarks(.trunk)
        let n = layout.scenery.count
        roles = [Role](repeating: .other, count: n)
        axes = [Axis](repeating: Axis(x: 0, y: 0, z: 0, leanX: 0, leanZ: 0), count: n)
        clumpOf = [Int](repeating: -1, count: n)
        var lo: [Int: Float] = [:], hi: [Int: Float] = [:], sx: [Int: Float] = [:], sn: [Int: Float] = [:]
        for (k, entry) in layout.scenery.enumerated() {
            let v = entry.variant
            let role: Role
            switch entry.material {
            case Mat.trunk: role = entry.mesh.isLines || v == "bamboo" ? .bamboo : .sal
            case Mat.foliage: role = entry.mesh.isLines || v == "bamboo" ? .bambooLeaf : .salLeaf
            case Mat.grass: role = .grass
            case Mat.rock: role = .rock
            case Mat.water: role = .water
            default: role = .other
            }
            roles[k] = role
            let pos = entry.mesh.positions
            if role == .sal, !pos.isEmpty {
                // the axis of the trunk landmark nearest the mesh's lowest point
                var low = pos[0]
                for p in pos where p.y < low.y { low = p }
                var best: Landmark? = nil
                var bestD = Float.greatestFiniteMagnitude
                for t in trunks {
                    let d = (t.a.x - low.x) * (t.a.x - low.x) + (t.a.z - low.z) * (t.a.z - low.z)
                    if d < bestD { bestD = d; best = t }
                }
                if let t = best {
                    let dy = max(t.b.y - t.a.y, 0.1)
                    axes[k] = Axis(x: t.a.x, y: t.a.y, z: t.a.z, leanX: (t.b.x - t.a.x) / dy, leanZ: (t.b.z - t.a.z) / dy)
                } else {
                    axes[k] = Axis(x: low.x, y: low.y, z: low.z, leanX: 0, leanZ: 0)
                }
            }
            if role == .bamboo || role == .bambooLeaf {
                let number = Int(entry.mesh.name.split(separator: ".").last ?? "") ?? k
                clumpOf[k] = number
                for p in pos where p.y.isFinite {
                    if role == .bamboo { lo[number] = min(lo[number] ?? p.y, p.y) }
                    hi[number] = max(hi[number] ?? p.y, p.y)
                    if role == .bamboo {
                        sx[number, default: 0] += p.x
                        sn[number, default: 0] += 1
                    }
                }
            }
        }
        for (number, top) in hi {
            let foot = lo[number] ?? (top - 4)
            let cx = (sx[number] ?? 0) / max(sn[number] ?? 1, 1)
            clumps[number] = Clump(foot: foot, height: max(top - foot, 0.5), phase: dice.range(0, TAU), cx: cx)
        }
        var byOid = [Role](repeating: .other, count: ModelPlace.sceneryOidBase + n + 1)
        for k in 0..<n { byOid[ModelPlace.sceneryOidBase + k] = roles[k] }
        roleByOid = byOid

        // fireflies over the bed and the near edge of the forest at night
        for _ in 0..<16 {
            flies.append(Fly(home: V3(dice.range(-3.0, 3.0), dice.range(0.3, 1.7), dice.range(-3.5, 2.6)),
                             ph: dice.range(0, TAU), sp: dice.range(0.6, 1.4)))
        }

        // the moon, far off, high on the right
        let md: Float = 60
        let mc = Float(grid.cols) * 0.72, mr = Float(grid.rows) * 0.08
        let dir = norm(firstEye.fwd + firstEye.right * ((mc - firstEye.cx) / (firstEye.focal * firstEye.aspect))
                       + firstEye.up * ((firstEye.cy - mr) / firstEye.focal))
        moonAt = firstEye.pos + dir * md
    }

    // MARK: the day

    private var night: Float { clamp01(clock.night) }
    /// the low sun of the evening (and a little of the morning), 0 at noon
    private var dusk: Float {
        let h = clock.hour - 24 * (clock.hour / 24).rounded(.down)
        return smooth(15.5, 18.5, h) * (1 - night) + smooth(8.5, 6.5, h) * (1 - night) * 0.6
    }

    override func light(for clock: Clock) -> V3 {
        let h = clock.hour - 24 * (clock.hour / 24).rounded(.down)
        let n = clamp01(clock.night)
        let d = smooth(15.5, 18.5, h) * (1 - n) + smooth(8.5, 6.5, h) * (1 - n) * 0.6
        let day = noonSun
        let low = norm(V3(-0.85, 0.36, 0.3))
        let moon = norm(V3(-0.35, 0.85, 0.25))
        return norm(lerp(lerp(day, low, d), moon, n), day)
    }

    override func daylight(for clock: Clock) -> Float { 1 - 0.38 * clamp01(clock.night) }

    override var backdrop: Backdrop {
        let n = night, d = dusk
        let top = Ink(0x15171A).mix(Ink(0x1C1416), d).mix(Ink(0x05080F), n)
        let bottom = Ink(0x0A0A09).mix(Ink(0x0D0908), d).mix(Ink(0x020306), n)
        let glow = Ink(r: 0.06, g: 0.055, b: 0.04).mix(Ink(r: 0.1, g: 0.05, b: 0.03), d).mix(Ink(r: 0.04, g: 0.05, b: 0.08), n)
        let at = SIMD2<Float>(lerp(lerp(0.14, 0.05, d), 0.72, n), lerp(0.05, 0.08, n))
        return Backdrop(top: top, bottom: bottom, light: glow, lightCenter: at, lightRadius: lerp(0.8, 0.45, n), vignette: 0.5)
    }

    /// Scenery colour for the hour: a little warmer at dusk, cool and dark at night.
    /// Read once a frame in `draw` (the clock does not change within a frame): the tint, the share of grey and the
    /// gain `grade` applies.
    private var gradeTint = V3(1, 1, 1)
    private var gradeGrey: Float = 0
    private var gradeGain: Float = 1.6
    private var nightNow: Float = 0
    private var duskNow: Float = 0

    private func readClock() {
        let n = night, d = dusk
        nightNow = n
        duskNow = d
        gradeTint = V3(1 + 0.12 * d, 1 - 0.03 * d, 1 - 0.16 * d)
        gradeGrey = 0.7 * n
        gradeGain = Jungle.gain * (1 - 0.38 * n)
    }

    @inline(__always) private func grade(_ c: V3) -> V3 {
        var v = c * gradeTint
        if gradeGrey > 0 { v = lerp(v, simd_dot(v, V3(0.3, 0.59, 0.11)) * V3(0.66, 0.76, 1.0), gradeGrey) }
        return v * gradeGain
    }

    /// How bright scenery is drawn over its base colours: muted, but clear enough to read at the default Detail
    static let gain: Float = 1.6

    // MARK: drawing

    override func draw(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        lanes = cam.shift(depth: 14, by: firstEye)
        readClock()
        laneBase = (buf.rows + 64) / 4 + 1
        let laneCount = (buf.cols + buf.rows + 128) / 4 + 4
        if laneBand.count != laneCount { laneBand = [Float](repeating: -1, count: laneCount) } else {
            for k in laneBand.indices { laneBand[k] = -1 }
        }
        if let terrain = layout.terrain {
            drawSolid(buf, terrain, mat: Mat.ground, oid: ModelPlace.terrainOid)
        }
        for (k, entry) in layout.scenery.enumerated() {
            let oid = UInt16(truncatingIfNeeded: ModelPlace.sceneryOidBase + k)
            switch roles[k] {
            case .bamboo, .bambooLeaf:
                drawBamboo(buf, entry.mesh, k, oid: oid, mat: entry.material, t: t)
            case .grass:
                drawGrass(buf, entry.mesh, oid: oid, t: t)
            default:
                if entry.mesh.isLines {
                    drawMesh(buf, entry.mesh, mat: entry.material, oid: oid)
                } else {
                    drawSolid(buf, entry.mesh, mat: entry.material, oid: oid)
                }
            }
        }
        cast(buf, cam)
        stirred = false
        if anyoneInPool(buf) {
            stirred = true
            mapPool(cast)
        }
        if night > 0.3 { drawNight(buf, t) }
    }

    // scratch for drawSolid: each vertex projected and lit once a frame
    private var vS: [V3] = []
    private var vL: [Float] = []
    private var vIn: [Bool] = []

    /// A solid mesh: as `drawMesh` draws it (Shade.lum's light, the world position in `par`), but with each vertex
    /// projected and lit once rather than once for every triangle it is in, and triangles wholly off the picture or
    /// too near the eye skipped. The terrain alone has some 14,000 triangles.
    /// the winding of each mesh's triangles against its normals (+1 the glTF way, -1 mirrored), read once
    private var windings: [String: Float] = [:]

    private static func windingSign(_ mesh: ModelMesh) -> Float {
        let n = mesh.positions.count
        guard n > 2, mesh.normals.count >= n, mesh.indices.count >= 3 else { return 0 }
        var pos = 0, neg = 0, k = 0
        while k + 2 < mesh.indices.count && k < 3000 {
            let i0 = Int(mesh.indices[k]), i1 = Int(mesh.indices[k + 1]), i2 = Int(mesh.indices[k + 2])
            k += 3
            guard i0 < n, i1 < n, i2 < n else { continue }
            let face = simd_cross(mesh.positions[i1] - mesh.positions[i0], mesh.positions[i2] - mesh.positions[i0])
            let d = simd_dot(face, mesh.normals[i0] + mesh.normals[i1] + mesh.normals[i2])
            if d > 0 { pos += 1 } else if d < 0 { neg += 1 }
        }
        // only a mesh whose faces clearly agree with its normals is culled
        if pos > 9 * neg { return 1 }
        if neg > 9 * pos { return -1 }
        return 0
    }

    private func drawSolid(_ buf: CellBuffer, _ mesh: ModelMesh, mat: UInt8, oid: UInt16) {
        let pos = mesh.positions, idx = mesh.indices, nrm = mesh.normals
        let n = pos.count
        guard n >= 3, idx.count >= 3 else { return }
        if vS.count < n {
            vS = [V3](repeating: .zero, count: n)
            vL = [Float](repeating: 0, count: n)
            vIn = [Bool](repeating: false, count: n)
        }
        let cam = self.cam
        let L = light
        let cols = Float(buf.cols), rows = Float(buf.rows)
        for v in 0..<n {
            let p = pos[v]
            let d = p - cam.pos
            let ahead = simd_dot(d, cam.fwd)
            guard ahead > 0.08 else { vIn[v] = false; continue }
            let s = cam.project(p)
            vS[v] = s
            vIn[v] = s.x.isFinite && s.y.isFinite && s.z.isFinite
            let nn = v < nrm.count ? nrm[v] : V3(0, 1, 0)
            let len = simd_length(d)
            let f = len > 1e-6 ? max(0, -simd_dot(nn, d) / len) : 0
            let lit = 0.3 + 0.5 * max(0, simd_dot(nn, L)) + 0.3 * f * f
            vL[v] = clamp01(min(lit, 1) * (0.45 + 0.55 * cam.fog(s.z)))
        }
        let wind: Float
        if let w = windings[mesh.name] { wind = w } else {
            wind = Jungle.windingSign(mesh)
            windings[mesh.name] = wind
        }
        var t = 0
        while t + 2 < idx.count {
            let i0 = Int(idx[t]), i1 = Int(idx[t + 1]), i2 = Int(idx[t + 2])
            t += 3
            guard i0 < n, i1 < n, i2 < n, vIn[i0], vIn[i1], vIn[i2] else { continue }
            let s0 = vS[i0], s1 = vS[i1], s2 = vS[i2]
            if max(s0.x, s1.x, s2.x) < -1 || min(s0.x, s1.x, s2.x) > cols + 1
                || max(s0.y, s1.y, s2.y) < -1 || min(s0.y, s1.y, s2.y) > rows + 1 { continue }
            // a face turned away from the eye is always behind one turned to it: skip it
            if wind != 0 {
                let cross = (s1.x - s0.x) * (s2.y - s0.y) - (s2.x - s0.x) * (s1.y - s0.y)
                if cross * wind > 0 { continue }
            }
            buf.tri(Vtx(s: s0, lum: vL[i0], p: pos[i0]), Vtx(s: s1, lum: vL[i1], p: pos[i1]),
                    Vtx(s: s2, lum: vL[i2], p: pos[i2]), mat: mat, oid: oid)
        }
    }

    /// How far a point of a clump sways: nothing at the foot, most at the tips, slow and never in step with the
    /// other clumps.
    @inline(__always) private func sway(_ p: V3, _ c: Clump, _ t: Float) -> V3 {
        let q = clamp01((p.y - c.foot) / c.height)
        let w = q * q
        let ph = c.phase + 0.35 * (p.x - c.cx)
        return p + V3(0.16 * w * sin(t * 0.31 + ph) + 0.05 * w * sin(t * 0.83 + ph * 2.3), 0,
                      0.06 * w * sin(t * 0.23 + ph * 1.7))
    }

    /// Bamboo culms and leaves: loose edges drawn as strokes that follow them, swaying with the clump. Leaves are thinned
    /// to about half, so a clump reads as a few arching strokes and a scatter of leaf marks, not a thicket.
    private func drawBamboo(_ buf: CellBuffer, _ mesh: ModelMesh, _ k: Int, oid: UInt16, mat: UInt8, t: Float) {
        let pos = mesh.positions, idx = mesh.indices
        guard let clump = clumps[clumpOf[k]], idx.count >= 2 else { return }
        let leaf = roles[k] == .bambooLeaf
        let cam = self.cam
        let cols = Float(buf.cols), rows = Float(buf.rows)
        var e = 0
        var seg = 0
        while e + 1 < idx.count {
            let ia = Int(idx[e]), ib = Int(idx[e + 1])
            e += 2
            seg += 1
            guard ia < pos.count, ib < pos.count else { continue }
            // a leaf is a few segments; keep about half the leaves, chosen by where they hang
            if leaf {
                let p = pos[ia]
                if hash01(Int((p.x * 5).rounded(.down)) &* 31 &+ Int((p.z * 5).rounded(.down)),
                          Int((p.y * 4).rounded(.down)) &+ k) > 0.55 { continue }
            }
            let a = sway(pos[ia], clump, t), b = sway(pos[ib], clump, t)
            guard simd_dot(a - cam.pos, cam.fwd) > 0.2, simd_dot(b - cam.pos, cam.fwd) > 0.2 else { continue }
            let sa = cam.project(a), sb = cam.project(b)
            if max(sa.x, sb.x) < -1 || min(sa.x, sb.x) > cols + 1 || max(sa.y, sb.y) < -1 || min(sa.y, sb.y) > rows + 1 {
                continue
            }
            let q = clamp01((a.y - clump.foot) / clump.height)
            let lit = (leaf ? 0.55 : 0.62 - 0.22 * q) * cam.fog(sa.z)
            buf.thread(sa, sb, mat: mat, oid: oid, lumA: lit, lumB: lit, par: V3(sb.x - sa.x, sb.y - sa.y, 1))
        }
    }

    /// Dry grass tufts: strokes, the tips stirring a little.
    private func drawGrass(_ buf: CellBuffer, _ mesh: ModelMesh, oid: UInt16, t: Float) {
        let pos = mesh.positions, idx = mesh.indices
        let cam = self.cam
        var e = 0
        while e + 1 < idx.count {
            let ia = Int(idx[e]), ib = Int(idx[e + 1])
            e += 2
            guard ia < pos.count, ib < pos.count else { continue }
            var a = pos[ia], b = pos[ib]
            if b.y < a.y { swap(&a, &b) }
            let ph = a.x * 1.7 + a.z * 0.9
            b.x += 0.03 * sin(t * 0.9 + ph)
            guard simd_dot(a - cam.pos, cam.fwd) > 0.2, simd_dot(b - cam.pos, cam.fwd) > 0.2 else { continue }
            let sa = cam.project(a), sb = cam.project(b)
            let lit = 0.5 * cam.fog(sa.z)
            buf.thread(sa, sb, mat: Mat.grass, oid: oid, lumA: lit, lumB: lit, par: V3(sb.x - sa.x, sb.y - sa.y, 1))
        }
    }

    private func drawNight(_ buf: CellBuffer, _ t: Float) {
        let n = smooth(0.3, 0.9, night)
        // the moon, in a gap of the sky near where it stands, so that no trunk cuts it in half
        var m = cam.project(moonAt)
        let cols = buf.cols
        search: for step in 0..<40 {
            for sign: Float in [1, -1] {
                let x = m.x + sign * Float(step) * 2
                let c0 = Int(x) - 3, r0 = Int(m.y) - 1
                guard c0 >= 0, r0 >= 0, c0 + 6 < cols, r0 + 2 < buf.rows else { continue }
                var clear = true
                for r in r0...(r0 + 2) {
                    for c in c0...(c0 + 6) where buf.mat[r * cols + c] != Mat.empty { clear = false }
                }
                if clear {
                    m.x = x
                    break search
                }
            }
        }
        let moon: [(Int, Int, UInt8)] = [(-1, -1, ch(".")), (0, -1, ch("-")), (1, -1, ch(".")),
                                         (-2, 0, ch("(")), (2, 0, ch(")")), (-1, 0, ch("@")), (0, 0, ch("@")), (1, 0, ch("@")),
                                         (-1, 1, ch("`")), (0, 1, ch("-")), (1, 1, ch("'"))]
        for (dx, dy, g) in moon {
            buf.plot(V3(m.x + Float(dx), m.y + Float(dy), 1e5), g, rgb(196, 208, 226) * (0.75 * n))
        }
        for f in flies {
            let p = f.home + V3(0.35 * sin(t * 0.21 * f.sp + f.ph), 0.18 * sin(t * 0.37 * f.sp + f.ph * 2), 0.3 * sin(t * 0.17 + f.ph))
            let blink = sin(t * 1.1 * f.sp + f.ph * 3)
            guard blink > 0.35 else { continue }
            guard simd_dot(p - cam.pos, cam.fwd) > 0.3 else { continue }
            let s = cam.project(p)
            let b = (blink - 0.35) / 0.65
            buf.plot(s, b > 0.35 ? ch("*") : ch("."), rgb(200, 240, 120) * ((0.55 + 0.45 * b) * n))
        }
    }

    // MARK: the rings in the pool

    private var topEye: Camera {
        var c = Camera()
        c.pos = V3(poolAt.x, poolAt.y + 30, poolAt.z)
        c.fwd = V3(0, -1, 0)
        c.up = V3(0, 0, -1)
        c.right = V3(1, 0, 0)
        c.aspect = 1
        c.focal = 30 / mapCell
        c.cx = Float(mapCols) / 2
        c.cy = Float(mapRows) / 2
        return c
    }

    /// Whether anything that is drawn stands where the pool is on the screen, at about its depth.
    private func anyoneInPool(_ buf: CellBuffer) -> Bool {
        let a = cam.project(V3(poolAt.x - poolR.x * 1.1, poolAt.y, poolAt.z - poolR.y * 1.1))
        let b = cam.project(V3(poolAt.x + poolR.x * 1.1, poolAt.y, poolAt.z + poolR.y * 1.1))
        let c0 = max(Int(min(a.x, b.x)), 0), c1 = min(Int(max(a.x, b.x)), buf.cols - 1)
        let r0 = max(Int(min(a.y, b.y)) - 30, 0), r1 = min(Int(max(a.y, b.y)), buf.rows - 1)
        guard c0 <= c1, r0 <= r1 else { return false }
        let near = min(a.z, b.z) - 0.6, far = max(a.z, b.z) + 0.6
        for r in r0...r1 {
            for c in c0...c1 {
                let i = r * buf.cols + c
                if buf.mat[i] == Mat.creature && buf.depth[i] > near && buf.depth[i] < far { return true }
            }
        }
        return false
    }

    private func mapPool(_ cast: (CellBuffer, Camera) -> Void) {
        let n = mapCols * mapRows
        for i in 0..<n { map.depth[i] = .greatestFiniteMagnitude }
        let top = topEye
        cast(map, top)
        // the cells where something is down in the water are the seeds of the rings
        let lowest = poolAt.y + 0.03
        var any = false
        for r in 0..<mapRows {
            for c in 0..<mapCols {
                let i = r * mapCols + c
                let d = map.depth[i]
                let x = poolAt.x + (Float(c) + 0.5 - top.cx) * mapCell
                let z = poolAt.z + (Float(r) + 0.5 - top.cy) * mapCell
                if d < 1e30 && top.pos.y + d < lowest && inPool(x, z) {
                    seedAt[i] = SIMD2(x, z)
                    seedD[i] = 0
                    any = true
                } else {
                    seedD[i] = .greatestFiniteMagnitude
                }
            }
        }
        guard any else {
            stirred = false
            return
        }
        // the distance to the nearest seed, in two sweeps
        func relax(_ i: Int, _ j: Int) {
            guard seedD[j] < .greatestFiniteMagnitude else { return }
            let x = poolAt.x + (Float(i % mapCols) + 0.5 - top.cx) * mapCell
            let z = poolAt.z + (Float(i / mapCols) + 0.5 - top.cy) * mapCell
            let s = seedAt[j]
            let d = ((x - s.x) * (x - s.x) + (z - s.y) * (z - s.y)).squareRoot()
            if d < seedD[i] {
                seedD[i] = d
                seedAt[i] = s
            }
        }
        for r in 0..<mapRows {
            for c in 0..<mapCols {
                let i = r * mapCols + c
                if c > 0 { relax(i, i - 1) }
                if r > 0 {
                    relax(i, i - mapCols)
                    if c > 0 { relax(i, i - mapCols - 1) }
                    if c < mapCols - 1 { relax(i, i - mapCols + 1) }
                }
            }
        }
        for r in stride(from: mapRows - 1, through: 0, by: -1) {
            for c in stride(from: mapCols - 1, through: 0, by: -1) {
                let i = r * mapCols + c
                if c < mapCols - 1 { relax(i, i + 1) }
                if r < mapRows - 1 {
                    relax(i, i + mapCols)
                    if c < mapCols - 1 { relax(i, i + mapCols + 1) }
                    if c > 0 { relax(i, i + mapCols - 1) }
                }
            }
        }
    }

    @inline(__always) private func inPool(_ x: Float, _ z: Float) -> Bool {
        let ex = (x - poolAt.x) / (poolR.x * 1.15), ez = (z - poolAt.z) / (poolR.y * 1.15)
        return ex * ex + ez * ez < 1
    }

    /// How far a point of the pool is from the nearest thing down in the water, and that thing.
    private func ripple(_ x: Float, _ z: Float) -> (d: Float, from: SIMD2<Float>)? {
        guard stirred else { return nil }
        let top = topEye
        let c = Int(((x - poolAt.x) / mapCell + top.cx).rounded(.down))
        let r = Int(((z - poolAt.z) / mapCell + top.cy).rounded(.down))
        guard c >= 0, r >= 0, c < mapCols, r < mapRows else { return nil }
        let i = r * mapCols + c
        guard seedD[i] < .greatestFiniteMagnitude else { return nil }
        let s = seedAt[i]
        return (((x - s.x) * (x - s.x) + (z - s.y) * (z - s.y)).squareRoot(), s)
    }

    // MARK: characters

    override func resolve(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        var out: (UInt8, V3) = (0, .zero)
        var solid = false
        let m = buf.mat[i]
        if m == Mat.empty {
            out = lane(c, r, t)
        } else if m == Mat.ground {
            out = groundCell(buf, c, r, i, t)
            out.1 *= shade(lit, buf.par[i])
        } else {
            let oid = Int(buf.oid[i])
            let role = oid < roleByOid.count ? roleByOid[oid] : .other
            switch role {
            case .water:
                out = waterCell(buf, c, r, i, t)
                out.1 *= shade(lit, buf.par[i])
                solid = true
            case .sal:
                out = salCell(buf, c, r, i, oid - ModelPlace.sceneryOidBase)
                solid = true
            case .bamboo:
                out = culmCell(buf, i)
                solid = true
            case .bambooLeaf:
                out = leafStroke(buf, i)
                solid = true
            case .salLeaf:
                out = salLeafCell(buf, c, r, i)
                solid = true
            case .grass:
                let p = buf.par[i]
                let l = clamp01(buf.lum[i])
                out = (strokeGlyph(p.x, p.y), grade(rgb(150, 136, 92) * (0.3 + 0.5 * l)))
                solid = true
            case .rock:
                out = rockCell(buf, c, r, i)
                out.1 *= shade(lit, buf.par[i])
                solid = true
            case .other:
                return super.resolve(buf, c, r, t: t, lit: lit)
            }
        }
        buf.glyph[i] = out.0
        buf.color[i] = V3(clamp01(out.1.x), clamp01(out.1.y), clamp01(out.1.z))
        return solid && out.0 != 0
    }

    /// Dusty light slanting down from the upper left, a few lanes of motes drifting down them. By day only.
    @inline(__always) private func lane(_ col: Int, _ row: Int, _ t: Float) -> (UInt8, V3) {
        let day = 1 - nightNow
        guard day > 0.05 else { return (0, .zero) }
        let (c, r) = Camera.laid(col, row, lanes)
        let l = c - r
        guard ((l % 4) + 4) % 4 == 0 else { return (0, .zero) }
        let density = grid.density
        let slot = l / 4 + laneBase
        var band: Float
        if slot >= 0 && slot < laneBand.count {
            band = laneBand[slot]
            if band < 0 {
                band = vnoise(Float(l) * 0.04 / density + t * 0.02, 5.3)
                laneBand[slot] = band
            }
        } else {
            band = vnoise(Float(l) * 0.04 / density + t * 0.02, 5.3)
        }
        var inten = max(0, band - 0.6) / 0.4
        inten *= smooth(firstEye.cy + 4 * density, firstEye.cy - 16 * density, Float(r))
        guard inten > 0.05 else { return (0, .zero) }
        let shift = Int(t * 1.1 * density)
        guard hash01(l, floorDiv(r - shift, max(Int((4 * density).rounded()), 1))) < 0.4 else { return (0, .zero) }
        let tint = lerp(rgb(132, 124, 104), rgb(168, 112, 70), duskNow)
        return (ch("\\"), tint * ((0.2 + 0.55 * inten) * day))
    }

    /// how bright each lane is this frame, one entry for every fourth diagonal, -1 until it is first needed
    private var laneBand: [Float] = []
    private var laneBase = 0

    /// the laid column of the last ground cell resolved, which is the one to the left of the next on its row
    private var lastLaid = (r: -1, c: -1, laid: 0)

    /// The ground: the sand of the bed a pale grain in every other laid column with the ripples the last flood left,
    /// darker and damp round the pool; the forest floor up the bank darker and sparser, strewn with dry sal leaves.
    private func groundCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ t: Float) -> (UInt8, V3) {
        let p = buf.par[i], d = buf.depth[i]
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite, d < 27 else { return (0, .zero) }
        // the bed is flat enough to take as level; the bank needs its slope for the grain to stay put
        let sl = p.y > 0.08 ? (heights?.slope(p.x, p.z) ?? (0, 0)) : (0, 0)
        let at = cam.depth(c, r, ground: p, slope: sl, drawn: d, step: groundStep(d))
        let laid = cam.laid(c, r, depth: at, by: firstEye)
        let leftLaid = lastLaid.r == r && lastLaid.c == c - 1 ? lastLaid.laid : Int.min
        lastLaid = (r, c, laid.c)
        let fade = smooth(26, 11, at)
        guard fade > 0.02 else { return (0, .zero) }
        // the bank and the floor stand higher than the bed
        let bank = smooth(0.1, 0.42, p.y)
        let l = clamp01(buf.lum[i])
        // dry leaves on the floor and the edges of the bed
        let litter = (0.12 + 0.88 * bank) * 0.07
        let hl = hash01(laid.c &* 7 &+ 3, laid.r)
        if hl < litter {
            let h2 = hash01(laid.c, laid.r &* 5 &+ 1)
            let gl: UInt8 = h2 < 0.3 ? ch(",") : h2 < 0.55 ? ch("'") : h2 < 0.8 ? ch("~") : ch(";")
            let tone = lerp(rgb(128, 100, 62), rgb(112, 96, 66), h2)
            return (gl, grade(tone * ((0.3 + 0.4 * l) * fade)))
        }
        // grains in every other column of the first frame; where two would come side by side the second gives way
        guard laid.c & 1 == 0, !(leftLaid != Int.min && leftLaid & 1 == 0) else { return (0, .zero) }
        // the floor's grain is in every other row as well: it is sparser and darker than the sand
        if bank > 0.5 && laid.r & 1 == 1 { return (0, .zero) }
        let nz = vnoise(p.x * 0.9 + 2.1, p.z * 1.6 + 0.7)
        var b = 0.1 + 1.1 * nz * nz
        b *= 0.5 + 0.7 * l
        // ripples of the dry bed
        b *= 1 + 0.35 * sin(p.z * 9 + 3 * vnoise(p.x * 0.6, p.z * 0.6)) * (1 - bank)
        // the damp rim round the pool is darker
        let ex = (p.x - poolAt.x) / poolR.x, ez = (p.z - poolAt.z) / poolR.y
        let e = (ex * ex + ez * ez).squareRoot()
        let damp = smooth(1.5, 1.05, e)
        b *= fade * (1 - 0.35 * damp)
        guard b > 0.3 else { return (0, .zero) }
        let sand = lerp(rgb(168, 156, 132), rgb(108, 100, 80), max(bank, damp * 0.6))
        let g: UInt8 = b > 0.75 && bank < 0.5 ? ch(":") : ch(".")
        // the sand at the eye's feet a little brighter: the near bed holds the picture's floor
        let near = 1 + 0.35 * smooth(8.5, 3, at)
        return (g, grade(sand * ((0.14 + 0.36 * min(b, 1.2)) * (1 - 0.25 * bank) * near)))
    }

    private func waterCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ t: Float) -> (UInt8, V3) {
        let p = buf.par[i]
        let d = buf.depth[i]
        let f = cam.fog(d)
        let slate = rgb(96, 118, 128)
        // the rings round anything that stands or lies in it
        if let rp = ripple(p.x, p.z), rp.d < 1.1 {
            if rp.d < 0.07 {
                return (ch("~"), grade(rgb(170, 186, 196) * (0.55 * f)))
            }
            let phase = rp.d / 0.17 - t * 0.9
            let fr = phase - phase.rounded(.down)
            if fr < 0.24 {
                let a = (1 - rp.d / 1.1)
                let dx = p.x - rp.from.x, dz = p.z - rp.from.y
                let tang = norm(V3(-dz, 0, dx), V3(1, 0, 0))
                let s0 = cam.project(p), s1 = cam.project(p + tang * 0.05)
                return (strokeGlyph(s1.x - s0.x, s1.y - s0.y), grade(slate * ((0.25 + 0.55 * a) * f)))
            }
        }
        // the far shore: a line where the water meets the bank
        if r > 0 {
            let j = i - buf.cols
            let above = buf.mat[j]
            if above != Mat.creature && (above != Mat.water || buf.oid[j] != buf.oid[i]) {
                return (ch("_"), grade(slate * (0.42 * f)))
            }
        }
        // the sky in it: a few long flat glints
        let w = vnoise(p.x * 1.5 + t * 0.04, p.z * 6.5 - t * 0.03)
        guard w > 0.64, (c + r) & 1 == 0 else { return (0, .zero) }
        let g: UInt8 = w > 0.74 ? ch("~") : ch("-")
        return (g, grade(slate * ((0.16 + 0.4 * (w - 0.6) / 0.4) * f)))
    }

    /// A sal trunk: its outline, and on the lit side a few vertical fissures of bark. Grey-brown and muted.
    private func salCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ k: Int) -> (UInt8, V3) {
        let l = clamp01(buf.lum[i])
        let f = cam.fog(buf.depth[i])
        let p = buf.par[i]
        let bark = rgb(150, 138, 120)
        let haze = 0.5 + 0.5 * f
        let e = buf.rim(c, r)
        if e.edge {
            return (rimGlyph(e.gx, e.gy, round: false), grade(bark * ((0.5 + 0.5 * l) * haze)))
        }
        // sparse fissures of bark, more of them on the lit side
        guard l > 0.2, k >= 0, k < axes.count else { return (0, .zero) }
        let ax = axes[k]
        let up = p.y - ax.y
        // across the trunk as the eye sees it, -1 at one side to 1 at the other: fissures crowd towards the sides
        let ox = p.x - (ax.x + ax.leanX * up), oz = p.z - (ax.z + ax.leanZ * up)
        let across = (ox * firstEye.right.x + oz * firstEye.right.z) / max((ox * ox + oz * oz).squareRoot(), 1e-4)
        let fu = asin(clampf(across, -1, 1)) * 2.4 + 8
        let fi = Int(fu.rounded(.down))
        let ff = fu - Float(fi)
        guard ff < 0.3 else { return (0, .zero) }
        let seg = Int((p.y * 1.6 + hash01(fi, k &* 3 &+ 3) * 4).rounded(.down))
        let h = hash01(fi &+ k &* 17, seg)
        guard h < 0.15 + 0.45 * l else { return (0, .zero) }
        let g: UInt8 = h < 0.1 ? ch(":") : ch("|")
        return (g, grade(bark * ((0.18 + 0.42 * l) * haze)))
    }

    /// A bamboo culm: a stroke along it, dry yellow-green.
    @inline(__always) private func culmCell(_ buf: CellBuffer, _ i: Int) -> (UInt8, V3) {
        let p = buf.par[i]
        let l = clamp01(buf.lum[i])
        return (strokeGlyph(p.x, p.y), grade(rgb(138, 134, 88) * (0.3 + 0.62 * l)))
    }

    /// A bamboo leaf: a short stroke, a little greener than the culm and dimmer.
    @inline(__always) private func leafStroke(_ buf: CellBuffer, _ i: Int) -> (UInt8, V3) {
        let p = buf.par[i]
        let l = clamp01(buf.lum[i])
        return (strokeGlyph(p.x, p.y), grade(rgb(122, 132, 80) * (0.25 + 0.5 * l)))
    }

    /// A spray of dry sal leaves: its outline, and inside a few leaf marks keyed to the world.
    private func salLeafCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int) -> (UInt8, V3) {
        let l = clamp01(buf.lum[i])
        let f = cam.fog(buf.depth[i])
        let tone = rgb(132, 126, 78)
        let e = buf.rim(c, r)
        if e.edge {
            return (rimGlyph(e.gx, e.gy, round: true), grade(tone * ((0.3 + 0.45 * l) * f)))
        }
        let p = buf.par[i]
        let h = hash01(Int((p.x * 9).rounded(.down)) &* 13 &+ Int((p.z * 9).rounded(.down)), Int((p.y * 9).rounded(.down)))
        guard h < 0.22 + 0.25 * l else { return (0, .zero) }
        let h2 = hash01(Int((p.y * 9).rounded(.down)), Int((p.x * 9).rounded(.down)))
        let g: UInt8 = h2 < 0.35 ? ch(",") : h2 < 0.6 ? ch("'") : h2 < 0.85 ? ch(";") : ch("*")
        return (g, grade(tone * ((0.2 + 0.5 * l) * f)))
    }

    /// Pale broken rock: an outline, the edges between its flat facets drawn as cracks, and on the faces that catch
    /// the light a sparse grain. Reads as broken slabs, not as filled blocks.
    private func rockCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int) -> (UInt8, V3) {
        let l = clamp01(buf.lum[i])
        let f = cam.fog(buf.depth[i])
        let pale = rgb(176, 170, 156)
        let haze = 0.45 + 0.55 * f
        let e = buf.rim(c, r)
        if e.edge {
            return (rimGlyph(e.gx, e.gy, round: false), grade(pale * ((0.42 + 0.4 * l) * haze)))
        }
        // a facet edge: the light steps between this cell and the next one of the same rock
        let id = buf.oid[i]
        let cols = buf.cols
        var gx: Float = 0, gy: Float = 0
        if c + 1 < cols, buf.oid[i + 1] == id { gx = buf.lum[i + 1] - l }
        if r + 1 < buf.rows, buf.oid[i + cols] == id { gy = buf.lum[i + cols] - l }
        if abs(gx) > 0.07 || abs(gy) > 0.07 {
            return (strokeGlyph(-gy, gx), grade(pale * ((0.3 + 0.35 * l) * haze)))
        }
        guard l > 0.55, (c + 2 * r) % 4 == 0 else { return (0, .zero) }
        return (l > 0.8 ? ch(":") : ch("."), grade(pale * ((0.2 + 0.35 * l) * haze)))
    }

}
