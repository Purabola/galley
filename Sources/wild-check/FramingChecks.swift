import Foundation
import simd
import AsciiCore

/// Wherever the tiger holds still (it sits, lies, stands, looks, sniffs or soaks), the picture shows its whole head and
/// nine tenths of its body clear of the edges and of the Dock, with the eye at rest (in a soak, of what is above the
/// water), and the slope behind the bed does not swallow its legs; and it does not show its back for long. It once
/// stopped wherever its strides ended: with its chin and paws under the edge of the picture in the pool, with its head
/// out at the side for a minute, or with its hind legs in the hill. Measured on the posed skin, in four shapes of
/// picture.
func runFramingChecks() {
    let label = "tiger in the picture"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    var opts = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        opts.species[k] = SpeciesOptions(on: k == "tiger", count: 1)
    }
    let shapes: [(name: String, grid: Grid)] = [
        ("16:10", Grid(cols: 360, rows: 135, cellAspect: 10 / 6 as Float)),
        ("16:9", Grid(cols: 360, rows: 122, cellAspect: 10 / 6 as Float)),
        ("21:9", Grid(cols: 480, rows: 121, cellAspect: 10 / 6 as Float)),
        // an external screen: the narrower the picture, the more of its walks go to or from the eye
        ("4:3", Grid(cols: 320, rows: 144, cellAspect: 10 / 6 as Float))
    ]
    let holds: Set<String> = ["idle", "sit.idle", "lie.idle", "soak.idle", "sniff"]
    var stops: [String: Int] = [:]
    var cut = 0, buried = 0, backed: [String: Int] = [:], ticks: [String: Int] = [:]
    var worstHead: Float = 0, worstBody: Float = 0
    var first = ""
    for (name, grid) in shapes {
        for seed: UInt64 in [1, 2, 3] {
            let scene = WildScene(place: jungle, grid: grid, seed: seed, options: opts)
            scene.clock = Clock(hour: 9, day: 172)
            let room = scene.room
            guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature,
                  let skeleton = tiger.compiled.asset.skeleton, room.view != nil else {
                expect(false, label, "missing tiger rig, or the jungle does not say what its picture shows")
                return
            }
            let asset = tiger.compiled.asset
            let face = ["head", "jaw", "ear.L", "ear.R"].compactMap { asset.part($0) }
            var positions = [V3](), normals = [V3]()
            var still = 0, key = "", was = tiger.pos
            for _ in 0..<(400 * 60) {
                scene.advance(1.0 / 60.0)
                ticks[name, default: 0] += 1
                if tiger.facing.z < -0.5 { backed[name, default: 0] += 1 }
                let clip = tiger.currentClip
                let now = "\(tiger.mood) \(clip)"
                let held = tiger.mood != "walk" && holds.contains(clip) && tiger.fade >= 1
                    && simd_distance(tiger.pos, was) < 1e-4
                still = held && now == key ? still + 1 : 0
                was = tiger.pos
                key = now
                // one look at each pose it holds, 0.8 s into it
                guard still == 48 else { continue }
                stops[tiger.mood, default: 0] += 1
                let matrices = Skinning.matrices(pose: tiger.posedForDraw(), skeleton: skeleton)
                let turn = simd_quatf(angle: atan2(tiger.facing.x, tiger.facing.z), axis: V3(0, 1, 0))
                let foot = V3(tiger.pos.x, tiger.pos.y - tiger.radius, tiger.pos.z)
                let water = tiger.mood == "soak" ? room.landmarks(.water).first?.at.y ?? -.infinity : -.infinity
                if tiger.mood != "soak" {
                    let line = room.landmarks(.water).first?.at.y ?? -.infinity, joints = tiger.worldJointPositions()
                    if ["leg.FL.3", "leg.FR.3", "leg.BL.3", "leg.BR.3"].compactMap({ joints[$0] })
                        .contains(where: { room.ground($0.x, $0.z) - max($0.y, line) > 0.15 }) { buried += 1 }
                }
                var head = 0, headOut = 0, body = 0, bodyOut = 0
                for mesh in asset.meshes where mesh.part < asset.parts.count {
                    Skinning.apply(mesh, matrices: matrices, positions: &positions, normals: &normals)
                    for p in positions {
                        let at = foot + turn.act(p * tiger.modelScale)
                        if face.contains(mesh.part) {
                            head += 1
                            if !room.shows(at, margin: false) { headOut += 1 }
                        } else if at.y > water {
                            body += 1
                            if !room.shows(at) { bodyOut += 1 }
                        }
                    }
                }
                let h = Float(headOut) / Float(max(head, 1)), b = Float(bodyOut) / Float(max(body, 1))
                worstHead = max(worstHead, h)
                worstBody = max(worstBody, b)
                if head == 0 || h > 0 || b > 0.1 {
                    cut += 1
                    if first.isEmpty {
                        first = String(format: "; first: %@ seed %d %@ at %.2f, %.2f", name, Int(seed), now, tiger.pos.x, tiger.pos.z)
                    }
                }
            }
        }
    }
    let all = stops.values.reduce(0, +)
    func back(_ names: [String]) -> Float {
        100 * Float(names.reduce(0) { $0 + (backed[$1] ?? 0) }) / Float(max(names.reduce(0) { $0 + (ticks[$1] ?? 0) }, 1))
    }
    let wide = back(["16:10", "16:9", "21:9"]), narrow = back(["4:3"])
    let kinds = ["look", "sniff", "soak", "sit", "lie", "stand"]
    expect(cut == 0 && buried * 20 <= all && wide < 15 && narrow < 25 && kinds.allSatisfy { (stops[$0] ?? 0) >= 2 }, label,
           String(format: "4 shapes, 3 seeds, 400 s each: %d of %d held poses cut off (none may be), at worst %.0f%% of the head and %.0f%% of the body (up to 10%%), %d with a paw 15 cm in the ground (up to one in twenty), its back %.0f%% of the time (under 15), in 4:3 %.0f%% (under 25)%@; %@",
                  cut, all, 100 * worstHead, 100 * worstBody, buried, wide, narrow, first,
                  kinds.map { "\($0) \(stops[$0] ?? 0)" }.joined(separator: ", ")))
}
