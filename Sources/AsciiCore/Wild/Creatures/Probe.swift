// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// A test animal: an oval body that wanders about the ground between places it picks, and stays on the ground.
final class Probe: Creature {
    static let species = Species(
        key: "probe", name: "probe", names: "probes",
        about: "The probe: an oval body that wanders about on the ground.",
        realms: [.ground], home: [.test], size: 0.36, most: 9, parts: 1, heft: 1,
        knobs: [Species.Knob(key: "speed", title: "Speed",
                             about: "How fast it wanders next to the usual: -0.5 slow, 1 fast.",
                             kind: .amount(-0.5...1))])

    var pos: V3
    private(set) var vel = V3.zero
    private(set) var facing = V3(1, 0, 0)
    var size: Float
    var radius: Float { 0.35 * size }
    var reach: Float { 0.15 * size }
    private let id: Int
    private var dice: RNG
    private var goal: V3
    private var speed: Float = 1

    /// the hide, light to heavy: a short ramp with a blank at its dark end
    private static let ramp = Ramp(" .:-=+*#%@")
    private static let pale = rgb(224, 206, 150)
    private static let dark = rgb(120, 104, 70)

    init(_ birth: Birth) {
        var dice = birth.dice
        let room = birth.world.room
        id = birth.id
        size = birth.size
        let p = room.somewhereOnGround(&dice)
        let g = room.ground(p.x, p.z)
        pos = V3(p.x, (g.isFinite ? g : 0) + 0.35 * birth.size, p.z)
        goal = room.somewhereOnGround(&dice)
        self.dice = dice
    }

    func set(_ knob: String, to value: Float) {
        if knob == "speed" { speed = value.isFinite ? max(value, 0.05) : 1 }
    }

    func step(dt: Float, world: World) {
        let room = world.room
        let s = size.isFinite && size > 0 ? size : 0.36
        let rad = 0.35 * s
        let rch = 0.15 * s
        // stay on the ground
        let groundY = room.ground(pos.x, pos.z)
        let y = (groundY.isFinite ? groundY : 0) + rad
        if pos.y != y || !pos.x.isFinite || !pos.z.isFinite { pos.y = y }
        // a new place to go when this one is reached
        let dx = goal.x - pos.x, dz = goal.z - pos.z
        if !(dx.isFinite && dz.isFinite) || dx * dx + dz * dz < s * s {
            goal = room.somewhereOnGround(&dice)
        }
        var gx = goal.x - pos.x, gz = goal.z - pos.z
        if !(gx.isFinite && gz.isFinite) { gx = 0; gz = 0 }
        var want = norm(V3(gx, 0, gz), facing)
        // anything larger and near: it turns away
        if let o = world.nearest(to: pos, not: id), o.size > s, simd_length(o.pos - pos) < 2 * o.size {
            var away = pos - o.pos
            away.y = 0
            if away.x.isFinite && away.z.isFinite {
                want = norm(want + norm(away, V3(1, 0, 0)) * 2, want)
            }
        }
        let sp = 0.16 * (s / 0.36) * max(speed, 0.05)
        vel += (want * sp - vel) * min(dt * 1.5, 1)
        var next = pos + V3(vel.x, 0, vel.z) * dt
        let g = room.ground(next.x, next.z)
        next.y = (g.isFinite ? g : 0) + rad
        pos = room.fit(next, radius: rad + rch)
        if simd_length_squared(vel) > 1e-6 {
            let vdir = norm(V3(vel.x, 0, vel.z), facing)
            facing = norm(lerp(facing, vdir, min(dt * 2, 1)), facing)
        }
    }

    func pushOut(_ p: V3, margin: Float) -> V3? {
        let d = p - pos, l = simd_length(d), r = 0.4 * size + margin
        guard l < r, l > 1e-5, l.isFinite else { return nil }
        return pos + d * (r / l)
    }

    func draw(_ pen: Pen, world: World) {
        let cam = pen.cam
        let rings = 8, around = 12
        let s = size.isFinite && size > 0 ? size : 0.36
        let f = facing
        let up = norm(V3(0, 1, 0) - f * f.y, V3(0, 1, 0))
        let side = simd_cross(f, up)
        // An oval half a body long and 0.35 of it thick: the light comes from Shade, the shared recipe.
        func point(_ i: Int, _ j: Int) -> Vtx {
            let a = Float.pi * Float(i) / Float(rings), b = TAU * Float(j) / Float(around)
            let radial = up * cos(b) + side * sin(b)
            let at = pos + f * (0.5 * s * cos(a)) + radial * (0.35 * s * sin(a))
            let n = norm(f * (cos(a) / 0.5) + radial * (sin(a) / 0.35), f)
            let sp = cam.project(at)
            let lum = Shade.lum(normal: n, at: at, cam: cam, light: world.light)
            return Vtx(s: sp, lum: lum, p: V3(Float(j) / Float(around), 0, 0))
        }
        for i in 0..<rings {
            for j in 0..<around {
                let a = point(i, j), b = point(i + 1, j), c = point(i, j + 1), d = point(i + 1, j + 1)
                pen.surface(a, b, c, part: 0)
                pen.surface(c, b, d, part: 0)
            }
        }
    }

    func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        let l = patch.lum.isFinite ? clamp01(patch.lum) : 0
        let base = lerp(Probe.dark, Probe.pale, l)
        // the rim where the form turns away from the light; the rim between parts always shows
        if let g = Shade.rim(patch, lum: l) {
            return (g, Shade.color(base, lum: l, floor: 0.3, k: 0.6))
        }
        return (Probe.ramp.glyph(l), Shade.color(base, lum: l))
    }
}
