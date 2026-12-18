import Foundation
import simd
import AsciiCore

/// The "model foot slide" check: the imported tiger alone in the Jungle for 60 s at the fixed step,
/// measuring how much its feet slide while planted. It passes while the measurement itself is sane
/// (four feet found, planted samples in straight walk and standing, every number finite); no
/// threshold on the slide amounts yet — those come once the motion is fixed. The summary line
/// reports the numbers either way.
func runFootChecks() {
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, "model foot slide", "no jungle place in Places.all")
        return
    }
    checkOpeningFootwork(jungle)
    var opts = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        opts.species[k] = SpeciesOptions(on: k == "tiger", count: 1)
    }
    let seedVal: UInt64 = 0x5EED_0001
    let scene = WildScene(place: jungle, grid: Grid(cols: 120, rows: 40, cellAspect: 2),
                          seed: seedVal, options: opts)
    guard let creature = scene.troupe("tiger")?.animals.first as? ModelCreature else {
        expect(false, "model foot slide", "no imported (ModelCreature) tiger in the jungle scene")
        return
    }
    // the classifier's boundaries, from the spec numbers (walkSpeed 1.1: straight above 0.33,
    // stopping below 0.55 while falling; turning at 0.15 rad/s; standing at 0.02 m/s and 0.05 rad/s;
    // wading above 0.02 m of sink, and first)
    let classifyOK =
        FootSlideSampler.classify(speed: 2, prevSpeed: 2, yawRate: 0.15, sink: 0, walkSpeed: 1.1) == .turning
        && FootSlideSampler.classify(speed: 0.34, prevSpeed: 0.34, yawRate: 0.1, sink: 0, walkSpeed: 1.1) == .straightWalk
        && FootSlideSampler.classify(speed: 0.32, prevSpeed: 0.32, yawRate: 0, sink: 0, walkSpeed: 1.1) == .other
        && FootSlideSampler.classify(speed: 0.4, prevSpeed: 0.5, yawRate: 0, sink: 0, walkSpeed: 1.1) == .stopping
        && FootSlideSampler.classify(speed: 0.4, prevSpeed: 0.4, yawRate: 0, sink: 0, walkSpeed: 1.1) == .straightWalk
        && FootSlideSampler.classify(speed: 0.02, prevSpeed: 0.02, yawRate: 0.049, sink: 0, walkSpeed: 1.1) == .standing
        && FootSlideSampler.classify(speed: 0.02, prevSpeed: 0.02, yawRate: 0.05, sink: 0, walkSpeed: 1.1) == .other
        && FootSlideSampler.classify(speed: 2, prevSpeed: 2, yawRate: 1, sink: 0.03, walkSpeed: 1.1) == .wading
        && FootSlideSampler.classify(speed: 2, prevSpeed: 2, yawRate: 1, sink: 0.02, walkSpeed: 1.1) == .turning
        && FootSlideSampler.classify(speed: 1, prevSpeed: 1, yawRate: 0, sink: 0, walkSpeed: 0) == .other
    let sampler = FootSlideSampler(creature: creature, room: scene.room)
    let steps = 60 * 60
    for _ in 0..<steps {
        scene.advance(1.0 / 60.0)
        sampler.observe(dt: 1.0 / 60.0)
    }
    let report = sampler.report()
    let straight = report.total(in: .straightWalk)
    let standing = report.total(in: .standing)
    let turning = report.total(in: .turning)
    func fmt(_ b: FootSlideBucket?) -> String {
        guard let b, b.samples > 0 else { return "no samples" }
        return "\(b.samples) samples, mean \(String(format: "%.3f", b.meanSlide)) m/s, p90 \(String(format: "%.3f", b.p90Slide)) m/s"
    }
    let strideText: String
    if let stride = report.strideMeanSpeed {
        strideText = "walk stride \(String(format: "%.3f", stride)) m/s vs declared \(String(format: "%.3f", report.declaredWalkSpeed)) m/s (\(report.strideSamples) samples)"
    } else {
        strideText = "walk stride none"
    }
    let ok = classifyOK && report.pawJoints.count == 4
        && (straight?.samples ?? 0) > 0
        && (standing?.samples ?? 0) > 0
        && report.allFinite
        && report.totalContactSamples > 0
    expect(ok, "model foot slide",
           "jungle tiger, 60 s at 1/60 s, seed \(seedVal): classify boundaries = \(classifyOK), feet \(report.pawJoints.count) (\(report.pawJoints.joined(separator: ", "))), contact < \(String(format: "%.3f", report.contactHeight)) m; straight walk \(fmt(straight)); standing \(fmt(standing)); turning \(fmt(turning)); \(strideText); all finite = \(report.allFinite)")
}

/// The first crossing with all the animals present. Follow the centre of each
/// skinned sole from touchdown to lift, including fades and clip boundaries.
/// A wrist joint alone moves several centimetres when the paw rolls forward.
private func checkOpeningFootwork(_ jungle: Habitat.Type) {
    let scene = WildScene(place: jungle, grid: Grid(cols: 504, rows: 196, cellAspect: 10 / 6 as Float),
                          seed: 0x5EED_0001, options: SceneOptions())
    scene.clock = Clock(hour: 9, day: 172)
    let label = "tiger opening footwork"
    guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature,
          let skeleton = tiger.compiled.asset.skeleton else {
        expect(false, label, "missing tiger rig")
        return
    }
    let asset = tiger.compiled.asset
    var soles: [(name: String, mesh: ModelMesh, indices: [Int])] = []
    for name in ["leg.FL", "leg.FR", "leg.BL", "leg.BR"] {
        guard let part = asset.parts.firstIndex(of: name),
              let mesh = asset.meshes.first(where: { $0.part == part }) else { continue }
        let indices = mesh.positions.indices.filter { mesh.positions[$0].y < 0.051 }
        if !indices.isEmpty { soles.append((name, mesh, indices)) }
    }
    var prints: [String: V3] = [:], positions = [V3](), normals = [V3]()
    var worst: Float = 0, launch: Float = -1, finish: Float = -1
    var touches = 0
    for _ in 0..<600 {
        scene.advance(1 / 60)
        guard tiger.currentClip.hasPrefix("walk"), let clip = asset.clips[tiger.currentClip] else {
            if touches > 0 { break }
            continue
        }
        let matrices = Skinning.matrices(pose: tiger.posedForDraw(), skeleton: skeleton)
        let yaw = atan2(tiger.facing.x, tiger.facing.z)
        let rotation = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        for (name, mesh, indices) in soles {
            guard clip.contacts[name]?.contains(where: { $0.x <= tiger.clipTime && tiger.clipTime <= $0.y }) == true else {
                prints[name] = nil
                continue
            }
            Skinning.apply(mesh, matrices: matrices, positions: &positions, normals: &normals)
            let centre = indices.reduce(V3.zero) { $0 + positions[$1] } / Float(indices.count)
            var point = tiger.pos + rotation.act(centre * tiger.modelScale)
            point.y = 0
            if let anchor = prints[name] {
                let drift = simd_distance(point, anchor)
                worst = drift.isFinite ? max(worst, drift) : .infinity
                if tiger.currentClip == "walk.start" { launch = max(launch, drift) }
                if tiger.currentClip == "walk.stop" { finish = max(finish, drift) }
            } else {
                prints[name] = point
                touches += 1
            }
        }
    }
    expect(soles.count == 4 && touches >= 8 && launch >= 0 && finish >= 0 && worst < 0.01, label,
           String(format: "%d plants, peak drift %.1f mm on departure, %.1f mm on approach, %.1f mm overall",
                  touches, launch * 1000, finish * 1000, worst * 1000))
}
