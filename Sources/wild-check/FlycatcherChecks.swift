import Foundation
import simd
import AsciiCore

/// Measure the flight feathers and the actual toe contacts in the exported animation.
func runFlycatcherChecks() {
    let label = "flycatcher flight"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    let scene = WildScene(place: jungle, grid: Grid(cols: 504, rows: 196, cellAspect: 10 / 6 as Float),
                          seed: 0x5EED_0001, options: SceneOptions())
    scene.clock = Clock(hour: 9, day: 172)
    guard let bird = scene.troupe("flycatcher")?.animals.first as? ModelCreature,
          let rig = bird.compiled.asset.skeleton, let wing = rig.index(of: "vane.L.1"),
          let left = rig.index(of: "leg.BL.2"), let right = rig.index(of: "leg.BR.2"),
          let a = rig.index(of: "tail.7"), let b = rig.index(of: "ribbon.R.7") else {
        expect(false, label, "missing flycatcher rig")
        return
    }
    var seen = Set<String>()
    var start = bird.pos, last = bird.pos
    var toes: [Int: V3] = [:]
    var flying = false, valid = true, raised = false
    var beats = 0
    var drift: Float = 0, split: Float = 0, step: Float = 0
    for _ in 0..<(90 * 60) {
        scene.advance(1 / 60)
        defer { last = bird.pos }
        guard bird.currentClip.hasPrefix("flight."), let clip = bird.compiled.asset.clips[bird.currentClip] else {
            if flying {
                valid = valid && bird.currentClip == "perch.idle" && simd_distance(start, bird.pos) > 1
                    && simd_distance(last, bird.pos) < 0.001 && toes.count == 2 && beats >= 4
                if seen.count == 2 { flying = false; break }
            }
            flying = false
            continue
        }
        if !flying {
            flying = true
            start = last
            seen.insert(bird.currentClip)
            beats = 0
            raised = false
            toes.removeAll()
        }
        let t = bird.clipTime
        let delta = simd_distance(last, bird.pos)
        step = max(step, delta)
        valid = valid && !clip.loop && delta.isFinite && (t > 0.35 || simd_distance(start, bird.pos) < 0.001)
        let mats = Skinning.matrices(pose: bird.posedForDraw(), skeleton: rig)
        // Probe the end of the longest primary, in bind space at export scale.
        let height = Pose.point(mats[wing], V3(0.0096, 0.0927, -0.20) * 0.55).y
        if height > 0.093 { raised = true }
        if raised && height < 0.045 { beats += 1; raised = false }
        let tip = V3(0, 0.05, -0.70) * 0.55
        split = max(split, simd_distance(Pose.point(mats[a], tip), Pose.point(mats[b], tip)))
        if t >= clip.duration - 0.6501 {
            let rot = simd_quatf(angle: atan2(bird.facing.x, bird.facing.z), axis: V3(0, 1, 0))
            for j in [left, right] {
                let toe = V3(j == left ? 0.012 : -0.012, 0.002, -0.011) * 0.55
                let foot = bird.pos + rot.act(Pose.point(mats[j], toe) * bird.modelScale)
                if let held = toes[j] {
                    drift = max(drift, simd_distance(foot, held))
                } else {
                    toes[j] = foot
                }
            }
        }
    }
    expect(valid && !flying && seen.count == 2 && drift < 0.001 && split > 0.02 && step < 0.10,
           label, String(format: "%d paths, toe drift %.2f mm, streamer separation %.1f mm, max step %.1f mm",
                         seen.count, drift * 1000, split * 1000, step * 1000))
}
