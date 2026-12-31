import Foundation
import simd
import AsciiCore

/// The tiger's legs in its turns and crouches, measured on the real asset: every frame as authored and as the engine
/// poses it. Each limit stands for a fault that was once in the shipped tiger: a front paw folded under in the turns,
/// hind legs that passed through each other, front paws set down in one another, a knee that sprang back on the way down, a sit on the hocks with the
/// knees near the ground, and legs that sank into it.
func runLegChecks() {
    let label = "tiger legs"
    var opts = SceneOptions()
    for type in Creatures.all { opts.species[type.species.key] = SpeciesOptions(on: type.species.key == "tiger", count: 1) }
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }),
          let tiger = WildScene(place: jungle, grid: smallGrid, seed: 1, options: opts)
              .troupe("tiger")?.animals.first as? ModelCreature,
          let sk = tiger.asset.skeleton else {
        expect(false, label, "no imported tiger in the jungle")
        return
    }
    checkTurnsEnd(jungle)
    let feet = ["leg.FL", "leg.FR", "leg.BL", "leg.BR"]
    let legs = feet.map { foot in (0..<4).compactMap { sk.index(of: "\(foot).\($0)") } }
    let skins = tiger.asset.meshes.filter { feet.contains($0.name) && !$0.isLines }
    // the turns that carry the body; the old two, in place, are no longer used
    let carried = ["45", "90", "135", "180"].flatMap { ["turn.L" + $0, "turn.R" + $0] }
    let turns = ["turn.L", "turn.R", "turn.L45", "turn.R45", "turn.L90", "turn.R90",
                 "turn.L135", "turn.R135", "turn.L180", "turn.R180"]
    let curves = ["walk.L", "walk.R"], holds = ["sit.idle", "lie.idle", "soak.idle"]
    let down = ["sit", "lie", "soak.in"], up = ["stand", "rise", "soak.out"]
    let clips = turns + curves + holds + down + up
    guard legs.allSatisfy({ $0.count == 4 }), skins.count == 4, clips.allSatisfy(tiger.hasClip) else {
        expect(false, label, "a leg joint, a leg mesh or one of the clips \(clips) is missing")
        return
    }

    func frames(_ name: String, engine: Bool) -> [Pose] {
        guard let clip = tiger.asset.clips[name] else { return [] }
        let n = Int((clip.duration * 60).rounded())
        guard engine else {
            return (0...n).map { Pose.sample(clip: clip, at: min(Float($0) / 60, clip.duration - 0.0001), rest: sk) }
        }
        tiger.play(["stand": "sit.idle", "rise": "lie.idle", "soak.out": "soak.idle"][name] ?? "idle", fade: 0)
        tiger.play(name, fade: 0)
        return (0...n).map { i in
            if i > 0 { tiger.advanceClips(1 / 60) }
            return tiger.currentPose()
        }
    }
    func at(_ m: simd_float4x4) -> V3 { V3(m.columns.3.x, m.columns.3.y, m.columns.3.z) }
    // how far joint b is turned against joint a since the rest pose, degrees
    let rest = Pose(rest: sk).worldMatrices(sk).map { simd_quatf($0) }
    func bend(_ w: [simd_float4x4], _ a: Int, _ b: Int) -> Float {
        let q = (simd_quatf(w[a]) * rest[a].inverse).inverse * (simd_quatf(w[b]) * rest[b].inverse)
        return 2 * acos(min(1, abs(q.real))) * 180 / .pi
    }
    // the smallest distance of the shins and hock bones of the two hind legs
    func gap(_ w: [simd_float4x4]) -> Float {
        var least = Float.greatestFiniteMagnitude
        func points(_ leg: [Int]) -> [V3] {
            (1...2).flatMap { i in (0...12).map { simd_mix(at(w[leg[i]]), at(w[leg[i + 1]]), V3(repeating: Float($0) / 12)) } }
        }
        let right = points(legs[3])
        for p in points(legs[2]) { for q in right { least = min(least, simd_distance_squared(p, q)) } }
        return least.squareRoot()
    }

    // the lower legs: which vertices of a leg's skin follow its paw and the bones next to it
    let low4 = skins.map { skin -> [Int] in
        guard let foot = feet.firstIndex(of: skin.name), let joints = skin.joints, let weights = skin.weights else { return [] }
        let bones = Set(legs[foot][(foot < 2 ? 2 : 1)...])
        return skin.positions.indices.filter { i in
            let w = weights[i], most = (0..<4).max { w[$0] < w[$1] } ?? 0
            return bones.contains(Int(joints[i][most]))
        }
    }
    // how many of the points are inside a closed skin: it goes all round those
    func inside(_ points: [V3], _ skin: [V3], _ indices: [UInt32]) -> Int {
        points.reduce(0) { count, p in
            var round: Float = 0
            for t in stride(from: 0, to: indices.count - 2, by: 3) {
                let a = skin[Int(indices[t])] - p, b = skin[Int(indices[t + 1])] - p, c = skin[Int(indices[t + 2])] - p
                let la = simd_length(a), lb = simd_length(b), lc = simd_length(c)
                round += atan2(simd_dot(a, simd_cross(b, c)),
                               la * lb * lc + simd_dot(a, b) * lc + simd_dot(b, c) * la + simd_dot(c, a) * lb)
            }
            return count + (abs(round) > .pi ? 1 : 0)
        }
    }
    // the worst value of each measure and where it was
    var wrist: (Float, String) = (0, "-"), apart: (Float, String) = (.greatestFiniteMagnitude, "-")
    var rebound: (Float, String) = (0, "-"), low: (Float, String) = (.greatestFiniteMagnitude, "-")
    var seat: [(knee: Float, hock: Float)] = []
    var sane = true
    var normals: [V3] = [], posed = [[V3]](repeating: [], count: 4), mixed: (Int, String) = (0, "-"), tested = 0
    for name in clips {
        for engine in [false, true] {
            let place = "\(name) \(engine ? "posed" : "authored")"
            var furthest: [Float?] = [nil, nil]
            for (i, pose) in frames(name, engine: engine).enumerated() {
                let w = pose.worldMatrices(sk)
                sane = sane && w.allSatisfy { finite(at($0)) }
                if turns.contains(name) {
                    for leg in legs[0...1] { let v = bend(w, leg[2], leg[3]); if v > wrist.0 { wrist = (v, place) } }
                }
                if turns.contains(name) || curves.contains(name) {
                    let v = gap(w)
                    if v < apart.0 { apart = (v, place) }
                }
                if down.contains(name) || up.contains(name) {
                    // the knee's height, counted along the clip's way: whatever it gives back is a rebound
                    for (side, leg) in legs[2...3].enumerated() {
                        let y = at(w[leg[1]]).y * (down.contains(name) ? -1 : 1), best = max(furthest[side] ?? y, y)
                        furthest[side] = best
                        if best - y > rebound.0 { rebound = (best - y, place) }
                    }
                }
                let m = Skinning.matrices(pose: pose, skeleton: sk)
                for (s, skin) in skins.enumerated() {
                    Skinning.apply(skin, matrices: m, positions: &posed[s], normals: &normals)
                    let v = posed[s].reduce(Float.greatestFiniteMagnitude) { min($0, $1.y) }
                    if v < low.0 { low = (v, place) }
                }
                // thirty times a second: the skin of one lower leg inside the other of its pair
                guard i % 2 == 0, carried.contains(name) else { continue }
                for (a, b) in [(0, 1), (1, 0), (2, 3), (3, 2)] {
                    guard let one = skins.firstIndex(where: { $0.name == feet[a] }),
                          let other = skins.firstIndex(where: { $0.name == feet[b] }) else { continue }
                    let there = low4[other].map { posed[other][$0] }
                    let lo = there.reduce(V3(repeating: .infinity), simd_min), hi = there.reduce(V3(repeating: -.infinity), simd_max)
                    let near = low4[one].map { posed[one][$0] }.filter { all($0 .>= lo) && all($0 .<= hi) }
                    tested += near.count
                    let n = inside(near, posed[other], skins[other].indices)
                    if n > mixed.0 { mixed = (n, place) }
                }
            }
            if name == "sit", let w = frames(name, engine: engine).last?.worldMatrices(sk) {
                for leg in legs[2...3] { seat.append((at(w[leg[1]]).y, at(w[leg[2]]).y)) }
            }
        }
    }
    let knees = seat.map(\.knee), hocks = seat.map(\.hock)
    var faults: [String] = []
    if !(wrist.0 < 80) { faults.append("a front paw folds too far in a turn") }
    if !(apart.0 >= 0.12) { faults.append("the hind legs touch") }
    if tested == 0 || mixed.0 > 2 { faults.append("a leg stands in the other one") }
    if !(rebound.0 <= 0.03) { faults.append("a knee springs back") }
    if knees.isEmpty || !knees.allSatisfy({ $0 >= 0.28 && $0 <= 0.5 }) || !hocks.allSatisfy({ $0 <= 0.1 }) { faults.append("a bad sit") }
    if !(low.0 >= -0.01) { faults.append("a leg sinks into the ground") }
    if !sane { faults.append("not a number") }
    expect(faults.isEmpty, label,
           (faults.isEmpty ? "" : faults.joined(separator: ", ") + ": ")
           + String(format: "front wrist bend in turns %.1f deg (%@; < 80), hind leg bones apart %.1f cm (%@; >= 12), %d points of a leg inside the other in a turn (%@; at most 2), knee goes back %.1f cm (%@; <= 3), at the end of sit knees %.1f to %.1f cm (28 to 50) and hocks %.1f cm (<= 10), lowest leg skin %.1f cm (%@; >= -1)",
                    wrist.0, wrist.1, apart.0 * 100, apart.1, mixed.0, mixed.1, rebound.0 * 100, rebound.1, (knees.min() ?? 0) * 100,
                    (knees.max() ?? 0) * 100, (hocks.max() ?? 0) * 100, low.0 * 100, low.1))
}

/// A turn on the spot carries the body along with it. A goal nearer than that must not lie behind the tiger again after
/// each turn, or it turns to and fro for ever, as it once did within 25 minutes in each of these seeds.
private func checkTurnsEnd(_ jungle: Habitat.Type) {
    var longest = 0, turns = 0
    for seed: UInt64 in [8, 19, 22, 24] {
        let scene = WildScene(place: jungle, grid: Grid(cols: 600, rows: 233, cellAspect: 10 / 6 as Float), seed: seed,
                              options: SceneOptions())
        scene.clock = Clock(hour: 9, day: 172)
        guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature else { continue }
        var row = 0, last = ""
        for _ in 0..<1500 * 60 {
            scene.advance(1 / 60)
            let clip = tiger.currentClip
            guard clip != last else { continue }
            if clip.hasPrefix("turn.") {
                turns += 1
                row += 1
                longest = max(longest, row)
            } else if clip != "idle" {
                row = 0
            }
            last = clip
        }
    }
    expect(turns > 0 && longest < 6, "tiger turns end",
           "4 seeds, 25 minutes each: \(turns) turns, at most \(longest) in a row without a step (< 6)")
}
