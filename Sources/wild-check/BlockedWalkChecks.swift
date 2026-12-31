import Foundation
import simd
import AsciiCore

/// Nothing walks on the spot. A walk that something holds must end within about a second, whatever clip carries it,
/// and what follows must not be a run of starts and turns against the same obstacle.
func runBlockedWalkChecks() {
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, "blocked walk", "no jungle place in Places.all")
        return
    }
    checkPassing(jungle)
    checkHeld(jungle, "tiger", clips: ["walk", "walk.start", "walk.L", "walk.R", "walk.stop", "walk.stop.half"])
    checkHeld(jungle, "langur", clips: ["walk"])
}

/// Counts the time a walk clip has played for a second with less than 3 cm covered. The last steps of a stop are
/// that slow by themselves, so `walk.stop` is left out.
private struct Treadmill {
    private var track: [V3] = []
    private(set) var now = 0, worst = 0, total = 0

    mutating func observe(_ a: ModelCreature) {
        guard a.currentClip.hasPrefix("walk"), !a.currentClip.hasPrefix("walk.stop") else {
            track.removeAll(keepingCapacity: true)
            now = 0
            return
        }
        track.append(V3(a.pos.x, 0, a.pos.z))
        guard track.count > 60 else { return }
        if simd_distance(track[track.count - 61], track[track.count - 1]) < 0.03 {
            now = max(now + 1, 60)
            total += 1
            worst = max(worst, now)
        } else {
            now = 0
        }
    }
}

/// Counts how often an animal begins to walk from about the same spot within 12 s.
private struct Restarts {
    private var begun: [(tick: Int, at: V3)] = []
    private var last = "", tick = 0
    private(set) var worst = 0

    mutating func observe(_ a: ModelCreature, start: String) {
        tick += 1
        defer { last = a.currentClip }
        guard a.currentClip == start, last != start else { return }
        begun.removeAll { tick - $0.tick > 12 * 60 }
        begun.append((tick, V3(a.pos.x, 0, a.pos.z)))
        worst = max(worst, begun.filter { simd_distance($0.at, V3(a.pos.x, 0, a.pos.z)) < 0.4 }.count)
    }
}

/// The real thing: the langur on the low sal branch by the right edge, where the bank lifts the tiger to it, and the
/// tiger between the langur and its trunk.
private func checkPassing(_ jungle: Habitat.Type) {
    let label = "walks past each other"
    var worst: Float = 0, walked: Float = 0
    var restarts = 0
    var text: [String] = []
    for (seed, hour, seconds) in [(18, 9, 220), (43, 9, 200), (24, 9, 320), (37, 9, 280), (5, 22, 600)] as [(UInt64, Float, Int)] {
        let scene = WildScene(place: jungle, grid: Grid(cols: 336, rows: 130, cellAspect: 10 / 6 as Float),
                              seed: seed, options: SceneOptions())
        scene.clock = Clock(hour: hour, day: 172)
        guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature,
              let langur = scene.troupe("langur")?.animals.first as? ModelCreature else {
            expect(false, label, "missing rig")
            return
        }
        var mill = Treadmill(), tigers = Restarts(), langurs = Restarts(), was = tiger.pos
        for _ in 0..<seconds * 60 {
            scene.advance(1 / 60)
            mill.observe(tiger)
            tigers.observe(tiger, start: "walk.start")
            langurs.observe(langur, start: "walk")
            walked += simd_distance(V3(was.x, 0, was.z), V3(tiger.pos.x, 0, tiger.pos.z))
            was = tiger.pos
        }
        worst = max(worst, Float(mill.worst) / 60)
        restarts = max(restarts, tigers.worst, langurs.worst)
        text.append(String(format: "seed %d %.1f s", Int(seed), Float(mill.total) / 60))
    }
    expect(worst <= 2 && restarts <= 3 && walked > 100, label,
           String(format: "tiger walking on the spot: %@; longest %.1f s (at most 2); %d starts from one spot in 12 s (3); %.0f m walked",
                  text.joined(separator: ", "), worst, restarts, walked))
}

/// Holds an animal where it is for some seconds at each walk, as another that does not give way holds it. It must
/// leave the walk clip within a second, and may try again a few times, not over and over.
private func checkHeld(_ jungle: Habitat.Type, _ key: String, clips: Set<String>) {
    let label = "\(key) held in its walk"
    let hold = 12 * 60
    var trials: [String: Int] = [:], slowest = 0, starts = 0, worst = 0
    var finite = true
    for seed: UInt64 in 1...30 {
        // three runs, and more only until each clip has had its turn: the curving strides are rare
        if seed > 3 && clips.allSatisfy({ trials[$0, default: 0] > 0 }) { break }
        var options = SceneOptions()
        for t in Creatures.all { options.species[t.species.key] = SpeciesOptions(on: t.species.key == key, count: 1) }
        let scene = WildScene(place: jungle, grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: seed, options: options)
        scene.clock = Clock(hour: 9, day: 172)
        guard let a = scene.troupe(key)?.animals.first as? ModelCreature else {
            expect(false, label, "missing rig")
            return
        }
        var left = 0, rest = 0, began = 0, reacted = false
        var last = "", mill = Treadmill()
        for _ in 0..<240 * 60 {
            let was = a.pos
            scene.advance(1 / 60)
            finite = finite && a.pos.x.isFinite && a.pos.y.isFinite && a.pos.z.isFinite && a.facing.x.isFinite
            let clip = a.currentClip
            rest = max(rest - 1, 0)
            if left == 0, rest == 0, clips.contains(clip), a.clipTime > 0.3, a.clipTime < 0.5,
               trials[clip, default: 0] < 4 {
                trials[clip, default: 0] += 1
                left = hold
                began = 0
                reacted = false
                mill = Treadmill()
            } else if left > 0, clip != last, clip == (key == "tiger" ? "walk.start" : "walk") {
                began += 1
                starts = max(starts, began)
            }
            last = clip
            guard left > 0 else { continue }
            a.shove(V3(was.x - a.pos.x, 0, was.z - a.pos.z))
            mill.observe(a)
            worst = max(worst, mill.worst)
            if !reacted {
                slowest = max(slowest, hold - left)
                reacted = !clip.hasPrefix("walk")
            }
            left -= 1
            if left == 0 { rest = 4 * 60 }
        }
    }
    let all = clips.allSatisfy { trials[$0, default: 0] > 0 }
    expect(finite && all && slowest <= 75 && worst <= 120 && starts <= 3, label,
           String(format: "%@; out of the walk in %.2f s at most (1.25), %.1f s on the spot (2), %d starts in %d s (3)",
                  clips.sorted().map { "\($0) \(trials[$0, default: 0])" }.joined(separator: ", "),
                  Float(slowest) / 60, Float(worst) / 60, starts, hold / 60))
}
