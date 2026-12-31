import Foundation
import simd
import AsciiCore

/// How the tiger goes about, over 25 minutes each in six seeds. Each limit stands for a fault it once had: nearly every
/// walk was a start and a stop with no step between them, it went up and down the same two places, it stood and lay
/// inside the front trunk, it soaked with its rump inside the bank, it lay down far up the slope behind the bed, where
/// the picture shows no ground under it, it glided on over planted paws when it stopped in its tracks, and every seed
/// opened with the same soak.
func runWalkChecks() {
    let label = "tiger goes about"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    var walks = 0, short = 0, stops = 0, back = 0, longest = 0, ticks = 0, inTrunk = 0, soaks = 0
    var rump: Float = 0, rests = 0, far = 0, glide: Float = 0
    let seeds: [(seed: UInt64, hour: Float)] = [(1, 9), (7, 22), (9, 22), (22, 14), (302, 12), (311, 14)]
    for (seed, hour) in seeds {
        let scene = WildScene(place: jungle, grid: Grid(cols: 336, rows: 130, cellAspect: 10 / 6 as Float), seed: seed,
                              options: SceneOptions())
        scene.clock = Clock(hour: hour, day: 172)
        let room = scene.room
        guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature, let skeleton = tiger.compiled.asset.skeleton,
              let body = tiger.compiled.asset.meshes.first(where: { $0.name == "body" }) else {
            expect(false, label, "missing tiger")
            return
        }
        let bed = (room.landmarks(.start(.ground)).first?.at.z ?? 0) - 1.6 * tiger.modelScale
        let trunks = room.landmarks(.trunk), water = room.landmarks(.water).first?.at.y ?? -.infinity
        var stood: [V3] = [], last = "", steps = 0, row = 0, soaking = 0
        var was = tiger.pos, glided: Float = 0
        var positions = [V3](), normals = [V3]()
        for i in 0..<1500 * 60 {
            scene.advance(1 / 60)
            let clip = tiger.currentClip
            // on its four paws, the walk faded out: the way it still makes
            glided = clip == "idle" && last == clip ? glided + (tiger.fade >= 1 ? simd_length(V3(tiger.pos.x - was.x, 0, tiger.pos.z - was.z)) : 0) : 0
            glide = max(glide, glided)
            was = tiger.pos
            if clip != last {
                if clip == "sit.idle" || clip == "lie.idle" {
                    rests += 1
                    if tiger.pos.z < bed { far += 1 }
                }
                if clip == "walk.start" { steps = 0 }
                if ["walk", "walk.L", "walk.R"].contains(clip) || clip == "walk.stop.half" { steps += 1 }
                if clip.hasPrefix("walk.stop") {
                    walks += 1
                    if steps == 0 { short += 1 }
                }
                if last.hasPrefix("walk.stop") {
                    // it came to a stand: is it back where it stood before the last time?
                    let p = V3(tiger.pos.x, 0, tiger.pos.z)
                    if stood.count > 1 && simd_distance(stood[stood.count - 2], p) < 0.25 {
                        back += 1
                        row += 1
                        longest = max(longest, row)
                    } else {
                        row = 0
                    }
                    stood.append(p)
                    stops += 1
                }
                last = clip
            }
            if i % 6 == 0 {
                // the line of its body, rump to chest, through the wood of a trunk
                ticks += 1
                let f = V3(tiger.facing.x, 0, tiger.facing.z) * tiger.modelScale, a = V3(tiger.pos.x, 0, tiger.pos.z) - f * 0.6
                if trunks.contains(where: { t in
                    let q = V3(t.a.x, 0, t.a.z) - a, d = f * 1.1
                    return simd_length(q - d * clamp01(simd_dot(q, d) / max(simd_length_squared(d), 1e-6))) < t.radius
                }) { inTrunk += 1 }
            }
            soaking = clip == "soak.idle" ? soaking + 1 : 0
            guard soaking == 60 else { continue }
            soaks += 1
            Skinning.apply(body, matrices: Skinning.matrices(pose: tiger.posedForDraw(), skeleton: skeleton),
                           positions: &positions, normals: &normals)
            let turn = simd_quatf(angle: atan2(tiger.facing.x, tiger.facing.z), axis: V3(0, 1, 0))
            let foot = V3(tiger.pos.x, tiger.pos.y - tiger.radius, tiger.pos.z)
            let dry = positions.filter { $0.z < -0.3 }.map { foot + turn.act($0 * tiger.modelScale) }.filter { $0.y > water }
            rump = max(rump, Float(dry.filter { room.ground($0.x, $0.z) > $0.y + 0.02 }.count) / Float(max(dry.count, 1)))
        }
    }
    let openings = countOpenings(jungle, seeds: 40)
    let shorts = 100 * Float(short) / Float(max(walks, 1)), backs = 100 * Float(back) / Float(max(stops, 1))
    let wood = 100 * Float(inTrunk) / Float(max(ticks, 1))
    var faults: [String] = []
    if walks == 0 || !(shorts < 70) { faults.append("it only starts and stops") }
    if !(backs < 12) || longest > 7 { faults.append("it goes up and down") }
    if !(wood < 0.3) { faults.append("it is inside a trunk") }
    if soaks == 0 || !(rump < 0.1) { faults.append("its rump is in the bank") }
    if rests == 0 || far > 1 { faults.append("it rests far up the slope") }
    if !(glide < 0.15) { faults.append("it glides as it stands") }
    if openings < 15 { faults.append("seeds open the same") }
    expect(faults.isEmpty, label,
           (faults.isEmpty ? "" : faults.joined(separator: ", ") + ": ")
           + String(format: "6 seeds, 25 minutes each: %.0f%% of %d walks with no step between start and stop (< 70), %.0f%% of %d stops back at the last but one (< 12), at most %d in a row (<= 7), %.2f%% of the time in a trunk (< 0.3), at most %.0f%% of its rump in the bank in %d soaks (< 10), %d of %d rests up the slope (at most 1), at most %.0f cm of way as it stands (< 15), %d different openings in 40 seeds (>= 15)",
                    shorts, walks, backs, stops, longest, wood, rump * 100, soaks, far, rests, glide * 100, openings))
}

/// How many different beginnings so many seeds have: the clips that carry the tiger or lay it down in its first minute.
private func countOpenings(_ jungle: Habitat.Type, seeds: UInt64) -> Int {
    var openings: Set<String> = []
    for seed in 1...seeds {
        let scene = WildScene(place: jungle, grid: Grid(cols: 336, rows: 130, cellAspect: 10 / 6 as Float), seed: 400 + seed,
                              options: SceneOptions())
        scene.clock = Clock(hour: 9, day: 172)
        guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature else { return 0 }
        var clips: [String] = [], last = ""
        for _ in 0..<60 * 60 where clips.count < 5 {
            scene.advance(1 / 60)
            let clip = tiger.currentClip
            if clip != last && clip != "idle" && clip != "walk" { clips.append(clip) }
            last = clip
        }
        openings.insert(clips.joined(separator: " "))
    }
    return openings.count
}
