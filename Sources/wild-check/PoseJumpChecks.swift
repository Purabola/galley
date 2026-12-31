import Foundation
import simd
import AsciiCore

/// A hero's rig with no scene around it, for clip switches at chosen moments.
private final class SwitchProbe: ModelCreature {
    private static let probeSpecies = Species(
        key: "switchprobe", name: "switch probe", names: "switch probes", title: "Switch Probe",
        about: "A probe for clip switches.", realms: [.ground], home: [], size: 1.0, most: 1, parts: 16, heft: 1)
    override class var species: Species { probeSpecies }
    required init(_ birth: Birth) { super.init(birth) }
    override init(compiled model: CompiledModel) { super.init(compiled: model) }
}

/// Every joint of the clips' pose, carried by the body, in the rig's metres. The aim of the head is left out.
private func bodyJoints(_ c: ModelCreature, _ sk: ModelSkeleton) -> [V3] {
    let turn = simd_quatf(angle: atan2(c.facing.x, c.facing.z), axis: V3(0, 1, 0))
        * simd_quatf(angle: -c.bodyPitch, axis: V3(1, 0, 0))
    let origin = (c.pos - V3(0, c.radius, 0)) / c.modelScale
    return c.currentPose().worldMatrices(sk).map { turn.act(Pose.point($0, .zero)) + origin }
}

/// No joint may jump: not when a clip switch interrupts a cross-fade, not at a take-off or a landing, and not when the
/// animals push each other apart.
func runPoseJumpChecks() {
    checkInterruptedFades()
    checkTurnsCutIn()
    checkJointJerks()
    checkPushes()
    checkBirdPush()
}

/// A new fade starts from the mix that is on screen, however many unfinished fades it is made of.
private func checkInterruptedFades() {
    var worst: Float = 0, most: Float = 0
    var at = "", switches = 0
    for key in ["tiger", "langur", "flycatcher"] {
        let model = ModelCreature.compiledModel(key)
        guard let sk = model.asset.skeleton, !model.isPlaceholder else {
            expect(false, "pose at a clip switch", "missing \(key) rig")
            return
        }
        // root motion moves the body too, which the checks of its own cover
        let names = model.asset.clips.values.filter { !$0.rootMotion }.map(\.name).sorted()
        for (i, first) in names.enumerated() {
            for ticks in [1, 4, 9] {
                let c = SwitchProbe(compiled: model)
                c.play(first, fade: 0)
                for _ in 0..<40 { c.advanceClips(1 / 60) }
                // three switches in a row, each before the last fade is over
                for j in 1...3 {
                    let old = c.currentPose().worldMatrices(sk)
                    c.play(names[(i + j) % names.count], fade: 0.3)
                    let new = c.currentPose().worldMatrices(sk)
                    switches += 1
                    for (a, b) in zip(old, new) {
                        let d = simd_distance(Pose.point(a, .zero), Pose.point(b, .zero))
                        if !(d <= worst) { worst = d.isFinite ? d : .infinity; at = "\(key) \(first)+\(j)" }
                    }
                    for _ in 0..<ticks { c.advanceClips(1 / 60) }
                    most = max(most, c.fade)
                }
                for _ in 0..<30 { c.advanceClips(1 / 60) }
                if c.fade != 1 || c.previousClip != "" { worst = .infinity; at = "\(key) \(first) never settles" }
            }
        }
    }
    expect(switches > 200 && most < 1 && worst < 0.0005, "pose at a clip switch",
           String(format: "%d switches, most of them inside a fade: largest joint step %.2f mm (%@)",
                  switches, worst * 1000, at))
}

/// A tiger that turns on the spot in the middle of a sniff, or as it comes up from one, brings its head, ears and tail
/// along from where they were, and its paws stand where the turn alone would have them: they are not dragged round.
private func checkTurnsCutIn() {
    let label = "turns cut in"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    var options = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        options.species[k] = k == "tiger" ? SpeciesOptions(on: true, count: 1, spread: 0) : SpeciesOptions(on: false)
    }
    let scene = WildScene(place: jungle, grid: Grid(cols: 80, rows: 30, cellAspect: 2), seed: 3, options: options)
    for _ in 0..<12 { scene.advance(1 / 60) }
    guard let c = scene.troupe("tiger")?.animals.first as? ModelCreature, let sk = c.compiled.asset.skeleton else {
        expect(false, label, "missing tiger")
        return
    }
    let paws = ModelCreature.pawJointNames(in: sk).compactMap { sk.index(of: $0) }
    var step: Float = 0, drag: Float = 0
    var at = "", cuts = 0
    for turn in ["turn.L45", "turn.R90", "turn.L135", "turn.L180"] {
        for ticks in stride(from: 12, through: 144, by: 12) {
            for rising in [0, 3, 8] {
                c.play("idle", fade: 0)
                c.play("sniff", fade: 0)
                for _ in 0..<ticks { c.advanceClips(1 / 60) }
                if rising > 0 { c.play("idle", fade: 0.3) }
                for _ in 0..<rising { c.advanceClips(1 / 60) }
                let old = c.currentPose().worldMatrices(sk)
                c.advanceClips(1 / 60)
                let shown = c.currentPose().worldMatrices(sk)
                let alone = SwitchProbe(compiled: c.compiled)
                alone.play(turn, fade: 0)
                c.play(turn, fade: 0)
                cuts += 1
                for tick in 0..<30 {
                    c.advanceClips(1 / 60)
                    alone.advanceClips(1 / 60)
                    let now = c.currentPose().worldMatrices(sk), set = alone.currentPose().worldMatrices(sk)
                    // what a joint moves past the way it was going
                    if tick == 0 {
                        for j in now.indices {
                            let went = Pose.point(shown[j], .zero) * 2 - Pose.point(old[j], .zero)
                            let d = simd_distance(Pose.point(now[j], .zero), went)
                            if !(d <= step) { step = d.isFinite ? d : .infinity; at = "\(sk.names[j]) into \(turn)" }
                        }
                    }
                    for j in paws {
                        let d = simd_distance(Pose.point(now[j], .zero), Pose.point(set[j], .zero))
                        if !(d <= drag) { drag = d.isFinite ? d : .infinity }
                    }
                }
            }
        }
    }
    expect(cuts == 144 && paws.count == 4 && step < 0.015 && drag < 0.005, label,
           String(format: "%d turns out of a sniff: largest joint step %.1f mm (%@, must be under 15), "
                  + "paws off the turn's own by %.1f mm at most (must be under 5)", cuts, step * 1000, at, drag * 1000))
}

/// Ten minutes of the Jungle. The change of a joint's velocity on one tick, in rig metres a second.
private func checkJointJerks() {
    let label = "joint jerks"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    let scene = WildScene(place: jungle, grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: 17,
                          options: SceneOptions())
    scene.clock = Clock(hour: 14, day: 172)
    var worst: [String: (jerk: Float, at: String)] = [:]
    var seen = Set<String>()
    let cast: [(String, ModelCreature, ModelSkeleton)] = ["tiger", "langur", "flycatcher"].flatMap { key in
        (scene.troupe(key)?.animals ?? []).compactMap { a in
            guard let c = a as? ModelCreature, let sk = c.compiled.asset.skeleton else { return nil }
            return (key, c, sk)
        }
    }
    var last = [[V3]](repeating: [], count: cast.count), speed = last
    for tick in 0..<(600 * 60) {
        scene.advance(1 / 60)
        for (n, (key, c, sk)) in cast.enumerated() {
            let now = bodyJoints(c, sk)
            seen.insert(c.currentClip)
            let v = zip(now, last[n]).map { ($0 - $1) * 60 }
            for (a, b) in zip(v, speed[n]) {
                let jerk = simd_distance(a, b)
                if !(jerk <= worst[key]?.jerk ?? 0) {
                    worst[key] = (jerk.isFinite ? jerk : .infinity,
                                  String(format: "%@ at %.2f s", c.currentClip, Float(tick + 1) / 60))
                }
            }
            last[n] = now
            speed[n] = v
        }
    }
    // a climbing langur's feet are that quick in its own clip; a tiger is not
    let ok = worst.count == 3 && worst.allSatisfy { $0.value.jerk < ($0.key == "tiger" ? 6 : 14) }
        && seen.isSuperset(of: ["leap", "sally"]) && seen.contains { $0.hasPrefix("flight.") }
    expect(ok, label, worst.sorted { $0.key < $1.key }
        .map { String(format: "%@ %.1f m/s (%@)", $0.key, $0.value.jerk, $0.value.at) }.joined(separator: ", ")
        + "; must be under 14, the tiger's under 6")
}

/// Two that find themselves in one another are eased apart over some ticks.
private func checkPushes() {
    let label = "pushed apart gently"
    guard let place = Places.all.first(where: { $0.place.key == "test" }) else {
        expect(false, label, "missing test place")
        return
    }
    var options = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        options.species[k] = k == "testdog" ? SpeciesOptions(on: true, count: 2, spread: 0) : SpeciesOptions(on: false)
    }
    let scene = WildScene(place: place, grid: Grid(cols: 80, rows: 30, cellAspect: 2), seed: 8, options: options)
    guard let dogs = scene.troupe("testdog")?.animals, dogs.count == 2 else {
        expect(false, label, "no 2 testdogs")
        return
    }
    scene.advance(1 / 60)
    dogs[1].pos = dogs[0].pos + V3(0.02, 0, 0)
    var step: Float = 0
    for _ in 0..<60 {
        let was = dogs.map(\.pos)
        scene.advance(1 / 60)
        for (a, b) in zip(was, dogs) { step = max(step, simd_distance(V3(a.x, 0, a.z), V3(b.pos.x, 0, b.pos.z))) }
    }
    let gap = simd_distance(dogs[0].pos, dogs[1].pos)
    expect(step < 0.05 && gap > dogs[0].radius + dogs[1].radius - 0.02, label,
           String(format: "2 testdogs in one place: %.0f mm the most on a tick (must be under 50), %.2f m apart after 1 s",
                  step * 1000, gap))
}

/// A flycatcher that flies into the tiger gives way alone: it once shoved the tiger over its planted paws, up to half a
/// metre at a time.
private func checkBirdPush() {
    let label = "a bird gives way"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    var trials = 0, moved: Float = 0, inside: Float = 0
    for seed: UInt64 in 1...4 {
        let scene = WildScene(place: jungle, grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: seed, options: SceneOptions())
        scene.clock = Clock(hour: 9, day: 172)
        guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature, let birds = scene.troupe("flycatcher")?.animals else {
            expect(false, label, "missing tiger or flycatchers")
            return
        }
        var rest = 0
        for _ in 0..<300 * 60 {
            scene.advance(1 / 60)
            rest = max(rest - 1, 0)
            guard rest == 0, ["sit.idle", "lie.idle", "soak.idle"].contains(tiger.currentClip), tiger.fade >= 1,
                  let bird = birds.first(where: { $0.mood == "fly" || $0.mood == "sally" }) else { continue }
            rest = 5 * 60
            let was = tiger.pos, clip = tiger.currentClip
            bird.shove(tiger.pos + V3(0.1, 0.2, 0) - bird.pos)
            for _ in 0..<20 {
                scene.advance(1 / 60)
                if tiger.currentClip != clip { break }
                moved = max(moved, simd_length(V3(tiger.pos.x - was.x, 0, tiger.pos.z - was.z)))
            }
            trials += 1
            let to = bird.pos - tiger.pos, along = clampf(simd_dot(to, tiger.facing), -tiger.reach, tiger.reach)
            inside = max(inside, tiger.radius + bird.radius - simd_length(to - tiger.facing * along))
        }
    }
    expect(trials >= 5 && moved < 0.005 && inside < 0.05, label,
           String(format: "%d birds put into a resting tiger: it moved %.1f cm at most (< 0.5), the bird was %.0f cm in it after 20 ticks (< 5)",
                  trials, moved * 100, inside * 100))
}
