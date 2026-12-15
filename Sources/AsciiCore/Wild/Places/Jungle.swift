// Galley V2 art. Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// A dry stream bed in central Indian sal and bamboo forest in the hot season. The eye stands low on the sand and
/// looks across the last shallow pool to a bank of broken rock, straight sal trunks and an arching clump of bamboo.
/// Mostly dark: the trunks are outlines with a few marks of bark, the sand is a sparse grain keyed to the world, and by
/// day dusty light falls in a few slanted lanes. At night the moon is up and a few fireflies blink.
final class Jungle: Habitat {
    static let place = Place(key: "jungle", title: "Jungle",
                             about: "A dry stream bed in sal and bamboo forest in the hot season, with the last pool of water in it.")

    let grid: Grid
    let seed: UInt64
    let terrain: Terrain
    var cam = Camera()
    var firstEye = Camera()
    var flight = Flight()
    var kind: SceneKind { .jungle }
    var glowStrength: Float { 0.3 }

    private let eye: V3
    private let sink: Float
    private let visH: Float
    private let picAspect: Float
    private var clock = Clock()
    private var lanes = SIMD2<Float>.zero

    // the pool
    private let poolAt: V3
    private let poolR: SIMD2<Float>
    private static let waterY: Float = -0.1

    private struct Trunk { var a: V3; var b: V3; var r: Float; var top: Float; var oid: UInt16 }
    private var trunks: [Trunk] = []
    private var branches: [Trunk] = []
    private struct Culm { var pts: [V3]; var phase: Float; var oid: UInt16; var leaves: [(at: Int, dir: V3, len: Float)] }
    private var culms: [Culm] = []
    private var twig: (a: V3, b: V3) = (.zero, .zero)
    private struct Rock { var c: V3; var P: [V3]; var N: [V3]; var oid: UInt16 }
    private var rocks: [Rock] = []
    private struct Fly { var home: V3; var ph: Float; var sp: Float }
    private var flies: [Fly] = []
    private var marks: [Landmark] = []
    private var moonAt = V3(0, 20, -60)

    // a map of the pool from above, of how low anything is over it, for the rings it makes in the water
    private let mapCols = 64, mapRows = 34
    private let mapCell: Float = 0.06
    private var map: CellBuffer
    private var seedAt: [SIMD2<Float>]
    private var seedD: [Float]
    private var stirred = false

    static let groundOid: UInt16 = 1
    static let waterOid: UInt16 = 2
    static let trunkOid: UInt16 = 10
    static let branchOid: UInt16 = 30
    static let culmOid: UInt16 = 40
    static let leafOid: UInt16 = 80
    static let rockOid: UInt16 = 100

    init(grid: Grid, seed: UInt64) {
        self.grid = grid
        self.seed = seed
        var dice = RNG(seed ^ 0x7A_6E1E)

        // The eye: low on the bed, looking across the pool. The tiger walking the middle of the bed is about two
        // fifths of the picture across.
        // A text cell is taller than it is wide: the grid's cellAspect is cell height / cell width.
        let cellA = grid.cellAspect
        let aspect = Float(grid.cols) / (Float(grid.rows) * cellA)
        picAspect = aspect
        let mid: Float = 7.6
        var visW: Float = 4.6
        var vh = visW / aspect
        if vh > 4.2 {
            vh = 4.2
            visW = vh * aspect
        }
        visH = vh
        let horizon: Float = 0.42
        var c = Camera()
        c.aspect = cellA
        c.pos = V3(0, 0.95, 7.4)
        c.frame(rows: grid.rows, height: vh, at: mid)
        c.hazeFrom = 9
        c.cx = Float(grid.cols) / 2
        c.cy = Float(grid.rows) * horizon
        cam = c
        eye = c.pos

        poolAt = V3(0.3, Jungle.waterY, 1.5)
        poolR = SIMD2(1.55, 0.85)
        let pool = (poolAt, poolR)
        let ox = Float(seed % 389) * 0.31, oz = Float(seed % 211) * 0.43
        let shape: (Float, Float) -> Float = { x, z in Jungle.height(x, z, ox: ox, oz: oz, pool: pool) }
        // the ground as far as its grain shows: past that it is dark anyway
        let halfX = visW * 0.5 * (c.pos.z + 13) / mid + 0.5
        terrain = Terrain(height: shape, xRange: (-halfX)...halfX, zRange: (-12.5)...(c.pos.z - 2.2), step: 0.26)

        map = CellBuffer(depths: 64, rows: 34)
        map.undersides = true
        seedAt = [SIMD2<Float>](repeating: .zero, count: 64 * 34)
        seedD = [Float](repeating: .greatestFiniteMagnitude, count: 64 * 34)

        // how far the flight may take the eye down without it going into the bank in front
        var ahead = -Float.greatestFiniteMagnitude
        var z = eye.z - 3.0
        while z <= eye.z - 2.3 {
            var x: Float = -2
            while x <= 2 {
                ahead = max(ahead, terrain.height(x, z))
                x += 0.2
            }
            z += 0.1
        }
        sink = clampf(eye.y - 0.05 - ahead - 0.1, 0, 0.12)

        build(&dice)
        look(0)
        firstEye = cam
        // the moon, far off, high in the gap between the trunks on the right
        let md: Float = 60
        moonAt = V3((Float(grid.cols) * 0.71 - cam.cx) / (cam.focal * cam.aspect) * md + cam.pos.x,
                    cam.pos.y + (cam.cy - Float(grid.rows) * 0.07) / cam.focal * md, cam.pos.z - md)
    }

    // MARK: the ground

    /// Where the far bank begins to rise, at x.
    @inline(__always) private static func bankLine(_ x: Float) -> Float { -2.1 + 0.45 * sin(x * 0.42 + 1.1) + 0.2 * sin(x * 1.3) }

    private static func height(_ x: Float, _ z: Float, ox: Float, oz: Float, pool: (V3, SIMD2<Float>)) -> Float {
        let n1 = vnoise(x * 0.5 + ox, z * 0.5 + oz) - 0.5
        let n2 = vnoise(x * 1.7 + oz, z * 1.7 + ox) - 0.5
        // the bed: nearly level sand with a gentle lean
        var h = 0.05 * n1 + 0.015 * n2 + 0.02 * x * 0.1
        // the far bank and the forest floor behind it
        let b = bankLine(x)
        let up = smooth(b, b - 2.2, z)
        h += up * (1.0 + 0.25 * n1 + 0.1 * n2)
        h += min(max(b - 2.2 - z, 0), 8) * 0.04 + 0.15 * (vnoise(x * 0.2 + ox, z * 0.2) - 0.5) * smooth(b - 2, b - 6, z)
        // the near edge of the bed rises a little towards the eye
        h += 0.12 * smooth(3.0, 4.2, z)
        // the pool: a scoop in the bed
        let ex = (x - pool.0.x) / pool.1.x, ez = (z - pool.0.z) / pool.1.y
        let e = (ex * ex + ez * ez).squareRoot()
        h -= 0.5 * smooth(1.32, 0.45, e)
        return h
    }

    private func build(_ dice: inout RNG) {
        let terr = terrain
        func g(_ x: Float, _ z: Float) -> Float { terr.height(x, z) }

        // sal trunks: (x, z, radius); the first two stand on the bed and are scratched and sniffed
        let spots: [(Float, Float, Float)] = [
            (-1.95, 0.35, 0.25), (1.85, -1.75, 0.2),
            (-1.05, -4.9, 0.22), (0.95, -6.6, 0.18), (3.0, -4.6, 0.26), (-2.8, -8.6, 0.2),
            (2.2, -10.5, 0.17), (-0.3, -12.5, 0.15), (-4.4, -6.2, 0.3), (4.9, -8.0, 0.22),
        ]
        for (i, s) in spots.enumerated() {
            let gy = g(s.0, s.1)
            let a = V3(s.0, gy - 0.3, s.1)
            // as tall as the picture shows it, from where it stands
            let tall = 1.5 + 0.2 * (7.4 - s.1)
            let b = V3(s.0 + dice.range(-0.04, 0.04), gy + tall, s.1)
            trunks.append(Trunk(a: a, b: b, r: s.2, top: s.2 * 0.9, oid: Jungle.trunkOid + UInt16(i)))
            marks.append(Landmark(.trunk, at: V3(s.0, gy + 1.5, s.1), across: SIMD2(s.2, s.2), high: 16,
                                  a: V3(s.0, gy, s.1), b: b, radius: s.2))
            if i < 2 {
                marks.append(Landmark(.scratch, at: V3(s.0, gy + 0.5, s.1), across: SIMD2(s.2, s.2), high: 1.2,
                                      a: V3(s.0, gy, s.1), b: V3(s.0, gy + 1.2, s.1), radius: s.2))
            }
        }
        // branches to sit on, off two sal trunks
        let limbs: [(Int, Float, Float, Float)] = [(1, 1.95, 1, 0.75), (2, 2.65, -1, 0.85), (4, 2.9, -1, 0.7)]
        for (k, l) in limbs.enumerated() {
            let t = trunks[l.0]
            let y = g(t.a.x, t.a.z) + l.1
            let a = V3(t.a.x + l.2 * t.r * 0.6, y, t.a.z)
            let b = V3(t.a.x + l.2 * l.3, y + 0.32, t.a.z + 0.12)
            branches.append(Trunk(a: a, b: b, r: 0.045, top: 0.025, oid: Jungle.branchOid + UInt16(k)))
            marks.append(Landmark(.perch, at: (a + b) / 2, high: 0, a: a, b: b, radius: 0.04))
        }

        // a clump of bamboo on the bank, culms arching out over the bed
        let base = V3(-1.55, g(-1.55, -3.3), -3.3)
        let n = 7
        for i in 0..<n {
            let q = Float(i) / Float(n - 1)
            let lean = (q - 0.4) * 2.4 + dice.range(-0.15, 0.15)
            let foot = base + V3(dice.range(-0.3, 0.3), -0.1, dice.range(-0.25, 0.25))
            let tall = dice.range(3.4, 4.8)
            let outward = V3(sin(lean), 0, cos(lean) * 0.3 + 0.2)
            // up, then out and over: the top of each culm bows down
            let mid = foot + V3(0, tall * 0.8, 0) + outward * (tall * 0.12)
            let tip = foot + V3(0, tall * (0.62 - 0.12 * abs(lean)), 0) + outward * (tall * (0.62 + 0.15 * abs(lean)))
            var pts: [V3] = []
            for s in 0...12 {
                let t = Float(s) / 12
                let ab = lerp(foot, mid, t), bc = lerp(mid, tip, t)
                pts.append(lerp(ab, bc, t))
            }
            var leaves: [(at: Int, dir: V3, len: Float)] = []
            for s in 5...12 where dice.uni() < 0.4 {
                let d = norm(V3(dice.range(-0.55, 0.55), -1, dice.range(-0.4, 0.4)))
                leaves.append((s, d, dice.range(0.2, 0.34)))
            }
            culms.append(Culm(pts: pts, phase: dice.range(0, TAU), oid: Jungle.culmOid + UInt16(i), leaves: leaves))
        }
        // a twig off the nearest culm at about two metres, for a small bird
        if let c = culms.first(where: { $0.pts[0].x > base.x - 0.2 }) ?? culms.first {
            let at = c.pts[3]
            twig = (at, at + V3(0.45, 0.08, 0.15))
            marks.append(Landmark(.perch, at: (twig.a + twig.b) / 2, high: 0, a: twig.a, b: twig.b, radius: 0.012))
        }

        // pale broken rocks at the foot of the bank and round the pool
        let stones: [(Float, Float, Float)] = [
            (-1.25, 2.85, 0.22), (-0.9, 3.15, 0.12), (2.05, 2.3, 0.3), (2.35, 2.85, 0.15),
            (-0.6, -2.25, 0.34), (0.35, -2.45, 0.2), (2.7, -2.3, 0.42), (-2.75, -1.75, 0.3),
            (-1.85, 3.5, 0.2), (0.75, 3.6, 0.14), (-3.4, 1.8, 0.35), (3.3, 0.6, 0.28),
        ]
        for (i, s) in stones.enumerated() {
            rocks.append(makeRock(V3(s.0, g(s.0, s.1), s.1), s.2, &dice, oid: Jungle.rockOid + UInt16(i)))
        }

        // fireflies over the bed at night
        for _ in 0..<14 {
            flies.append(Fly(home: V3(dice.range(-2.6, 2.6), dice.range(0.3, 1.7), dice.range(-3.5, 2.2)),
                             ph: dice.range(0, TAU), sp: dice.range(0.6, 1.4)))
        }

        marks.append(Landmark(.water, at: poolAt, across: poolR * 0.82))
        marks.append(Landmark(.start(.ground), at: V3(-0.9, g(-0.9, -0.3), -0.3)))
        if let b = branches.first { marks.append(Landmark(.start(.trees), at: (b.a + b.b) / 2)) }
        marks.append(Landmark(.start(.air), at: V3(0.6, g(0.6, -1) + 1.9, -1)))
        let look = V3(2.7, g(2.7, -2.3) + 0.4, -2.3)
        marks.append(Landmark(.lookout, at: look, across: SIMD2(0.4, 0.3), high: 0.4))
    }

    private func makeRock(_ at: V3, _ r: Float, _ dice: inout RNG, oid: UInt16) -> Rock {
        let R = 6, M = 10
        var P: [V3] = [], N: [V3] = []
        let squash = dice.range(0.45, 0.7)
        var bumps: [Float] = []
        for _ in 0..<(R * M) { bumps.append(dice.range(0.8, 1.2)) }
        let c = at + V3(0, -0.25 * r, 0)
        for i in 0..<R {
            let th = Float(i) / Float(R - 1) * (.pi * 0.55)
            for j in 0..<M {
                let ph = Float(j) / Float(M) * TAU
                // flat facets: the bumps are kept per point, so the rock breaks into planes
                let k = bumps[i * M + j]
                let p = c + V3(cos(ph) * cos(th) * r * k, sin(th) * r * squash * k, sin(ph) * cos(th) * r * 0.8 * k)
                P.append(p)
                N.append(norm(V3(cos(ph) * cos(th), sin(th) * 1.3, sin(ph) * cos(th))))
            }
        }
        return Rock(c: c, P: P, N: N, oid: oid)
    }

    lazy var room: Room = {
        let e = eye
        let terr = terrain
        let half = 0.5 * visH * picAspect / 7.6 * 0.97
        let up = (Float(grid.rows) * 0.42) / cam.focal
        return Room(depth: -6.0...2.2, eye: e,
                    ground: { x, z in terr.height(x, z) },
                    halfWidthAt: { z in half * max(e.z - z, 0.5) },
                    ceilingAt: { z in e.y + up * max(e.z - z, 0.5) - 0.1 },
                    landmarks: marks)
    }()

    // MARK: the day

    func setClock(_ clock: Clock) { self.clock = clock }

    private var night: Float { clock.night }
    /// the low sun of the evening, 0 at noon
    private var dusk: Float {
        let h = clock.hour - 24 * (clock.hour / 24).rounded(.down)
        return smooth(15.5, 18.5, h) * (1 - night) + smooth(8.5, 6.5, h) * (1 - night) * 0.6
    }

    var light: V3 {
        let day = norm(V3(-0.55, 0.78, 0.32))
        let low = norm(V3(-0.85, 0.38, 0.3))
        let moon = norm(V3(-0.35, 0.85, 0.25))
        return norm(lerp(lerp(day, low, dusk), moon, night))
    }

    var backdrop: Backdrop {
        let n = night, d = dusk
        let top = Ink(0x15171A).mix(Ink(0x1A1416), d).mix(Ink(0x05080F), n)
        let bottom = Ink(0x0A0A09).mix(Ink(0x0C0908), d).mix(Ink(0x020306), n)
        let glow = Ink(r: 0.06, g: 0.055, b: 0.04).mix(Ink(r: 0.09, g: 0.05, b: 0.03), d).mix(Ink(r: 0.04, g: 0.05, b: 0.08), n)
        let at = SIMD2<Float>(lerp(0.12, 0.71, n), lerp(0.05, 0.07, n))
        return Backdrop(top: top, bottom: bottom, light: glow, lightCenter: at, lightRadius: lerp(0.8, 0.45, n), vignette: 0.5)
    }

    /// Scenery colour for the hour: a little warmer at dusk, cool and dark at night.
    @inline(__always) private func grade(_ c: V3) -> V3 {
        let n = night, d = dusk
        var v = c * V3(1 + 0.08 * d, 1 - 0.02 * d, 1 - 0.1 * d)
        v = lerp(v, simd_dot(v, V3(0.3, 0.59, 0.11)) * V3(0.66, 0.76, 1.0), 0.7 * n)
        return v * (1 - 0.38 * n)
    }

    func step(dt: Float, t: Float) {}

    func look(_ t: Float) {
        let tt = t.isFinite ? t : 0
        var p = V3(eye.x + 0.14 * sin(tt * 0.045), eye.y + 0.015 * sin(tt * 0.037), eye.z)
        let perUnit = cam.focal * cam.aspect / max(eye.z, 0.1)
        p += flight.offset(tt, perUnit: perUnit, down: sink, up: 0.2)
        cam.pos = p
    }

    // MARK: drawing

    func draw(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        lanes = cam.shift(depth: 14, by: firstEye)
        terrain.draw(buf, cam: cam, mat: Mat.ground, oid: Jungle.groundOid)
        drawPool(buf)
        for r in rocks { drawRock(buf, r) }
        for tr in trunks { cylinder(buf, tr, sides: 10) }
        for b in branches { cylinder(buf, b, sides: 6) }
        drawBamboo(buf, t)
        cast(buf, cam)
        stirred = false
        if anyoneInPool(buf) {
            stirred = true
            mapPool(cast)
        }
        if night > 0.3 { drawNight(buf, t) }
    }

    private func drawPool(_ buf: CellBuffer) {
        let l: Float = 0.6
        func vtx(_ x: Float, _ z: Float) -> Vtx {
            let p = V3(x, poolAt.y, z)
            return Vtx(s: cam.project(p), lum: l, p: p)
        }
        let c = vtx(poolAt.x, poolAt.z)
        let seg = 28
        let hx = poolR.x * 1.32, hz = poolR.y * 1.32
        var prev = vtx(poolAt.x + hx, poolAt.z)
        for k in 1...seg {
            let a = TAU * Float(k) / Float(seg)
            let cur = vtx(poolAt.x + hx * cos(a), poolAt.z + hz * sin(a))
            buf.tri(c, prev, cur, mat: Mat.water, oid: Jungle.waterOid)
            prev = cur
        }
    }

    private func drawRock(_ buf: CellBuffer, _ r: Rock) {
        let R = 6, M = 10
        let L = light
        var V: [Vtx] = []
        V.reserveCapacity(R * M)
        for (k, p) in r.P.enumerated() {
            let s = cam.project(p)
            let lum = (0.2 + 0.8 * max(0, simd_dot(r.N[k], L))) * (0.45 + 0.55 * cam.fog(s.z))
            V.append(Vtx(s: s, lum: lum, p: p))
        }
        for i in 0..<(R - 1) {
            for j in 0..<M {
                let jb = (j + 1) % M
                buf.tri(V[i * M + j], V[(i + 1) * M + j], V[i * M + jb], mat: Mat.rock, oid: r.oid)
                buf.tri(V[i * M + jb], V[(i + 1) * M + j], V[(i + 1) * M + jb], mat: Mat.rock, oid: r.oid)
            }
        }
        // the top
        let top = r.P[(R - 1) * M ..< R * M].reduce(V3.zero, +) / Float(M)
        let ts = cam.project(top)
        let tv = Vtx(s: ts, lum: (0.2 + 0.8 * max(0, L.y)) * (0.45 + 0.55 * cam.fog(ts.z)), p: top)
        for j in 0..<M {
            buf.tri(tv, V[(R - 1) * M + j], V[(R - 1) * M + (j + 1) % M], mat: Mat.rock, oid: r.oid)
        }
    }

    private func cylinder(_ buf: CellBuffer, _ t: Trunk, sides: Int) {
        let axis = t.b - t.a
        let len = simd_length(axis)
        guard len > 1e-4 else { return }
        let dir = axis / len
        let tmp = abs(dir.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
        let u = norm(simd_cross(dir, tmp))
        let v = simd_cross(dir, u)
        let L = light
        // a trunk flares a little at its foot
        let levels: [Float] = sides > 8 ? [0, 0.04, 1] : [0, 1]
        var rings: [[Vtx]] = []
        for f in levels {
            var ring: [Vtx] = []
            let flare: Float = sides > 8 && f == 0 ? 1.3 : 1
            let rad = lerp(t.r, t.top, f) * flare
            let c = t.a + axis * f
            for k in 0..<sides {
                let ang = TAU * Float(k) / Float(sides)
                let n = u * cos(ang) + v * sin(ang)
                let p = c + n * rad
                let s = cam.project(p)
                let lum = (0.18 + 0.82 * max(0, simd_dot(n, L))) * (0.45 + 0.55 * cam.fog(s.z))
                ring.append(Vtx(s: s, lum: lum, p: V3(Float(k) / Float(sides), p.y, 0)))
            }
            rings.append(ring)
        }
        // only the side that faces the eye: the back is always behind it
        let mid = (t.a + t.b) * 0.5
        var toEye = cam.pos - mid
        toEye -= dir * simd_dot(toEye, dir)
        let facing = norm(toEye, V3(0, 0, 1))
        for q in 0..<(rings.count - 1) {
            let A = rings[q], B = rings[q + 1]
            for k in 0..<sides {
                let ang = TAU * (Float(k) + 0.5) / Float(sides)
                if simd_dot(u * cos(ang) + v * sin(ang), facing) < -0.35 { continue }
                let k2 = (k + 1) % sides
                buf.tri(A[k], A[k2], B[k], mat: Mat.trunk, oid: t.oid)
                buf.tri(A[k2], B[k2], B[k], mat: Mat.trunk, oid: t.oid)
            }
        }
    }

    private func drawBamboo(_ buf: CellBuffer, _ t: Float) {
        for c in culms {
            var prev = cam.project(sway(c.pts[0], c, 0, t))
            for s in 1..<c.pts.count {
                let q = Float(s) / Float(c.pts.count - 1)
                let cur = cam.project(sway(c.pts[s], c, q, t))
                let lit = (0.6 - 0.3 * q) * cam.fog(cur.z)
                buf.thread(prev, cur, mat: Mat.trunk, oid: c.oid, lumA: lit, lumB: lit, par: V3(cur.x - prev.x, cur.y - prev.y, 1))
                prev = cur
            }
            for leaf in c.leaves {
                let q = Float(leaf.at) / Float(c.pts.count - 1)
                let a = sway(c.pts[leaf.at], c, q, t)
                let b = a + leaf.dir * leaf.len + V3(0.03 * sin(t * 1.3 + c.phase + Float(leaf.at)), 0, 0)
                let sa = cam.project(a), sb = cam.project(b)
                let lit = 0.55 * cam.fog(sa.z)
                buf.thread(sa, sb, mat: Mat.foliage, oid: Jungle.leafOid, lumA: lit, lumB: lit * 0.8, par: V3(sb.x - sa.x, sb.y - sa.y, 0))
            }
        }
        let a = cam.project(twig.a), b = cam.project(twig.b)
        buf.thread(a, b, mat: Mat.trunk, oid: Jungle.culmOid, lumA: 0.5, lumB: 0.5, par: V3(b.x - a.x, b.y - a.y, 1))
    }

    @inline(__always) private func sway(_ p: V3, _ c: Culm, _ q: Float, _ t: Float) -> V3 {
        let w = q * q
        return p + V3(0.18 * w * sin(t * 0.31 + c.phase), 0, 0.06 * w * sin(t * 0.23 + c.phase * 1.7))
    }

    private func drawNight(_ buf: CellBuffer, _ t: Float) {
        let n = smooth(0.3, 0.9, night)
        // the moon, far off over the trees
        // in a gap of the sky near where it stands, so that no trunk cuts it in half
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
        let r0 = max(Int(min(a.y, b.y)) - 12, 0), r1 = min(Int(max(a.y, b.y)), buf.rows - 1)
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
        for r in 0..<mapRows {
            for c in 0..<mapCols {
                let i = r * mapCols + c
                let d = map.depth[i]
                let x = poolAt.x + (Float(c) + 0.5 - top.cx) * mapCell
                let z = poolAt.z + (Float(r) + 0.5 - top.cy) * mapCell
                if d < 1e30 && top.pos.y + d < lowest {
                    seedAt[i] = SIMD2(x, z)
                    seedD[i] = 0
                } else {
                    seedD[i] = .greatestFiniteMagnitude
                }
            }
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

    @inline(__always) private func lane(_ col: Int, _ row: Int, _ t: Float) -> (UInt8, V3) {
        let day = 1 - night
        guard day > 0.05 else { return (0, .zero) }
        // dusty light slants down from the upper left; the motes on a lane drift down it
        let (c, r) = Camera.laid(col, row, lanes)
        let l = c - r
        guard ((l % 3) + 3) % 3 == 0 else { return (0, .zero) }
        let density = grid.density
        let band = vnoise(Float(l) * 0.05 / density + t * 0.02, 5.3)
        var inten = max(0, band - 0.55) / 0.45
        inten *= smooth(firstEye.cy + 4 * density, firstEye.cy - 16 * density, Float(r))
        guard inten > 0.05 else { return (0, .zero) }
        let shift = Int(t * 1.1 * density)
        guard hash01(l, floorDiv(r - shift, max(Int((4 * density).rounded()), 1))) < 0.45 else { return (0, .zero) }
        let tint = lerp(rgb(132, 124, 104), rgb(150, 112, 84), dusk)
        return (ch("\\"), tint * ((0.22 + 0.6 * inten) * day))
    }

    /// the laid column of the last ground cell resolved, which is the one to the left of the next on its row
    private var lastLaid = (r: -1, c: -1, laid: 0)

    private func groundCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ t: Float) -> (UInt8, V3) {
        let p = buf.par[i], d = buf.depth[i]
        let at = cam.depth(c, r, ground: p, slope: terrain.slope(p.x, p.z), drawn: d, step: terrain.depthStep(d))
        let laid = cam.laid(c, r, depth: at, by: firstEye)
        let leftLaid = lastLaid.r == r && lastLaid.c == c - 1 ? lastLaid.laid : Int.min
        lastLaid = (r, c, laid.c)
        let fade = smooth(19, 10, at)
        guard fade > 0.02 else { return (0, .zero) }
        let b0 = Jungle.bankLine(p.x)
        let bank = smooth(b0 + 0.2, b0 - 0.6, p.z)
        // dry leaves on the bank and the edges of the bed
        let litter = (0.25 + 0.75 * bank) * 0.05
        let hl = hash01(laid.c &* 7 &+ 3, laid.r)
        if hl < litter && at < 16 {
            let h2 = hash01(laid.c, laid.r &* 5 &+ 1)
            let gl: UInt8 = h2 < 0.3 ? ch(",") : h2 < 0.55 ? ch("'") : h2 < 0.8 ? ch("~") : ch(";")
            let tone = lerp(rgb(118, 104, 70), rgb(104, 96, 72), h2)
            return (gl, grade(tone * ((0.35 + 0.4 * clamp01(buf.lum[i])) * fade)))
        }
        // grains in every other column of the first frame; where two would come side by side the second gives way
        guard laid.c & 1 == 0, !(leftLaid != Int.min && leftLaid & 1 == 0) else { return (0, .zero) }
        let l = clamp01(buf.lum[i])
        let nz = vnoise(p.x * 0.9 + 2.1, p.z * 1.6 + 0.7)
        var b = 0.1 + 1.1 * nz * nz
        b *= 0.55 + 0.6 * l
        // ripples of the dry bed
        b *= 1 + 0.3 * sin(p.z * 9 + 3 * vnoise(p.x * 0.6, p.z * 0.6)) * (1 - bank)
        // the damp rim round the pool is darker
        let ex = (p.x - poolAt.x) / poolR.x, ez = (p.z - poolAt.z) / poolR.y
        let e = (ex * ex + ez * ez).squareRoot()
        let damp = smooth(1.5, 1.05, e)
        b *= fade * (1 - 0.35 * damp)
        guard b > 0.3 else { return (0, .zero) }
        let sand = lerp(rgb(160, 152, 134), rgb(112, 112, 98), max(bank, damp * 0.6))
        let g: UInt8 = b > 0.75 ? ch(":") : ch(".")
        return (g, grade(sand * (0.14 + 0.36 * min(b, 1.2))))
    }

    private func waterCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int, _ t: Float) -> (UInt8, V3) {
        let p = buf.par[i]
        let d = buf.depth[i]
        let f = cam.fog(d)
        let slate = rgb(96, 116, 130)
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
        if r > 0 && buf.mat[i - buf.cols] != Mat.water && buf.mat[i - buf.cols] != Mat.creature {
            return (ch("_"), grade(slate * (0.42 * f)))
        }
        let w = vnoise(p.x * 1.5 + t * 0.04, p.z * 6.5 - t * 0.03)
        guard w > 0.6 else { return (0, .zero) }
        let g: UInt8 = w > 0.72 ? ch("~") : ch("-")
        return (g, grade(slate * ((0.16 + 0.4 * (w - 0.6) / 0.4) * f)))
    }

    private func trunkCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int) -> (UInt8, V3) {
        let oid = buf.oid[i]
        let l = clamp01(buf.lum[i])
        let f = cam.fog(buf.depth[i])
        let p = buf.par[i]
        if oid >= Jungle.culmOid && oid < Jungle.leafOid {
            // a bamboo culm: a stroke along it
            let tint = rgb(118, 126, 92)
            return (strokeGlyph(p.x, p.y), grade(tint * (0.35 + 0.6 * l) * min(f * 1.4, 1)))
        }
        let grey = rgb(112, 114, 106)
        let e = buf.rim(c, r)
        if e.edge {
            return (rimGlyph(e.gx, e.gy, round: false), grade(grey * ((0.5 + 0.55 * l) * min(f * 1.4, 1))))
        }
        // sparse fissures of bark, more of them on the lit side
        guard l > 0.22 else { return (0, .zero) }
        let fu = p.x * 18
        let fi = Int(fu.rounded(.down))
        let ff = fu - Float(fi)
        guard ff < 0.24 else { return (0, .zero) }
        let seg = Int((p.y * 2.2 + hash01(fi, 3) * 4).rounded(.down))
        let h = hash01(fi, seg)
        guard h < 0.25 + 0.45 * l else { return (0, .zero) }
        let g: UInt8 = h < 0.12 ? ch(":") : ch("|")
        return (g, grade(grey * ((0.12 + 0.38 * l) * f)))
    }

    private func rockCell(_ buf: CellBuffer, _ c: Int, _ r: Int, _ i: Int) -> (UInt8, V3) {
        let l = clamp01(buf.lum[i])
        let f = cam.fog(buf.depth[i])
        let pale = rgb(176, 172, 160)
        let e = buf.rim(c, r)
        if e.edge {
            return (rimGlyph(e.gx, e.gy, round: false), grade(pale * ((0.3 + 0.45 * l) * f)))
        }
        guard l > 0.55, (c + r) % 2 == 0 else { return (0, .zero) }
        let ramp = Jungle.rockRamp
        let k = min(Int((l - 0.55) / 0.45 * Float(ramp.count)), ramp.count - 1)
        // a crack here and there
        let p = buf.par[i]
        if hash01(Int((p.x * 14).rounded(.down)), Int((p.z * 14 + p.y * 9).rounded(.down))) < 0.08 {
            return (ch("/"), grade(pale * (0.22 * f)))
        }
        return (ramp[k], grade(pale * ((0.16 + 0.42 * l) * f)))
    }

    static let rockRamp: [UInt8] = Array(".:;+".utf8)

    /// How bright the ground stays where a shadow falls on it: 0.25 in full shadow, 1 in full light.
    @inline(__always) private static func shade(_ lit: ShadowMap, _ p: V3) -> Float {
        let shadowed: Float = 0.25
        return min(1, shadowed + (1 - shadowed) * lit.reaches(p))
    }

    func resolve(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        var out: (UInt8, V3) = (0, .zero)
        var solid = false
        switch buf.mat[i] {
        case Mat.empty:
            out = lane(c, r, t)
        case Mat.ground:
            out = groundCell(buf, c, r, i, t)
            out.1 *= Jungle.shade(lit, buf.par[i])
        case Mat.water:
            out = waterCell(buf, c, r, i, t)
            out.1 *= Jungle.shade(lit, buf.par[i])
            solid = true
        case Mat.trunk:
            out = trunkCell(buf, c, r, i)
            solid = true
        case Mat.rock:
            out = rockCell(buf, c, r, i)
            out.1 *= Jungle.shade(lit, buf.par[i])
            solid = true
        case Mat.foliage:
            let p = buf.par[i]
            let l = clamp01(buf.lum[i])
            out = (strokeGlyph(p.x, p.y), grade(rgb(112, 132, 84) * (0.25 + 0.5 * l)))
            solid = true
        default:
            break
        }
        buf.glyph[i] = out.0
        buf.color[i] = out.1
        return solid && out.0 != 0
    }
}
