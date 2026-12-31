import Foundation
import simd
import AsciiCore

/// Heads turn, they never jump. In the Jungle, stretches where targets pass behind and right under the noses of the
/// tiger and the langur; then a dog whose target circles it at head height, over and over through its back.
func runGazeChecks() {
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }),
          let test = Places.all.first(where: { $0.place.key == "test" }) else {
        expect(false, "head turns", "no jungle or test place in Places.all")
        return
    }
    var watch: [String: HeadWatch] = ["tiger": HeadWatch(), "langur": HeadWatch()]
    for (seed, hour, seconds) in [(UInt64(2), Float(9), 176), (17, 14, 122), (5, 9, 122)] {
        let scene = WildScene(place: jungle, grid: Grid(cols: 336, rows: 130, cellAspect: 10 / 6 as Float),
                              seed: seed, options: SceneOptions())
        scene.clock = Clock(hour: hour, day: 172)
        for key in watch.keys { watch[key]?.forget() }
        for _ in 0..<seconds * 60 {
            scene.advance(1 / 60)
            for key in watch.keys {
                guard let animal = scene.troupe(key)?.animals.first as? ModelCreature else { continue }
                watch[key]?.see(animal)
            }
        }
    }
    for key in ["tiger", "langur"] {
        guard let w = watch[key] else { continue }
        // a held look settles on its target, so a head that only sits still does not pass
        let off = w.offTarget.sorted()
        let median = off.isEmpty ? Float.infinity : off[off.count / 2]
        expect(w.ticks > 25000 && w.fastest < 8 && off.count > 1000 && median < 4, "\(key) head turns",
               String(format: "%d ticks, fastest %.1f degrees in one at %@ (must be under 8), %.1f degrees off a held target at the median of %d (must be under 4)",
                      w.ticks, w.fastest, w.fastestIn, median, off.count))
    }

    var options = SceneOptions()
    for type in Creatures.all { options.species[type.species.key] = SpeciesOptions(on: type.species.key == "testdog", count: 1) }
    let scene = WildScene(place: test, grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: 5, options: options)
    guard let dog = scene.troupe("testdog")?.animals.first as? ModelCreature, let rig = dog.compiled.asset.skeleton else {
        expect(false, "head follows a circling target", "no testdog in the test place")
        return
    }
    var circling = HeadWatch()
    var left: Float = 0, right: Float = 0, round: Float = 0
    for i in 0..<1500 {
        // a turn every 5 s, first at its height, then from above to below it
        let a = Float(i) / 60 * 2 * .pi / 5
        let f = dog.facing
        let side = V3(f.z, 0, -f.x)
        let nose = dog.worldJointPosition("head") ?? dog.pos
        dog.lookTarget = nose + (f * cos(a) + side * sin(a)) * 1.5 + V3(0, i < 600 ? 0 : 3 * sin(a * 0.37), 0)
        dog.lookWeight = 1
        scene.advance(1 / 60)
        circling.see(dog)
        let ahead = dog.posedForDraw().forward(ofJoint: "head", skeleton: rig) ?? V3(0, 0, 1)
        left = min(left, ahead.x)
        right = max(right, ahead.x)
        round = max(round, abs(atan2(ahead.x, ahead.z)))
    }
    expect(circling.ticks == 1500 && circling.fastest < 8 && left < -0.6 && right > 0.6 && round < 1.75, "head follows a circling target",
           String(format: "fastest %.1f degrees in a tick (must be under 8), reached %.2f to one side and %.2f to the other (must pass 0.6), at most %.0f degrees round (must be under 100)",
                  circling.fastest, -left, right, round * 180 / .pi))
}

/// How fast a head turns in the world, as it is drawn, and how near it points to a held target.
private struct HeadWatch {
    var ticks = 0
    var fastest: Float = 0
    var fastestIn = "none"
    var offTarget: [Float] = []
    private var last: simd_quatf? = nil
    private var target = V3.zero
    private var held = 0

    mutating func forget() { last = nil }

    mutating func see(_ animal: ModelCreature) {
        guard let rig = animal.compiled.asset.skeleton, let head = rig.index(of: "head") else { return }
        let pose = animal.posedForDraw()
        let body = simd_quatf(angle: atan2(animal.facing.x, animal.facing.z), axis: V3(0, 1, 0))
            * simd_quatf(angle: -animal.bodyPitch, axis: V3(1, 0, 0))
        let now = body * Pose.rotation(of: pose.worldMatrices(rig)[head])
        if let last {
            let by = simd_conjugate(last) * now
            let turn = 2 * atan2(simd_length(by.imag), abs(by.real)) * 180 / .pi
            if !(turn <= fastest) {
                fastest = turn.isFinite ? turn : .infinity
                fastestIn = animal.currentClip
            }
        }
        last = now
        ticks += 1
        guard let look = animal.lookTarget, animal.lookWeight > 0.9 else { held = 0; return }
        held = simd_distance(look, target) < 0.02 ? held + 1 : 0
        target = look
        guard held > 45, let from = pose.worldPosition(ofJoint: "head", skeleton: rig),
              let ahead = pose.forward(ofJoint: "head", skeleton: rig) else { return }
        let to = animal.modelPoint(fromWorld: look) - from
        // within its reach: it does not look back, nor straight up at a langur over its head
        guard simd_length(to) > 0.5, to.z > 0, abs(atan2(to.x, to.z)) < 1.1, abs(asin(norm(to).y)) < 0.8 else { return }
        offTarget.append(acos(clampf(simd_dot(norm(to), ahead), -1, 1)) * 180 / .pi)
    }
}
