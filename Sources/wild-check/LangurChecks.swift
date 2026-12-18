import Foundation
import simd
import AsciiCore

/// Exercise the exported clip with the real branch, alarm and body transform.
/// Track the finger tips, not the wrists that rotate around the wood.
func runLangurChecks() {
    let label = "langur branch swing"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    let scene = WildScene(place: jungle, grid: Grid(cols: 504, rows: 196, cellAspect: 10 / 6 as Float),
                          seed: 0x5EED_0001, options: SceneOptions())
    scene.clock = Clock(hour: 9, day: 172)
    guard let langur = scene.troupe("langur")?.animals.first as? ModelCreature,
          let skeleton = langur.compiled.asset.skeleton,
          let left = skeleton.index(of: "leg.FL.3"), let right = skeleton.index(of: "leg.FR.3"),
          let hip = skeleton.index(of: "spine.0"), let clip = langur.compiled.asset.clips["swing"] else {
        expect(false, label, "missing rig or swing")
        return
    }
    var grips: [Int: V3] = [:]
    var called = false, returned = false
    var samples = 0
    var drift: Float = 0, drop: Float = 0, minX: Float = 0, maxX: Float = 0
    for _ in 0..<(90 * 60) {
        scene.advance(1 / 60)
        if langur.currentClip == "alarm.perch" { called = true }
        guard langur.currentClip == "swing" else {
            if samples > 0 {
                returned = langur.currentClip == "perch.idle"
                break
            }
            continue
        }
        guard langur.clipTime >= 0.92, langur.clipTime <= clip.duration - 0.85 else { continue }
        let mats = Skinning.matrices(pose: langur.posedForDraw(), skeleton: skeleton)
        let yaw = atan2(langur.facing.x, langur.facing.z)
        let rot = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        let seat = langur.pos - V3(0, langur.radius, 0)
        for joint in [left, right] {
            let tip = V3(joint == left ? 0.088 : -0.088, 0.011, 0.378)
            let point = seat + rot.act(Pose.point(mats[joint], tip) * langur.modelScale)
            if let grip = grips[joint] {
                let error = simd_distance(point, grip)
                drift = error.isFinite ? max(drift, error) : .infinity
            } else {
                grips[joint] = point
            }
        }
        let pelvis = Pose.point(mats[hip], V3(0, 0.445, -0.075))
        drop = max(drop, -pelvis.y)
        minX = min(minX, pelvis.x)
        maxX = max(maxX, pelvis.x)
        samples += 1
    }
    expect(called && returned && !clip.loop && samples > 180 && drift < 0.005
           && drop > 0.6 && minX < -0.2 && maxX > 0.2, label,
           String(format: "%d held samples, grip drift %.2f mm, hip arc %.2f m, drop %.2f m, call %d, return %d",
                  samples, drift * 1000, (maxX - minX) * langur.modelScale, drop * langur.modelScale,
                  called ? 1 : 0, returned ? 1 : 0))
}
