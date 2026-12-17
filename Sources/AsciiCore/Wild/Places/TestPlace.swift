// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The engine's own ground: a gently rolling meadow under a dark blue-black sky, with two plain trunks, a branch on
/// each, and a shallow pool. Not offered in menus; for tests, probes and tools. Its `StagePlace` subclass is the same
/// ground close up in a small patch, for looking at one animal.
class TestPlace: Habitat, SceneryCaching {
    class var place: Place {
        Place(key: "test", title: "Test place",
              about: "The engine's own ground: a gently rolling meadow with two trunks and a pool.", listed: false)
    }
    class var sceneKind: SceneKind { .test }

    let grid: Grid
    let seed: UInt64
    let terrain: Terrain
    let backdrop: Backdrop
    var cam = Camera()
    var firstEye = Camera()
    var flight = Flight()
    let light: V3 = lightDir
    var kind: SceneKind { Self.sceneKind }
    var glowStrength: Float { 0.34 }

    private let eye: V3
    private let hw0: Float
    private let top: Float
    private let sink: Float
    private let marks: [Landmark]
    private let trunkGeo: [(a: V3, b: V3, radius: Float)]
    private let perchGeo: [(a: V3, b: V3, radius: Float)]
    private let poolAt: V3
    private let poolAcross: SIMD2<Float>
    private var clock = Clock()

    static let terrainOid: UInt16 = 1
    static let waterOid: UInt16 = 2
    static let trunkOid: UInt16 = 10
    static let perchOid: UInt16 = 20

    required init(grid: Grid, seed: UInt64) {
        self.grid = grid
        self.seed = seed
        let stage = Self.sceneKind == .stage
        let aspect = grid.aspect
        let visH: Float = stage ? 1.2 : 2.4
        let visW = visH * aspect
        let eyeY: Float = stage ? 0.42 : 0.55
        let horizon: Float = stage ? 0.30 : 0.36
        var c = Camera()
        c.aspect = grid.cellAspect
        c.pos = V3(0, eyeY, stage ? 2.3 : 5.6)
        c.focal = Float(grid.rows) * c.pos.z / visH
        c.cx = Float(grid.cols) / 2
        c.cy = Float(grid.rows) * horizon
        cam = c
        eye = c.pos
        hw0 = min(visW * 0.5, 4.0)
        top = eyeY + horizon * visH

        let ox = Float(seed % 977) * 0.37, oz = Float(seed % 613) * 0.41
        let shape: (Float, Float) -> Float = { x, z in
            let a = vnoise(x * 0.35 + ox, z * 0.30 + oz) - 0.5
            let b = vnoise(x * 1.1 + oz, z * 0.9 + ox) - 0.5
            return 0.16 * a + 0.06 * b
        }
        let halfX = max(6.0, visW * 3.2)
        let zRange: ClosedRange<Float> = stage ? (-9.0...1.7) : (-30.0...4.2)
        let terr = Terrain(height: shape, xRange: (-halfX)...halfX, zRange: zRange, step: stage ? 0.18 : 0.35)
        terrain = terr

        let sc: Float = stage ? 0.62 : 1
        let spots: [(x: Float, z: Float, r: Float, h: Float)] = [
            (-1.35 * sc, -1.15, 0.115, 3.2),
            (1.55 * sc, -2.05, 0.09, 2.7),
        ]
        var trunks: [(a: V3, b: V3, radius: Float)] = []
        var perches: [(a: V3, b: V3, radius: Float)] = []
        var lm: [Landmark] = []
        for (k, t) in spots.enumerated() {
            let by = terr.height(t.x, t.z)
            let height = t.h * (stage ? 0.55 : 1)
            let base = V3(t.x, by - 0.05, t.z)
            let tip = V3(t.x, by + height, t.z)
            trunks.append((base, tip, t.r))
            lm.append(Landmark(.trunk, at: (base + tip) / 2, across: SIMD2(t.r, t.r), high: height, a: base, b: tip, radius: t.r))
            let side: Float = k == 0 ? 1 : -1
            let y = by + height * 0.5
            let a = V3(t.x, y, t.z)
            let b = V3(t.x + side * 0.65 * sc, y + 0.12 * sc, t.z + 0.18 * sc)
            let pr: Float = 0.028 * (stage ? 0.7 : 1)
            perches.append((a, b, pr))
            lm.append(Landmark(.perch, at: (a + b) / 2, high: 0, a: a, b: b, radius: pr))
        }
        trunkGeo = trunks
        perchGeo = perches

        let pcx: Float = stage ? 0.55 : 0.6
        let pcz: Float = stage ? 0.1 : -2.4
        let phx: Float = stage ? 0.55 : 0.95
        let phz: Float = stage ? 0.28 : 0.42
        poolAt = V3(pcx, terr.height(pcx, pcz) + 0.02, pcz)
        poolAcross = SIMD2(phx, phz)
        lm.append(Landmark(.water, at: poolAt, across: poolAcross))

        let gx: Float = stage ? 0 : -0.2
        let gz: Float = stage ? 0.35 : 0.9
        lm.append(Landmark(.start(.ground), at: V3(gx, terr.height(gx, gz), gz)))
        let perchMid = perches.first.map { ($0.a + $0.b) / 2 } ?? V3(0, 1, 0)
        lm.append(Landmark(.start(.trees), at: perchMid))
        let ax: Float = stage ? -0.35 : -0.7
        lm.append(Landmark(.start(.air), at: V3(ax, terr.height(ax, 0.2) + (stage ? 0.9 : 1.35), 0.2)))
        marks = lm

        // how far the flight may take the eye down, without it going into the ground in front
        var ahead = -Float.greatestFiniteMagnitude
        let near = max(eye.z - 0.4, zRange.upperBound)
        var z = eye.z - 3.2
        while z <= near {
            var x = -hw0
            while x <= hw0 {
                ahead = max(ahead, terr.height(x, z))
                x += 0.15
            }
            z += 0.12
        }
        sink = clampf(eye.y - 0.03 - ahead - 0.06, 0, 0.1)

        backdrop = Backdrop(top: Ink(0x0C1424), bottom: Ink(0x05070E), vignette: 0.45)
        look(0)
        firstEye = cam
    }

    lazy var room: Room = {
        let ey = eye.y
        let hw = hw0
        let topY = top
        let stage = Self.sceneKind == .stage
        let terr = terrain
        return Room(depth: (stage ? -2.6 : -13.0)...(stage ? 1.1 : 3.2), eye: eye,
                    ground: { x, z in terr.height(x, z) },
                    halfWidthAt: { z in hw * max(ey - z, 1) / max(ey, 0.05) },
                    ceilingAt: { z in ey + (topY - ey) * max(ey - z, 1) / max(ey, 0.05) },
                    landmarks: marks)
    }()

    func setClock(_ clock: Clock) { self.clock = clock }

    func step(dt: Float, t: Float) {}

    func look(_ t: Float) {
        let tt = t.isFinite ? t : 0
        let stage = Self.sceneKind == .stage
        let swayX: Float = stage ? 0 : 0.16 * sin(tt * 0.045)
        let swayY: Float = 0.016 * sin(tt * 0.037)
        var p = V3(eye.x + swayX, eye.y + swayY, eye.z)
        let perUnit = cam.focal * cam.aspect / max(eye.z, 0.1)
        p += flight.offset(tt, perUnit: perUnit, down: sink, up: 0.22)
        let floor = terrain.height(p.x, p.z) + 0.12
        if !(p.y >= floor) { p.y = floor }
        cam.pos = p
    }

    func draw(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        drawStatic(buf)
        drawDynamic(buf, t: t, cast: cast)
    }

    /// Everything of the test place is still scenery: the terrain, the pool and the trunks and perches.
    func drawStatic(_ buf: CellBuffer) {
        terrain.draw(buf, cam: cam, mat: Mat.ground, oid: TestPlace.terrainOid)
        drawPool(buf)
        for (k, g) in trunkGeo.enumerated() {
            drawCylinder(buf, g.a, g.b, g.radius, mat: Mat.trunk, oid: TestPlace.trunkOid + UInt16(k), sides: 12)
        }
        for (k, g) in perchGeo.enumerated() {
            drawCylinder(buf, g.a, g.b, g.radius, mat: Mat.trunk, oid: TestPlace.perchOid + UInt16(k), sides: 8)
        }
    }

    /// Only the animals move in the test place.
    func drawDynamic(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        cast(buf, cam)
    }

    /// How bright the ground stays where a shadow falls on it: 0.25 in full shadow, 1 in full light.
    @inline(__always) private static func shade(_ lit: ShadowMap, _ p: V3) -> Float {
        let shadowed: Float = 0.25
        return shadowed + (1 - shadowed) * lit.reaches(p)
    }

    private func drawPool(_ buf: CellBuffer) {
        let centre = poolAt
        let hx = poolAcross.x, hz = poolAcross.y
        guard hx > 0, hz > 0 else { return }
        let l: Float = 0.30 + 0.70 * max(0, lightDir.y)
        func vtx(_ x: Float, _ z: Float) -> Vtx {
            let p = V3(x, centre.y, z)
            return Vtx(s: cam.project(p), lum: l, p: p)
        }
        let c = vtx(centre.x, centre.z)
        let seg = 20
        var prev = vtx(centre.x + hx, centre.z)
        for k in 1...seg {
            let a = TAU * Float(k) / Float(seg)
            let cur = vtx(centre.x + hx * cos(a), centre.z + hz * sin(a))
            buf.tri(c, prev, cur, mat: Mat.water, oid: TestPlace.waterOid)
            prev = cur
        }
    }

    private func drawCylinder(_ buf: CellBuffer, _ a: V3, _ b: V3, _ radius: Float, mat: UInt8, oid: UInt16, sides: Int) {
        let axis = b - a
        let len2 = simd_length_squared(axis)
        guard len2 > 1e-9, radius > 0, sides >= 3 else { return }
        let dir = axis / len2.squareRoot()
        let tmp = abs(dir.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
        let u = norm(simd_cross(dir, tmp))
        let v = simd_cross(dir, u)
        var ringA: [Vtx] = [], ringB: [Vtx] = []
        ringA.reserveCapacity(sides)
        ringB.reserveCapacity(sides)
        for k in 0..<sides {
            let ang = TAU * Float(k) / Float(sides)
            let n = u * cos(ang) + v * sin(ang)
            let pa = a + n * radius, pb = b + n * radius
            let lum = 0.22 + 0.78 * max(0, simd_dot(n, lightDir))
            let sa = cam.project(pa), sb = cam.project(pb)
            let fa = cam.fog(sa.z), fb = cam.fog(sb.z)
            let par = V3(Float(k) / Float(sides), 0, 0)
            ringA.append(Vtx(s: sa, lum: lum * (0.45 + 0.55 * fa), p: par))
            ringB.append(Vtx(s: sb, lum: lum * (0.45 + 0.55 * fb), p: par))
        }
        for k in 0..<sides {
            let k2 = (k + 1) % sides
            buf.tri(ringA[k], ringA[k2], ringB[k], mat: mat, oid: oid)
            buf.tri(ringA[k2], ringB[k2], ringB[k], mat: mat, oid: oid)
        }
    }

    func resolve(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let cols = buf.cols
        let i = r * cols + c
        let m = buf.mat[i]
        switch m {
        case Mat.empty:
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false

        case Mat.ground:
            let p = buf.par[i], d = buf.depth[i]
            let sl = terrain.slope(p.x, p.z)
            let at = cam.depth(c, r, ground: p, slope: sl, drawn: d, step: terrain.depthStep(d))
            let laidCol = cam.laid(c, r, depth: at, by: firstEye).c
            var grain = laidCol & 1 == 0
            if grain && c > 0 && buf.mat[i - 1] == Mat.ground {
                let pl = buf.par[i - 1], dl = buf.depth[i - 1]
                let sll = terrain.slope(pl.x, pl.z)
                let atl = cam.depth(c - 1, r, ground: pl, slope: sll, drawn: dl, step: terrain.depthStep(dl))
                if cam.laid(c - 1, r, depth: atl, by: firstEye).c & 1 == 0 { grain = false }
            }
            guard grain else {
                buf.glyph[i] = 0
                buf.color[i] = .zero
                return false
            }
            let raw = buf.lum[i]
            let l = raw.isFinite ? clamp01(raw) : 0
            let n = vnoise(p.x * 0.9 + 3.1 + t * 0.03, p.z * 0.9 + 7.7)
            let f = cam.fog(d)
            let g: UInt8 = n > 0.5 ? ch(":") : ch(".")
            let shade = TestPlace.shade(lit, p)
            let col = rgb(120, 130, 90) * (l * f * shade)
            buf.glyph[i] = g
            buf.color[i] = col
            return false

        case Mat.water:
            let p = buf.par[i], d = buf.depth[i]
            let raw = buf.lum[i]
            let l = raw.isFinite ? clamp01(raw) : 0
            let f = cam.fog(d)
            let w = vnoise(p.x * 3.1 + t * 0.18, p.z * 3.1 - t * 0.12)
            let rip = sin((p.x * 1.4 + p.z * 0.9) * 7.0 + t * 1.8 + w * 2.2)
            let g: UInt8 = rip > 0.1 ? ch("~") : ch("-")
            let shade = TestPlace.shade(lit, p)
            let col = rgb(86, 130, 164) * ((0.5 + 0.35 * w) * (0.6 + 0.4 * l) * f * shade)
            buf.glyph[i] = g
            buf.color[i] = col
            return true

        case Mat.trunk:
            let raw = buf.lum[i]
            let l = raw.isFinite ? clamp01(raw) : 0
            let f = cam.fog(buf.depth[i])
            let e = buf.rim(c, r)
            let grey = rgb(150, 148, 142)
            let g: UInt8
            if e.edge {
                g = rimGlyph(e.gx, e.gy, round: true)
            } else {
                let k = min(Int(l * Float(shellRamp.count)), shellRamp.count - 1)
                g = shellRamp[k]
            }
            buf.glyph[i] = g
            buf.color[i] = grey * ((0.4 + 0.6 * l) * f)
            return true

        default:
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
    }
}

/// The same ground in a small patch close up, for looking at one animal.
final class StagePlace: TestPlace {
    override class var place: Place {
        Place(key: "stage", title: "Stage", about: "One animal alone, close up on a small patch of ground.", listed: false)
    }
    override class var sceneKind: SceneKind { .stage }
}
