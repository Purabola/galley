// Small world-space curves for the parts of the grove with a readable
// silhouette at 4 pt. The motion is evaluated at the curve, before projection.
import simd
import Foundation

struct JungleLeaves {
    private enum Kind { case cane, twig, blade, sal, reed }
    private struct Stem {
        let base, mid, tip: V3
        let tint: V3
        let kind: Kind
        let width: Float
        let phase: Float
        let flex: Float
        let steps: Int
    }
    private var stems: [Stem] = []
    private var rng = RNG(0xB4_7B00)
    private let lime = rgb(238, 190, 6)
    private let honey = rgb(254, 159, 32)
    private let copper = rgb(236, 99, 9)

    init(perches: [Landmark]) {
        // Segmented culms on the near bank, with a second, arching stem
        // behind them. The latter bends over the bird's actual perch.
        cane(V3(-2.57, 0, -1.75), V3(-2.59, 1.61, -1.81), V3(-2.24, 2.61, -1.92), 0.025, 0.88)
        cane(V3(-2.68, 0, -1.82), V3(-2.61, 1.41, -1.93), V3(-2.66, 2.74, -2.16), 0.024, 0.55)
        cane(V3(-2.63, 0.04, -2.12), V3(-2.47, 1.74, -2.17), V3(-1.95, 2.66, -2.14), 0.018, 0.72)
        spray(V3(-2.45, 1.80, -1.81), -0.24, 0.88, lime, 6)
        spray(V3(-2.30, 2.28, -1.89), 0.31, 1.20, lime, 8)
        spray(V3(-2.53, 1.12, -1.75), 0.16, 0.56, lime, 5)
        if let seat = perches.first(where: { $0.radius < 0.03 }) {
            let top = seat.at + V3(0,0,-0.025)
            add(V3(-3.23,0.45,-3.68), V3(-2.92,1.93,-3.64), top, .twig, lime, 0.016, 0)
            let end = top + V3(0.45, -0.08, 0.018)
            add(top, top + V3(0.25,0.07,0), end, .twig, lime, 0.008, 0)
            spray(end, 0.20, 1.15, lime, 6)
            spray(V3(-2.81,1.63,-3.66), -0.06, 0.94, lime, 7)
            spray(V3(-3.03,1.01,-3.68), 0.16, 0.65, lime * 0.79, 5)
        }

        // Air and darkness around the tiger's head. A few copper leaves
        // reach into that gap from the distant, hotter side of the canopy.
        branch(V3(-1.35,1.98,-1.75), V3(-1.22,2.05,-1.84), V3(-0.94,2.27,-1.99), 0.52)
        branch(V3(-0.98,1.85,-3.41), V3(-0.63,2.05,-3.47), V3(-0.39,2.42,-3.57), 0.89)
        branch(V3(-0.48,2.32,-3.52), V3(-0.26,2.61,-3.55), V3(0.15,2.53,-3.6), 0.83)
        branch(V3(0.85,2.42,-6.9), V3(0.70,2.94,-6.82), V3(0.23,2.88,-6.74), 0.43)
        branch(V3(0.97,1.83,-0.78), V3(0.86,1.71,-0.74), V3(0.62,1.76,-0.69), 0.80)
        branch(V3(0.94,1.82,-0.78), V3(0.87,1.88,-0.82), V3(0.82,2.02,-0.83), 0.73)
        // A drooping crown beyond the langur and the divided shoot at the elbow.
        spray(V3(1.31, 2.57, -3.32), -0.26, 1.14, lime * 0.95, 8)
        spray(V3(2.87, 2.55, -3.43), -0.22, 1.01, lime, 7)
        spray(V3(2.21, 1.92, -0.98), -0.105, 0.58, lime, 6)
        spray(V3(2.78, 1.47, -3.45), -0.19, 0.74, lime * 0.76, 6)
        spray(V3(2.16, 0.92, -0.69), -0.22, 0.68, lime, 6)

        // Serrated grass silhouettes at the heads of the roots and in
        // cracks along the waterline, away from the tiger's stepping line.
        tuft(V3(-2.07,0.16,0.21), 0.26, 10)
        tuft(V3(-1.88,0.08,0.27), 0.17, 6)
        tuft(V3(-1.52,0.02,0.00), 0.34, 9)
        tuft(V3(-1.84,-0.03,0.61), 0.13, 6)
        tuft(V3(-0.74,-0.01,-0.93), 0.20, 6)
        tuft(V3(0.55,0.01,-0.68), 0.24, 8)
        tuft(V3(0.77,0.04,-0.11), 0.19, 7)
        tuft(V3(1.71,0.335,0.04), 0.37, 13)
        tuft(V3(1.92,0.31,-0.03), 0.19, 6)
        tuft(V3(1.30,0.16,0.04), 0.12, 5)
        // The small, windward leaves just below the bird's perch.
        spray(V3(-2.77,1.63,-3.64), 0.115, 0.69, lime, 4)
        spray(V3(-2.23,2.32,-1.98), -0.22, 0.77, lime, 5)
    }

    private mutating func add(_ a: V3, _ b: V3, _ c: V3, _ kind: Kind, _ color: V3,
                              _ radius: Float, _ flex: Float) {
        let length = simd_distance(a,b) + simd_distance(b,c)
        let n = min(24, max(5, Int(length * 21)))
        stems.append(Stem(base: a, mid: b, tip: c, tint: color, kind: kind, width: radius,
                          phase: rng.range(0, TAU), flex: flex, steps: n))
    }

    private mutating func cane(_ a: V3, _ b: V3, _ c: V3, _ radius: Float, _ light: Float) {
        add(a,b,c,.cane, lime * light, radius, 0.038)
    }

    private mutating func branch(_ a: V3, _ b: V3, _ c: V3, _ light: Float) {
        add(a,b,c,.twig,honey * light,0.014,0.007)
        let sign: Float = c.x < a.x ? -1 : 1
        for j in 1...4 {
            let u = Float(j) * 0.24
            let origin = lerp(lerp(a,b,u), lerp(b,c,u), u)
            let reach = rng.range(0.05,0.20) * sign
            let rise = rng.range(-0.05,0.14)
            let joint = origin + V3(reach, rise, rng.range(-0.06,0.06))
            add(origin, origin + V3(reach * 0.45,rise + 0.045,0), joint, .twig, copper * light, 0.005, 0.009)
            for k in 0..<4 {
                let v = Float(k) / 3
                let start = lerp(origin,joint,0.35 + 0.65 * v)
                let tip = start + V3(sign * (v - 0.47) * 0.27, rng.range(-0.115,-0.027), rng.range(-0.10,0.10))
                let mid = lerp(start,tip,0.62) + V3(0,0.045,0)
                let tint = lerp(copper,honey,rng.range(0,0.45)) * (light * rng.range(0.63,1.08))
                add(start,mid,tip,.sal,tint,0.013,rng.range(0.013,0.032))
            }
        }
    }

    private mutating func spray(_ a: V3, _ reach: Float, _ size: Float, _ color: V3, _ n: Int) {
        let b = a + V3(0.52 * reach, 0.093 * size, -0.022)
        let c = a + V3(reach, 0.024 * size, 0.004)
        add(a,b,c,.twig,color * 0.92,0.006,0.008)
        for j in 0..<n {
            let u = Float(j) / Float(n-1)
            let start = lerp(lerp(a,b,u), lerp(b,c,u), u)
            let side = (reach < 0 ? -1 : 1) * (u - 0.35) * 1.7 + rng.range(-0.14,0.14)
            let span = size * (0.30 + rng.range(-0.075,0.12))
            let tip = start + V3(side * span, -span * (1 - 0.5 * abs(side)), rng.range(-0.18,0.18))
            let mid = start + V3(0.71 * side * span, span * rng.range(-0.12,0.21), 0.02)
            let tint = color * rng.range(0.68,1.05)
            add(start,mid,tip,.blade,tint,rng.range(0.008,0.015),span * rng.range(0.15,0.26))
        }
    }

    private mutating func tuft(_ at: V3, _ height: Float, _ count: Int) {
        for j in 0..<count {
            let u = 2 * Float(j) / Float(count-1) - 1
            let h = height * rng.range(0.7,1.22)
            let base = at + V3(u * 0.031,0,rng.range(-0.04,0.04))
            let mid = base + V3(0.29 * u,1.05 - 0.16 * abs(u),0) * h
            let tip = base + V3(u * 0.81,0.99 - 0.84 * abs(u),rng.range(-0.48,0.48)) * h
            let color = lerp(copper,honey,rng.uni()) * rng.range(0.61,1.04)
            add(base,mid,tip,.reed,color,0.005,h * 0.16)
        }
    }

    func draw(_ buf: CellBuffer, camera: Camera, time: Float, tint: V3, moonlight: Float) {
        for stem in stems {
            let wave = time * 1.47 - stem.base.x * 1.27 + 0.53 * stem.base.z
            let gust = 0.66 + 0.31 * sin(wave * 0.47) + 0.11 * cos(time * 0.94)
            let sway = 0.55 * sin(wave) + 0.48 * sin(wave * 1.78 + 0.4)
            let flutter = sin(stem.phase + time * 4.7) * gust
            let wind = V3((sway + 0.34 * flutter) * gust, 0.38 * flutter, 0.28 * sway)
            // The root stays planted. The gust reaches the middle before the loose tip.
            let lead = sin(wave + 0.62) * gust
            let mid = stem.mid + (wind + V3(lead,0.35 * lead,0)) * (0.30 * stem.flex)
            let tip = stem.tip + wind * stem.flex
            guard simd_dot(stem.base - camera.pos, camera.fwd) > 0.2,
                  simd_dot(tip - camera.pos, camera.fwd) > 0.2 else { continue }
            let color = stem.tint * tint
            let leafLight = stem.kind == .sal ? V3(0.29,0.72,1.64) : V3(0.18,1.11,1.32)
            let moon = simd_dot(color,V3(0.3,0.59,0.11)) * leafLight
            let tone = lerp(color, moon, moonlight)
            let flash = 1.12 + 0.17 * flutter + 0.16 * sin(wave * 0.72 + stem.phase)
            var last = camera.project(stem.base)
            for k in 1...stem.steps {
                let u = Float(k) / Float(stem.steps)
                let p = lerp(lerp(stem.base,mid,u), lerp(mid,tip,u), u)
                let next = camera.project(p)
                let dx = next.x - last.x, dy = next.y - last.y
                let normal = norm(V3(-dy * camera.aspect, dx / camera.aspect, 0), V3(1,0,0))
                let shape: Float
                let light: Float
                switch stem.kind {
                case .cane:
                    shape = 1 - 0.44 * u
                    light = 0.76 + 0.12 * sin(17 * u + stem.phase)
                case .twig:
                    shape = 1 - 0.75 * u
                    light = 0.87
                case .reed:
                    shape = 1 - u
                    light = 0.83 + 0.45 * u
                case .blade, .sal:
                    shape = 4 * u * (1 - u)
                    light = 0.94 + 0.27 * sin(4 * u + stem.phase)
                }
                let w = stem.width * shape * camera.focal * camera.aspect / next.z
                let ink = tone * (flash * light)
                if stem.kind == .cane && k % 4 == 2 {
                    let ring = V3(w + 0.65,0.45,0)
                    let node = next - V3(0,0,0.012)
                    buf.stroke(node-ring,node+ring,ink * 1.54,glyph:ch("="))
                }
                let glyph = strokeGlyph(dx,dy)
                let solid = w > 0.64
                let core: UInt8 = solid ? (k % 3 == 0 ? ch("x") : ch("#")) : glyph
                buf.stroke(last,next,ink,glyph:core)
                if solid {
                    let n = min(6, Int(w + 0.42))
                    for f in 1...n {
                        let off = normal * Float(f)
                        let edge = f == n ? glyph : k % 3 == f ? ch("x") : ch(":")
                        buf.stroke(last+off,next+off,ink * 0.45,glyph:edge)
                        buf.stroke(last-off,next-off,ink * 1.12,glyph:edge)
                    }
                }
                last = next
            }
        }
    }
}
