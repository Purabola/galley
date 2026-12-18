// Galley V2 art. Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// A dry stream bed in central Indian sal and bamboo forest in the hot season, built on the Blender layout
/// `assets/export/places/jungle.glb`. The eye stands low on the sand and looks across the last shallow pool to a cut
/// bank of broken rock, straight sal trunks and arching clumps of bamboo.
///
/// Slanting sun picks out the ridges of the sal and the lip of the pool. A breeze travels through bamboo,
/// hanging leaves and grass. At dusk the light is low and warm. At night the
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
    private let bank = JungleBank()
    private lazy var leaves = JungleLeaves(perches: perches)
    private var roles: [Role] = []
    /// for an object id, its role (index = oid); terrain and unknown ids are `.other`
    private var roleByOid: [Role] = []

    /// A clump of bamboo: where its culms stand and how high they reach, so the tips sway and the feet stay put.
    private struct Clump { var foot: Float; var height: Float; var phase: Float; var cx: Float }
    private var clumps: [Int: Clump] = [:]
    /// the clump number of each bamboo mesh (culms and leaves alike), -1 for others
    private var clumpOf: [Int] = []

    // MARK: the pool

    private var poolAt = V3(-0.6, -0.1, 0.6)
    private var poolR = SIMD2<Float>(1.4, 0.75)

    // a map of the pool from above, of how low anything is over it, for the rings it makes in the water
    // sized in init to cover the whole pool (and the 1.15 margin `inPool` allows) at `mapCell`
    private var mapCols = 160, mapRows = 88
    private let mapCell: Float = 0.06
    private var map = CellBuffer(depths: 160, rows: 88)
    private var seedAt = [SIMD2<Float>](repeating: .zero, count: 160 * 88)
    private var seedD = [Float](repeating: .greatestFiniteMagnitude, count: 160 * 88)
    private var stirred = false

    /// what is mirrored in the pool: for a cell of water, the cell of the animal seen in it
    private let mirror = WaterMirror()
    /// per cell, what `waterCell` drew there that the reflection must keep: 1 a ring crest, 2 the shore or shallows
    private var waterTag: [UInt8] = []
    /// the branches a climber sits on, drawn over the bark so the langur's branch reads
    private var perches: [Landmark] = []

    // MARK: the sky

    private struct Fly { var home: V3; var ph: Float; var sp: Float }
    private var flies: [Fly] = []
    private var moonlight = JungleMoon()
    private var moonAt = V3(0, 20, -60)
    private var motes: [Fly] = []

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
        // the ring map spans the pool with its margin and a few cells to spare; every array matches it
        mapCols = min(max(Int((2 * poolR.x * 1.15 / mapCell).rounded(.up)) + 4, 64), 256)
        mapRows = min(max(Int((2 * poolR.y * 1.15 / mapCell).rounded(.up)) + 4, 34), 160)
        map = CellBuffer(depths: mapCols, rows: mapRows)
        map.undersides = true
        seedAt = [SIMD2<Float>](repeating: .zero, count: mapCols * mapRows)
        seedD = [Float](repeating: .greatestFiniteMagnitude, count: mapCols * mapRows)

        perches = room.landmarks(.perch)
        let n = layout.scenery.count
        roles = [Role](repeating: .other, count: n)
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
        for (number, top) in hi.sorted(by: { $0.key < $1.key }) {
            let foot = lo[number] ?? (top - 4)
            let cx = (sx[number] ?? 0) / max(sn[number] ?? 1, 1)
            clumps[number] = Clump(foot: foot, height: max(top - foot, 0.5), phase: dice.range(0, TAU), cx: cx)
        }
        var byOid = [Role](repeating: .other, count: ModelPlace.sceneryOidBase + n + 1)
        for k in 0..<n { byOid[ModelPlace.sceneryOidBase + k] = roles[k] }
        byOid[ModelPlace.sceneryOidBase + n] = .sal
        byOid.append(.rock)
        byOid.append(.sal)
        roleByOid = byOid

        // fireflies over the bed and the near edge of the forest at night
        for _ in 0..<16 {
            flies.append(Fly(home: V3(dice.range(-3.0, 3.0), dice.range(0.3, 1.7), dice.range(-3.5, 2.6)),
                             ph: dice.range(0, TAU), sp: dice.range(0.6, 1.4)))
        }

        for _ in 0..<30 {
            motes.append(Fly(home: V3(dice.range(-2.4,2.4), dice.range(0.35,2.35), dice.range(-3.75,-1.4)),
                             ph: dice.range(0, TAU), sp: dice.range(0.58, 1.23)))
        }
        // the moon, far off, high on the right
        let md: Float = 60
        let mc = Float(grid.cols) * JungleMoon.gap.x, mr = Float(grid.rows) * JungleMoon.gap.y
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
        let top = Ink(0x000000).mix(Ink(0x050302), d).mix(Ink(0x020722), n)
        let bottom = Ink(0x000000).mix(Ink(0x010000), d).mix(Ink(0x00030C), n)
        let glow = Ink(r: 0.003, g: 0.002, b: 0.001).mix(Ink(r: 0.03, g: 0.016, b: 0.008), d).mix(Ink(r: 0.045, g: 0.15, b: 0.29), n)
        let at = SIMD2<Float>(lerp(lerp(0.14, 0.05, d), JungleMoon.gap.x, n), lerp(0.05, JungleMoon.gap.y, n))
        return Backdrop(top: top, bottom: bottom, light: glow, lightCenter: at, lightRadius: lerp(0.8, 0.183, n), vignette: 0.5)
    }

    /// Scenery colour for the hour: a little warmer at dusk, cool and dark at night.
    /// Read once a frame in `draw` (the clock does not change within a frame): the tint, the moonlight and the
    /// gain `grade` applies.
    private var gradeTint = V3(1, 1, 1)
    private var gradeGain: Float = 1.6
    private var breeze: Float = 0
    private var nightNow: Float = 0
    private var duskNow: Float = 0

    private func readClock() {
        let n = night, d = dusk
        nightNow = n
        duskNow = d
        gradeTint = V3(1 + 0.12 * d, 1 - 0.03 * d, 1 - 0.16 * d)
        gradeGain = Jungle.gain * (1 - 0.10 * n)
    }

    @inline(__always) private func grade(_ c: V3) -> V3 {
        var v = c * gradeTint
        if nightNow > 0 {
            // Amber wood falls into indigo. Wet blue-green marks and the
            // brightest ridges pick up the silver edge of the moon.
            let value = simd_dot(v, V3(0.3, 0.59, 0.11))
            let edge = smooth(0.23, 0.68, value)
            let shade = lerp(V3(0.23, 0.56, 1.18), V3(0.70, 1.20, 1.51), edge)
            let water = clamp01((v.z - v.x) * 2.4)
            v = lerp(v, value * lerp(shade, V3(0.10, 1.19, 1.45), water), nightNow)
        }
        return v * gradeGain
    }

    /// How bright scenery is drawn over its base colours: muted, but clear enough to read at the default Detail
    static let gain: Float = 1.6

    // MARK: drawing

    override func draw(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        drawStatic(buf)
        drawDynamic(buf, t: t, cast: cast)
    }

    /// The static part of the scenery: the terrain, sal trunks, roots and rocks. Bamboo and grass sway, so
    /// they are drawn every frame in `drawDynamic`. The static rasterisation depends only on the camera, the light
    /// and the layout, which is what `SceneryCache` checks before restoring the snapshot.
    override func drawStatic(_ buf: CellBuffer) {
        let id = UInt16(ModelPlace.sceneryOidBase + roles.count)
        drawSolid(buf, bank.wood, mat: Mat.trunk, oid: id)
        drawSolid(buf, bank.stone, mat: Mat.rock, oid: id + 1)
        drawSolid(buf, bank.saplings, mat: Mat.trunk, oid: id + 2)
        if let terrain = layout.terrain {
            drawSolid(buf, terrain, mat: Mat.ground, oid: ModelPlace.terrainOid)
        }
        for (k, entry) in layout.scenery.enumerated() {
            switch roles[k] {
            case .bamboo, .bambooLeaf, .grass, .salLeaf:
                continue
            default:
                let oid = UInt16(truncatingIfNeeded: ModelPlace.sceneryOidBase + k)
                if entry.mesh.isLines {
                    drawMesh(buf, entry.mesh, mat: entry.material, oid: oid)
                } else {
                    drawSolid(buf, entry.mesh, mat: entry.material, oid: oid)
                }
            }
        }
    }

    /// The time-varying part of the frame: the per-frame clock and breeze, the swaying bamboo and grass, the
    /// animals, the pool ring map and the night sky.
    override func drawDynamic(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        readClock()
        breeze = t * 0.85
        let cells = buf.cols * buf.rows
        if waterTag.count != cells { waterTag = [UInt8](repeating: 0, count: cells) } else {
            for k in waterTag.indices { waterTag[k] = 0 }
        }
        for (k, entry) in layout.scenery.enumerated() {
            let oid = UInt16(truncatingIfNeeded: ModelPlace.sceneryOidBase + k)
            switch roles[k] {
            case .bamboo, .bambooLeaf:
                drawBamboo(buf, entry.mesh, k, oid: oid, mat: entry.material, t: t)
            case .grass:
                drawGrass(buf, entry.mesh, oid: oid, t: t)
            default:
                break
            }
        }
        leaves.draw(buf, camera: cam, time: t, tint: gradeTint * (1.24 - 0.04 * nightNow), moonlight: nightNow)
        if nightNow < 0.9 { drawMotes(buf, t) }
        cast(buf, cam)
        stirred = false
        if anyoneInPool(buf) {
            stirred = true
            mapPool(cast)
        }
        if night > 0.3 { drawNight(buf, t) }
    }

    // MARK: after every cell is drawn

    override func finish(_ buf: CellBuffer, backdrop: inout [V3], t: Float) {
        mirror.update(buf, cam: cam, height: poolAt.y)
        reflect(buf, t)
        drawPerches(buf)
        if nightNow > 0.3 { moonlight.reflect(buf, time: t, tags: waterTag) }
    }

    @inline(__always) private func put(_ buf: CellBuffer, _ i: Int, _ g: UInt8, _ c: V3) {
        buf.glyph[i] = g
        buf.color[i] = V3(clamp01(c.x), clamp01(c.y), clamp01(c.z))
    }

    /// The animal in the pool, laid on the water as broken horizontal strokes: gold where its coat is warm, cream
    /// where it is pale, a dim steel teal where it is dark. A slow swell shifts each row a column or so, read only
    /// from water cells, so the edge of the reflection frays. Ring crests, the shore and the shallows stay on top.
    private func reflect(_ buf: CellBuffer, _ t: Float) {
        let cols = buf.cols, rows = buf.rows
        let tagged = waterTag.count == cols * rows
        let day = 1 - nightNow
        let gold = rgb(236, 138, 40), cream = rgb(236, 196, 128), steel = rgb(30, 92, 90)
        for r in 0..<rows {
            let swell = 1.2 * sin(Float(r) * 0.83 + t * 0.7) + 0.55 * sin(Float(r) * 2.3 - t * 1.25)
            let dx = Int(swell.rounded())
            for c in 0..<cols {
                let i = r * cols + c
                guard buf.mat[i] == Mat.water else { continue }
                if tagged && waterTag[i] != 0 { continue }
                var src = mirror.source(at: i)
                let cc = c + dx
                if dx != 0, cc >= 0, cc < cols, buf.mat[i + dx] == Mat.water { src = mirror.source(at: i + dx) }
                guard let s = src, s >= 0, s < cols * rows else { continue }
                // the water breaks the streaks into runs along the world, plus a few gaps that travel with the swell
                let wp = buf.par[i]
                let wx = wp.x.isFinite ? wp.x : 0, wz = wp.z.isFinite ? wp.z : 0
                let runBand = Int((wz * 9).rounded(.down))
                let runSeg = Int((wx * 2.6 + Float(runBand) * 0.61).rounded(.down))
                if hash01(runSeg &* 5 &+ 3, runBand &+ 17) < 0.16 || sin(wx * 3.1 + wz * 11 - t * 0.9) > 0.86 {
                    put(buf, i, 0, .zero)
                    continue
                }
                let sc = buf.color[s]
                let lum = sc.x * 0.3 + sc.y * 0.59 + sc.z * 0.11
                if lum < 0.1 || buf.glyph[s] == 0 {
                    // the dark of the coat: a low teal shadow, broken in runs
                    if hash01(runSeg &+ 101, runBand &* 7 &+ 1) < 0.5 {
                        put(buf, i, ch("-"), grade(steel * (0.28 * (0.7 + 0.3 * day))))
                    } else {
                        put(buf, i, 0, .zero)
                    }
                    continue
                }
                let tone = sc.x - sc.z > 0.12 ? gold : cream
                let k = (0.42 + 0.4 * min(lum * 1.5, 1)) * (0.6 + 0.4 * day)
                put(buf, i, lum > 0.4 ? ch("=") : ch("-"), grade(tone * k))
            }
        }
    }

    /// The branches a climber sits on, as one unbroken stroke over the bark, warm and a little brighter than it, so the
    /// langur reads as sitting on something. Never over an animal, nor over anything that stands in front.
    private func drawPerches(_ buf: CellBuffer) {
        let cols = buf.cols, rows = buf.rows
        let wood = rgb(170, 140, 102)
        for pr in perches {
            let a = pr.a, b = pr.b
            guard simd_dot(a - cam.pos, cam.fwd) > 0.3, simd_dot(b - cam.pos, cam.fwd) > 0.3 else { continue }
            let sa = cam.project(a), sb = cam.project(b)
            guard sa.x.isFinite, sa.y.isFinite, sa.z.isFinite, sb.x.isFinite, sb.y.isFinite, sb.z.isFinite else { continue }
            let dx = sb.x - sa.x, dy = sb.y - sa.y
            let span = max(abs(dx), abs(dy))
            guard span > 0, span < 400 else { continue }
            let steps = Int(span.rounded(.up))
            let g = strokeGlyph(dx, dy)
            let fc = Float(cols), fr = Float(rows)
            for k in 0...steps {
                let u = Float(k) / Float(steps)
                let fx = sa.x + dx * u, fy = sa.y + dy * u
                guard fx >= 0, fy >= 0, fx < fc, fy < fr else { continue }
                let x = Int(fx), y = Int(fy)
                guard x < cols, y < rows else { continue }
                let z = sa.z + (sb.z - sa.z) * u
                let i = y * cols + x
                let m = buf.mat[i]
                if m == Mat.creature { continue }
                if m != Mat.empty && buf.depth[i] < z - 0.3 { continue }
                let f = cam.fog(z)
                let sh = shaft(a + (b - a) * u)
                put(buf, i, g, grade(lerp(wood, rgb(196, 158, 108), sh) * ((0.42 + 0.12 * sh) * (0.55 + 0.45 * f))))
            }
        }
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
        guard clumpOf[k] != 0, let clump = clumps[clumpOf[k]], idx.count >= 2 else { return }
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
        moonlight.draw(buf, center: cam.project(moonAt), aspect: cam.aspect, strength: n, time: t)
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
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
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
                break  // the dense leaf proxies are replaced by individual leaves in drawDynamic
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

    /// A few drifting specks catch the light only as they cross the gap in
    /// the canopy. Their depth lets the foreground branches mask them.
    private func drawMotes(_ buf: CellBuffer, _ t: Float) {
        for speck in motes {
            let a = t * speck.sp + speck.ph
            let p = speck.home + V3(0.21 * sin(0.43 * a), 0.13 * sin(0.62 * a), 0.16 * cos(0.47 * a))
            let light = shaft(p) * smooth(-0.4, 0.95, sin(a + speck.ph))
            if light > 0.02 && simd_dot(p - cam.pos, cam.fwd) > 0.2 {
                buf.plot(cam.project(p), ch("."), grade(rgb(255,181,77) * light))
            }
        }
    }

    /// Sun filtered through the clearing, strongest in the low light.
    @inline(__always) private func shaft(_ p: V3) -> Float {
        let day = 1 - nightNow
        guard day > 0.05, p.x.isFinite, p.y.isFinite, p.z.isFinite else { return 0 }
        let u = p.x + 0.75 * p.y - 0.35 * p.z
        let m = u - 6.5 * (u / 6.5).rounded(.down)
        let band = smooth(1.2, 2.0, m) * smooth(3.4, 2.5, m)
        return band * day * (0.55 + 0.45 * duskNow) * (0.7 + 0.3 * vnoise(p.y * 0.8, p.x * 0.6 + 3))
    }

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
        // the sloping amber ledge at the water's edge: a dense band of lit sand just outside the pool, by day,
        // nearer and brighter where the eye is close
        let lex = (p.x - poolAt.x) / poolR.x, lez = (p.z - poolAt.z) / poolR.y
        let le = (lex * lex + lez * lez).squareRoot()
        let ledge = smooth(0.98, 1.06, le) * smooth(1.42, 1.18, le) * (1 - nightNow) * (1 - 0.6 * bank)
        if ledge > 0.25 {
            let hl2 = hash01(laid.c &* 11 &+ 5, laid.r &* 3)
            guard hl2 < 0.55 + 0.35 * ledge else { return (0, .zero) }
            let grain = vnoise(p.x * 6 + 1, p.z * 17 + 0.35 * sin(11 * p.x))
            let glint = smooth(0.34, 0.79, grain) * (0.62 + 0.38 * hl2)
            let amber = lerp(rgb(154, 73, 19), rgb(255, 174, 65), glint)
            let g: UInt8 = hl2 < 0.18 ? ch("=") : hl2 < 0.40 ? ch(":") : glint > 0.46 ? ch("#") : ch("+")
            return (g, grade(amber * ((0.25 + 0.42 * ledge + 0.29 * glint) * fade)))
        }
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
        // low warm light raking a few patches of the near sand, fixed to the world; the rest of the bed stays dim
        let graze = (1 - bank) * (1 - damp) * (1 - nightNow) * smooth(9.5, 4, at)
            * smooth(0.52, 0.74, vnoise(p.x * 0.42 + 1.7, p.z * 0.6 - 0.4))
        b *= 1 + 0.45 * graze
        guard b > 0.3 else { return (0, .zero) }
        let sh = shaft(p) * bank
        var sand = lerp(rgb(168, 156, 132), rgb(108, 100, 80), max(bank, damp * 0.6))
        sand = lerp(sand, rgb(236, 168, 64), min(0.75 * graze + 0.6 * sh, 0.85))
        let g: UInt8 = b > 0.75 && bank < 0.5 ? ch(":") : ch(".")
        // the sand at the eye's feet a little brighter: the near bed holds the picture's floor
        let near = (1 + 0.35 * smooth(8.5, 3, at)) * (1 + 0.4 * graze + 0.3 * sh)
        return (g, grade(sand * ((0.14 + 0.36 * min(b, 1.2)) * (1 - 0.25 * bank) * near)))
    }

    private func waterCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ t: Float) -> (UInt8, V3) {
        let p = buf.par[i]
        let d = buf.depth[i]
        let f = cam.fog(d)
        let slate = rgb(96, 118, 128)
        let steel = rgb(70, 94, 100)
        let tagged = waterTag.count == buf.cols * buf.rows
        // the rings round anything that stands or lies in it
        if let rp = ripple(p.x, p.z), rp.d < 1.1 {
            if rp.d < 0.07 {
                if tagged { waterTag[i] = 1 }
                return (ch("~"), grade(rgb(170, 186, 196) * (0.55 * f)))
            }
            let phase = rp.d / 0.17 - t * 0.9
            let fr = phase - phase.rounded(.down)
            if fr < 0.24 {
                if tagged { waterTag[i] = 1 }
                let a = (1 - rp.d / 1.1)
                let dx = p.x - rp.from.x, dz = p.z - rp.from.y
                let tang = norm(V3(-dz, 0, dx), V3(1, 0, 0))
                let s0 = cam.project(p), s1 = cam.project(p + tang * 0.05)
                return (strokeGlyph(s1.x - s0.x, s1.y - s0.y), grade(slate * ((0.25 + 0.55 * a) * f)))
            }
        }
        let cols = buf.cols, id = buf.oid[i]
        // the far shore: a thin pale line where the water meets the bank, broken and uneven along it, with the
        // bank's shadow a row under it
        if r > 0 {
            let j = i - cols
            let above = buf.mat[j]
            let poolAbove = above == Mat.water && buf.oid[j] == id
            if above != Mat.creature && !poolAbove {
                if tagged { waterTag[i] = 2 }
                let hx = Int((p.x * 7 + 0.8 * sin(p.z * 5)).rounded(.down))
                let h = hash01(hx &* 13 &+ 5, 41)
                guard h > 0.2 else { return (0, .zero) }
                let g: UInt8 = h < 0.62 ? ch("_") : h < 0.8 ? ch("-") : h < 0.92 ? ch("~") : ch(".")
                return (g, grade(rgb(251, 152, 40) * ((0.60 + 0.32 * hash01(hx, 43)) * f)))
            }
            if r > 1 && poolAbove {
                let j2 = j - cols
                let above2 = buf.mat[j2]
                if above2 != Mat.creature && !(above2 == Mat.water && buf.oid[j2] == id) {
                    if tagged { waterTag[i] = 2 }
                    let h = hash01(Int((p.x * 5).rounded(.down)) &+ 77, 47)
                    guard h < 0.45 else { return (0, .zero) }
                    return (h < 0.2 ? ch("_") : ch("-"), grade(steel * (0.2 * f)))
                }
            }
        }
        // the near edge: broken shallows over the sand
        if r + 1 < buf.rows {
            let j = i + cols
            let below = buf.mat[j]
            if below != Mat.creature && !(below == Mat.water && buf.oid[j] == id) {
                if tagged { waterTag[i] = 2 }
                let hx = Int((p.x * 6 + 0.5 * sin(p.z * 3)).rounded(.down))
                let h = hash01(hx &* 7 &+ 3, 53)
                guard h > 0.3 else { return (0, .zero) }
                let g: UInt8 = h < 0.55 ? ch("~") : h < 0.8 ? ch(",") : ch(".")
                return (g, grade(rgb(150, 156, 146) * ((0.2 + 0.2 * h) * f)))
            }
        }
        // the body: short dashes of teal and cyan on wavering bands of depth, quiet dark between them, crowding
        // towards the far shore; now and then a dash of the bank's orange light
        let far = clamp01((poolAt.z + poolR.y - p.z) / (2 * poolR.y))
        let swell = sin(p.x * 3.7 - t * 0.58 + p.z * 1.3)
        let bandF = p.z * 12 + 0.8 * sin(p.x * 1.7 + p.z * 2.3) + 0.38 * swell
        let band = Int(bandF.rounded(.down))
        // each band is cut into pieces of irregular length (about 2 to 14 cells), most of them dark
        let hb = hash01(band &* 29 &+ 11, 59)
        let run = p.x * (3.7 + 6.8 * hb) + Float(band) * 0.37 + 0.22 * sin(1.23 * t + 17 * hb) + t * 0.061
        let seg = Int(run.rounded(.down))
        let hs = hash01(seg &+ band &* 31, 61)
        // pieces start a little late and end early, so neighbours never join into a ruler line
        let fr = run - run.rounded(.down)
        let inset = 0.05 + 0.15 * hash01(seg &* 7 &+ 1, band &+ 3)
        guard fr > inset, fr < 1 - inset else { return (0, .zero) }
        let on = 0.22 + 0.41 * far
        guard hs < on else { return (0, .zero) }
        let pick = hs / on
        // Warm streaks under the exposed roots and the ochre shelf. The
        // middle of the pool reflects the gap in the trees.
        let root = smooth(0.72, 1.50, abs(p.x) + 0.18 * sin(23 * p.z + t))
        let sun = sin(6.4 * p.x + 0.6 * swell + 18 * p.z - 1.25 * t)
        if sun > 0.79 && root > 0.45 {
            let crest = smooth(0.79, 0.99, sun)
            return (ch("="), grade(lerp(rgb(154, 69, 14), rgb(255, 165, 43), crest) * f * 0.78))
        }
        if pick < 0.15 + 0.59 * root {
            let gleam = 0.58 + 0.26 * sin(24 * p.z - t * 1.6 + 6 * p.x)
            return (pick > 0.32 ? ch("=") : ch("-"), grade(rgb(251, 115, 12) * ((gleam + 0.18 * far) * f)))
        }
        if pick < 0.48 {
            return (pick < 0.3 ? ch("=") : ch("-"), grade(rgb(60, 214, 200) * ((0.48 + 0.3 * far) * f)))
        }
        return (pick < 0.75 ? ch("~") : ch("-"), grade(rgb(34, 132, 128) * ((0.3 + 0.2 * far) * f)))
    }

    /// Fine fissures in the light-facing wood, with an unlit strip between
    /// the reflected amber from the pool and the crown of the trunk.
    private func salCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ k: Int) -> (UInt8, V3) {
        let p = buf.par[i]
        let near = k == roles.count || (p.x > 0.6 && p.z > -1.5)
        let l = clamp01(buf.lum[i])
        let lay = cam.laid(c, r, depth: buf.depth[i], by: firstEye)
        let seed = hash01(lay.c &* 13, lay.r &* 11)
        let shade = vnoise(p.x * 22 + p.y * 2, p.y * 4 + p.z * 17)
        let shaftLight = shaft(p)
        let gold = near ? rgb(255, 154, 54) : rgb(210, 148, 28)
        let umber = near ? rgb(165, 66, 12) : rgb(124, 71, 9)
        // A moving penumbra alters the value of existing marks only.
        let flutter = sin(3 * p.y + 5 * p.x + breeze)
        let poolLight = 0.5 + 0.5 * sin(11 * p.y - 4 * p.x + 0.8 * flutter)
        let key = l + 0.21 * (shade - 0.5) + 0.22 * shaftLight
        let level = smooth(0.41, 1.05, key)
        let bounce = nightNow * smooth(0.76, 0.07, p.y) * poolLight
        let wash = 0.81 + 0.28 * poolLight + 0.1 * flutter + 0.46 * bounce
        let haze = near ? wash : wash * 0.99 * smooth(21, 10, buf.depth[i])
        let edge = buf.rim(c, r)
        if edge.edge && seed < 0.83 {
            let g = key > 0.68 ? ch("#") : rimGlyph(edge.gx, edge.gy, round: false)
            return (g, grade(lerp(umber, gold, level) * ((0.42 + 0.56 * level) * haze)))
        }
        guard haze > 0.05 else { return (0, .zero) }
        let grain = p.x * 41 + p.z * 27 + p.y * 2.2 + shade * 3.4
        let ridge = 0.5 + 0.5 * sin(grain)
        let b = level * 0.77 + 0.32 * ridge + 0.17 * shade
        guard seed < b * (near ? 1.02 : 0.70) else { return (0, .zero) }
        let g: UInt8 = b > 0.98 ? ch("#") : ridge > 0.83 ? ch("x") : seed < 0.22 ? ch(":") : ch("+")
        let tone = lerp(umber, gold, level * level)
        let crest = smooth(0.86, 1, key) * (0.44 + 0.56 * ridge)
        let mould = lerp(tone, rgb(255, 166, 76), crest * 0.50)
        return (g, grade(mould * (haze * (0.11 + b * 0.47 + 0.37 * crest))))
    }

    /// A bamboo culm: a stroke along it, dry yellow-green.
    @inline(__always) private func culmCell(_ buf: CellBuffer, _ i: Int) -> (UInt8, V3) {
        let p = buf.par[i]
        let l = clamp01(buf.lum[i])
        return (strokeGlyph(p.x, p.y), grade(rgb(188, 168, 62) * (0.34 + 0.62 * l)))
    }

    /// A bamboo leaf: a short stroke, a little greener than the culm and dimmer.
    @inline(__always) private func leafStroke(_ buf: CellBuffer, _ i: Int) -> (UInt8, V3) {
        let p = buf.par[i]
        let l = clamp01(buf.lum[i])
        return (strokeGlyph(p.x, p.y), grade(rgb(176, 166, 58) * (0.32 + 0.55 * l)))
    }

    /// Broad caps catch the sun, then the faces fall away in layers of
    /// ochre grit. Keep the far bank behind the animals in deep shadow.
    private func rockCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int) -> (UInt8, V3) {
        let p = buf.par[i]
        let l = clamp01(buf.lum[i])
        let lay = cam.laid(c, r, depth: buf.depth[i], by: firstEye)
        let h = hash01(lay.c &* 5, lay.r &* 9)
        let fade = 0.065 + 0.935 * smooth(-1.5, -0.12, p.z)
        let rim = buf.rim(c, r)
        let veins = vnoise(p.x * 11 + 0.7, p.z * 14 + p.y * 25)
        let glint = clamp01(2.30 * (l - 0.56) + (veins - 0.5) * 0.69 + (rim.edge ? 0.25 : 0))
        guard h < 0.24 + glint * 0.86 || rim.edge else { return (0, .zero) }
        let g: UInt8 = glint > 0.75 ? (h > 0.48 ? ch("#") : ch("+")) : h < 0.19 ? ch(":") : ch("=")
        if rim.edge && l > 0.7 && h > 0.20 {
            return (g, grade(rgb(255, 185, 105) * (0.82 * fade)))
        }
        let tone = lerp(rgb(145, 76, 26), rgb(252, 162, 88), glint)
        let sun = 0.93 + 0.16 * sin(6 * p.x + 3 * p.z + 0.6 * breeze)
        return (g, grade(tone * ((0.19 + 0.66 * glint) * fade * sun)))
    }
}
