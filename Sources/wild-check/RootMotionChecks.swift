import Foundation
import simd
import AsciiCore

// Checks for root-motion clips in ModelCreature (docs/ASSETS.md, "Clips that move the body"): parsing of
// `galley.rootMotion` / `galley.contacts`, the body movement a root-motion clip applies in `advanceClips`,
// the stripped drawing pose, the movement guard while a root-motion clip carries the body, weighted deltas
// across cross-fades, and the public `rootMotionClip` totals. Slide is measured on the paw joints returned
// by `worldJointPositions` (the deepest joint of each leg chain): a sample counts only when the whole step
// lies inside one of the clip's declared contact ranges for that foot, the same ranges the fixture authors
// planted the foot over. The testdog flies no scene here: a probe creature is stepped through its frame
// step (`advanceClips`, the fixed step every ModelCreature subclass makes) at its usual size and position.

/// A model creature built from a compiled asset, with no scene around it, for the root-motion checks.
private final class RootMotionProbe: ModelCreature {
    private static let probeSpecies = Species(
        key: "rootmotionprobe", name: "root motion probe", names: "root motion probes",
        title: "Root Motion Probe", about: "A probe for root-motion checks.",
        realms: [.ground], home: [], size: 1.0, most: 1, parts: 16, heft: 1)

    override class var species: Species { probeSpecies }

    required init(_ birth: Birth) { super.init(birth) }

    override init(compiled model: CompiledModel) { super.init(compiled: model) }
}

private func rmP90(_ slides: [Float]) -> Float {
    guard !slides.isEmpty else { return 0 }
    let s = slides.sorted()
    let idx = max(0, min(s.count - 1, Int((0.9 * Float(s.count)).rounded(.up)) - 1))
    return s[idx]
}

private func rmMean(_ slides: [Float]) -> Float {
    guard !slides.isEmpty else { return 0 }
    return slides.reduce(0, +) / Float(slides.count)
}

private func rmFinite(_ v: V3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }

/// Whether `[t0, t1]` lies inside one contact range of `foot` in `ranges`.
private func rmFullyPlanted(_ ranges: [SIMD2<Float>], _ t0: Float, _ t1: Float) -> Bool {
    ranges.contains { t0 >= $0.x - 1e-9 && t1 <= $0.y + 1e-9 }
}

func runRootMotionChecks() {
    section("model root motion", "rootMotion clips: parse, turn, stop, cross-fade weighting, movement guard")

    let h: Float = 1.0 / 60.0
    let compiled = ModelCreature.compiledModel("testdog")
    let asset = compiled.asset
    guard !compiled.isPlaceholder, let skel = asset.skeleton,
          let turn = asset.clips["turn.L90"], let stop = asset.clips["walk.stop"],
          let walk = asset.clips["walk"] else {
        expect(false, "model root motion parse",
               "testdog fixture has no root-motion clips: placeholder \(compiled.isPlaceholder), clips \(asset.clips.keys.sorted())")
        return
    }
    let paws = ModelCreature.pawJointNames(in: skel)
    func footOf(_ paw: String) -> String { paw.hasSuffix(".2") ? String(paw.dropLast(2)) : paw }

    // MARK: parse

    do {
        let feet = ["leg.FL", "leg.FR", "leg.BL", "leg.BR"]
        let turnFeetOK = Set(turn.contacts.keys) == Set(feet)
        let stopFeetOK = Set(stop.contacts.keys) == Set(feet)
        func rangesOK(_ ranges: [SIMD2<Float>], _ dur: Float) -> Bool {
            !ranges.isEmpty && ranges.allSatisfy {
                $0.x.isFinite && $0.y.isFinite && $0.x >= 0 && $0.y <= dur + 1e-6 && $0.y > $0.x
            }
        }
        let turnRangesOK = feet.allSatisfy { rangesOK(turn.contacts[$0] ?? [], turn.duration) }
        let stopRangesOK = feet.allSatisfy { rangesOK(stop.contacts[$0] ?? [], stop.duration) }
        // the fixture's leg.FL list carries two malformed entries ("junk" and a reversed range): dropped
        let junkDropped = (turn.contacts["leg.FL"]?.count ?? 0) == 3
            && rangesOK(turn.contacts["leg.FL"] ?? [], turn.duration)
        let flagsOK = turn.rootMotion && stop.rootMotion && !walk.rootMotion
            && asset.clips["idle"]?.rootMotion == false && asset.clips["sit"]?.rootMotion == false
            && !turn.loop && !stop.loop && walk.loop
        let emptyContactsOK = (walk.contacts.isEmpty && asset.clips["idle"]?.contacts.isEmpty == true)
        let durationsOK = abs(turn.duration - 1.2) < 0.01 && abs(stop.duration - 0.8) < 0.01
        let defaultsOK = ModelClip(name: "synthetic").rootMotion == false
            && ModelClip(name: "synthetic").contacts.isEmpty
            && ModelClip(name: "synthetic", rootMotion: true,
                         contacts: ["leg.FL": [SIMD2<Float>(0, 0.5)]]).contacts["leg.FL"]?.first?.y == 0.5

        let probe = RootMotionProbe(compiled: compiled)
        let totalsTurn = probe.rootMotionClip("turn.L90")
        let totalsStop = probe.rootMotionClip("walk.stop")
        let totalsOK = totalsTurn != nil && totalsStop != nil
            && abs((totalsTurn?.yaw ?? 0) - Float.pi / 2) < 0.02
            && simd_length(V3(totalsTurn?.travel.x ?? 9, 0, totalsTurn?.travel.z ?? 9)) < 0.01
            && abs((totalsTurn?.duration ?? 0) - 1.2) < 0.01
            && abs(totalsStop?.yaw ?? 9) < 0.02
            && abs((totalsStop?.travel.z ?? 0) - 0.3 * probe.modelScale) < 0.005
            && abs(totalsStop?.travel.x ?? 9) < 0.005
            && abs((totalsStop?.duration ?? 0) - 0.8) < 0.01
        let nilOK = probe.rootMotionClip("walk") == nil && probe.rootMotionClip("no-such-clip") == nil

        // a clip without root motion poses byte-identically: the sampled pose is the drawn pose, untouched
        var identicalOK = paws.count == 4
        for (name, t) in [("walk", Float(0.37)), ("idle", Float(0.4)), ("sit", Float(0.2))] {
            let p = RootMotionProbe(compiled: compiled)
            p.play(name, fade: 0)
            p.clipTime = t
            let now = p.currentPose()
            let raw = Pose.sample(clip: asset.clips[name], at: t, rest: skel)
            guard now.joints.count == raw.joints.count else { identicalOK = false; continue }
            for j in now.joints.indices {
                let a = now.joints[j], b = raw.joints[j]
                if a.translation != b.translation || a.scale != b.scale
                    || a.rotation.imag != b.rotation.imag || a.rotation.real != b.rotation.real {
                    identicalOK = false
                }
            }
        }
        let ok = turnFeetOK && stopFeetOK && turnRangesOK && stopRangesOK && junkDropped && flagsOK
            && emptyContactsOK && durationsOK && defaultsOK && totalsOK && nilOK && identicalOK
        expect(ok, "model root motion parse",
               "turn.L90 rootMotion \(turn.rootMotion), walk.stop \(stop.rootMotion), walk \(walk.rootMotion), idle \(asset.clips["idle"]?.rootMotion == true); contacts turn feet \(turn.contacts.keys.sorted()) ranges ok \(turnRangesOK) (leg.FL \(turn.contacts["leg.FL"]?.count ?? -1) ranges kept of 3 good + 2 malformed = \(junkDropped)), stop feet ok \(stopFeetOK) ranges ok \(stopRangesOK); durations turn \(String(format: "%.3f", turn.duration)) s, stop \(String(format: "%.3f", stop.duration)) s, walk contacts empty \(emptyContactsOK), synthetic defaults \(defaultsOK); rootMotionClip turn yaw \(String(format: "%.4f", totalsTurn?.yaw ?? .nan)) rad (want +1.5708), travel \(String(format: "%.4f", totalsTurn?.travel.x ?? .nan))/\(String(format: "%.4f", totalsTurn?.travel.z ?? .nan)) m, stop yaw \(String(format: "%.4f", totalsStop?.yaw ?? .nan)), travel z \(String(format: "%.4f", totalsStop?.travel.z ?? .nan)) m (want 0.3 x scale \(String(format: "%.3f", probe.modelScale))), walk/missing nil \(nilOK) = \(totalsOK); non-root-motion poses identical to raw samples \(identicalOK)")
    }

    // MARK: turn

    do {
        let dog = RootMotionProbe(compiled: compiled)
        let startPos = dog.pos
        dog.play("turn.L90", fade: 0)
        let activeAtStart = dog.rootMotionActive
        var prev = dog.worldJointPositions()
        var slides: [Float] = []
        var finiteOK = true
        for i in 1...72 {
            dog.advanceClips(h)
            let now = dog.worldJointPositions()
            let t1 = Float(i) * h
            for paw in paws {
                guard let a = prev[paw], let b = now[paw] else { continue }
                if !(rmFinite(a) && rmFinite(b)) { finiteOK = false; continue }
                let ranges = turn.contacts[footOf(paw)] ?? []
                if rmFullyPlanted(ranges, Float(i - 1) * h, t1) {
                    let d = V3(b.x - a.x, 0, b.z - a.z)
                    let sp = simd_length(d) / h
                    if sp.isFinite { slides.append(sp) } else { finiteOK = false }
                }
            }
            prev = now
            if !rmFinite(dog.pos) || !rmFinite(dog.facing) { finiteOK = false }
        }
        let yawTurn = atan2(dog.facing.x, dog.facing.z)
        let yawChange = wrapAngle(yawTurn - 0)
        let moved = simd_length(V3(dog.pos.x - startPos.x, 0, dog.pos.z - startPos.z))
        let p90 = rmP90(slides), mean = rmMean(slides)

        // the old method for comparison: the in-place walk clip while the engine yaws the body at its
        // usual turn rate (turnToward, 2.4 rad/s) through the same 90 degrees, slide measured on the paw
        // joints while low and level (the walk gait's stance), no contacts to hide behind
        let old = RootMotionProbe(compiled: compiled)
        old.play("walk", fade: 0)
        var oldPrev = old.worldJointPositions()
        var oldPrevPlanted: [String: Bool] = [:]
        var oldSlides: [Float] = []
        var oldSteps = 0
        while oldSteps < 240 {
            old.turnToward(V3(1, 0, 0), dt: h)
            old.advanceClips(h)
            oldSteps += 1
            let now = old.worldJointPositions()
            for paw in paws {
                guard let a = oldPrev[paw], let b = now[paw], rmFinite(a), rmFinite(b) else { continue }
                let planted = b.y < 0.20 && abs((b.y - a.y) / h) < 0.15
                if planted && oldPrevPlanted[paw] == true {
                    let sp = simd_length(V3(b.x - a.x, 0, b.z - a.z)) / h
                    if sp.isFinite { oldSlides.append(sp) }
                }
                oldPrevPlanted[paw] = planted
            }
            oldPrev = now
            if atan2(old.facing.x, old.facing.z) >= Float.pi / 2 - 1e-4 { break }
        }
        let oldYaw = atan2(old.facing.x, old.facing.z)
        let oldP90 = rmP90(oldSlides), oldMean = rmMean(oldSlides)

        let ok = activeAtStart && abs(yawChange - Float.pi / 2) <= Float.pi / 180
            && moved < 0.02 && slides.count >= 50 && p90 < 0.02 && mean < 0.02 && finiteOK
            && abs(wrapAngle(oldYaw - Float.pi / 2)) < 0.02 && oldSlides.count >= 20
            && oldP90 > p90 && oldMean > mean
        expect(ok, "model root motion turn",
               "turn.L90 from idle at fade 0, 72 steps of 1/60 s: rootMotionActive at start \(activeAtStart), body yaw \(String(format: "%.4f", yawChange)) rad (want +1.5708 +/- 0.0175), position moved \(String(format: "%.4f", moved)) m (must be < 0.02), planted paw slide over \(slides.count) contact samples mean \(String(format: "%.4f", mean)) m/s, p90 \(String(format: "%.4f", p90)) m/s (both must be < 0.02), finite \(finiteOK); old method (walk clip, engine yaw at 2.4 rad/s for \(oldSteps) steps to \(String(format: "%.3f", oldYaw)) rad): slide over \(oldSlides.count) stance samples mean \(String(format: "%.4f", oldMean)) m/s, p90 \(String(format: "%.4f", oldP90)) m/s")
    }

    // MARK: stop

    do {
        let dog = RootMotionProbe(compiled: compiled)
        let startPos = dog.pos
        dog.play("walk.stop", fade: 0)
        let activeAtStart = dog.rootMotionActive
        var prev = dog.worldJointPositions()
        var slides: [Float] = []
        var finiteOK = true
        for i in 1...48 {
            dog.advanceClips(h)
            let now = dog.worldJointPositions()
            for paw in paws {
                guard let a = prev[paw], let b = now[paw] else { continue }
                if !(rmFinite(a) && rmFinite(b)) { finiteOK = false; continue }
                let ranges = stop.contacts[footOf(paw)] ?? []
                if rmFullyPlanted(ranges, Float(i - 1) * h, Float(i) * h) {
                    let sp = simd_length(V3(b.x - a.x, 0, b.z - a.z)) / h
                    if sp.isFinite { slides.append(sp) } else { finiteOK = false }
                }
            }
            prev = now
            if !rmFinite(dog.pos) || !rmFinite(dog.facing) { finiteOK = false }
        }
        let wantZ = 0.3 * dog.modelScale
        let dz = dog.pos.z - startPos.z
        let dx = dog.pos.x - startPos.x
        let yawStop = atan2(dog.facing.x, dog.facing.z)
        let p90 = rmP90(slides), mean = rmMean(slides)
        let ok = activeAtStart && abs(dz - wantZ) <= 0.01 && abs(dx) <= 0.01 && abs(yawStop) <= 0.02
            && slides.count >= 50 && p90 < 0.02 && finiteOK
        expect(ok, "model root motion stop",
               "walk.stop from rest at fade 0, 48 steps: rootMotionActive \(activeAtStart), body moved dx \(String(format: "%.4f", dx)) m, dz \(String(format: "%.4f", dz)) m (want \(String(format: "%.4f", wantZ)) +/- 0.01), yaw \(String(format: "%.4f", yawStop)) rad, planted paw slide over \(slides.count) contact samples mean \(String(format: "%.4f", mean)) m/s, p90 \(String(format: "%.4f", p90)) m/s (must be < 0.02), finite \(finiteOK)")
    }

    // MARK: cross-fade weighting, the movement guard, and edges

    do {
        // guard: while a root-motion clip carries the body, the base movement must not also move it
        let dog = RootMotionProbe(compiled: compiled)
        dog.play("turn.L90", fade: 0)
        let posBefore = dog.pos, faceBefore = dog.facing
        dog.turnToward(V3(1, 0, 0), dt: 0.1)
        dog.moveToward(V3(10, 0, 10), speed: 1, dt: h, turnRate: 2.4)
        let guardOK = dog.pos == posBefore && dog.facing == faceBefore && dog.rootMotionActive
        dog.advanceClips(h)
        let yawAfterOne = atan2(dog.facing.x, dog.facing.z)
        dog.play("idle", fade: 0)
        let inactiveOK = !dog.rootMotionActive
        dog.turnToward(V3(1, 0, 0), dt: 0.1)
        let resumedOK = dog.facing.x > 0.05

        // cross-fade into a root-motion clip: deltas weighted by the blend weight, so the turn lands short
        // of the clip's full 90 degrees, monotonically, and the clip counts as active once its weight is > 0
        let xf = RootMotionProbe(compiled: compiled)
        xf.play("turn.L90", fade: 0.6)
        var activeSeen = false
        var monotoneOK = true
        var lastYaw: Float = 0
        for _ in 1...72 {
            xf.advanceClips(h)
            if xf.rootMotionActive { activeSeen = true }
            let y = atan2(xf.facing.x, xf.facing.z)
            if y < lastYaw - 1e-6 { monotoneOK = false }
            lastYaw = y
        }
        let xfYaw = lastYaw
        let xfOK = activeSeen && monotoneOK && xfYaw > 1.13 && xfYaw < Float.pi / 2 && rmFinite(xf.pos)

        // two root-motion clips cross-fading: both weighted deltas apply (yaw keeps rising, travel starts)
        let dual = RootMotionProbe(compiled: compiled)
        dual.play("turn.L90", fade: 0)
        for _ in 1...18 { dual.advanceClips(h) }
        let yawMid = atan2(dual.facing.x, dual.facing.z)
        dual.play("walk.stop", fade: 0.3)
        var dualActive = false
        for _ in 1...48 {
            dual.advanceClips(h)
            if dual.rootMotionActive { dualActive = true }
        }
        let dualYaw = atan2(dual.facing.x, dual.facing.z)
        let dualOK = dualActive && dualYaw > yawMid && dualYaw < Float.pi / 2
            && dual.pos.z > 0.02 && rmFinite(dual.pos) && rmFinite(dual.facing)

        // edges: NaN and zero steps change nothing and stay finite; a missing asset has no root motion
        let edge = RootMotionProbe(compiled: compiled)
        edge.play("turn.L90", fade: 0)
        let ePos = edge.pos, eFace = edge.facing
        edge.advanceClips(.nan)
        edge.advanceClips(0)
        let edgeOK = edge.pos == ePos && edge.facing == eFace && rmFinite(edge.pos) && rmFinite(edge.facing)
        let missing = RootMotionProbe(compiled: ModelCreature.compiledModel("rootmotion-missing"))
        missing.play("turn.L90", fade: 0)
        missing.advanceClips(h)
        let missingOK = !missing.rootMotionActive && missing.rootMotionClip("turn.L90") == nil
            && rmFinite(missing.pos)
        dog.advanceClips(.nan)   // still finite after the guard checks above
        let finiteOK = rmFinite(dog.pos) && rmFinite(dog.facing)

        let ok = guardOK && yawAfterOne > 0 && inactiveOK && resumedOK && xfOK && dualOK && edgeOK
            && missingOK && finiteOK
        expect(ok, "model root motion cross-fade",
               "guard: turnToward/moveToward under turn.L90 fade 0 changed nothing = \(guardOK), one advanceClips step yawed \(String(format: "%.4f", yawAfterOne)) rad > 0, after idle rootMotionActive false = \(inactiveOK) and turnToward turns again = \(resumedOK); fade 0.6 into turn.L90: active seen \(activeSeen), monotonic \(monotoneOK), total yaw \(String(format: "%.4f", xfYaw)) rad (weighted, between 1.13 and 1.5708) = \(xfOK); turn.L90 -> walk.stop cross-fade: both active \(dualActive), yaw \(String(format: "%.4f", yawMid)) -> \(String(format: "%.4f", dualYaw)) rad, travel z \(String(format: "%.4f", dual.pos.z)) m > 0.02 = \(dualOK); NaN/zero advance unchanged and finite = \(edgeOK), missing asset inactive and nil = \(missingOK)")
    }

    // MARK: tiger curve strides (real asset, no room: nothing clamps the body)
    //
    // The tiger's paw joints (leg.<foot>.3) are ankles, ~0.15 m (front) / 0.07 m (hind) above the toes: even in
    // the authored clip the ankle travels forward over the planted toes during roll-off at the end of a contact,
    // which is paw roll, not slide. Slide is therefore judged on the toe-tip vertex of each leg mesh (the paw
    // point lowest in the stance at toe-off, fixed per contact interval), over the clip's contact intervals
    // with the first and last 20% of each interval left out — the steadiest of the measures tried. The toe
    // vertex itself rolls ~0.03 m/s mean in the authored clip at full rate; that is the floor here, and the
    // 0.05 / 0.12 m/s limits sit above it. The paw-joint numbers (full and trimmed) are reported alongside
    // for comparison, as in the `--footslide` height-rule and contacts tables.

    do {
        let tigerCompiled = ModelCreature.compiledModel("tiger")
        guard !tigerCompiled.isPlaceholder, let tigerSkel = tigerCompiled.asset.skeleton,
              tigerCompiled.asset.clips["walk.L"] != nil else {
            expect(false, "model root motion curve",
                   "tiger asset missing walk.L (placeholder \(tigerCompiled.isPlaceholder), clips \(tigerCompiled.asset.clips.keys.sorted()))")
            return
        }
        let tigerPaws = ModelCreature.pawJointNames(in: tigerSkel)
        func tigerFoot(_ paw: String) -> String {
            paw.split(separator: ".", omittingEmptySubsequences: true).prefix(2).joined(separator: ".")
        }
        /// `[t0, t1]` inside one contact range with its first and last 20% left out.
        func rmTrimmedPlanted(_ ranges: [SIMD2<Float>], _ t0: Float, _ t1: Float) -> Bool {
            ranges.contains { r in
                let len = r.y - r.x
                return t0 >= r.x + 0.2 * len - 1e-9 && t1 <= r.y - 0.2 * len + 1e-9
            }
        }
        /// The leg meshes by foot (`leg.FL` ...), by mesh name or part name.
        let legMeshes: [(foot: String, mesh: Int)] = tigerPaws.compactMap { paw in
            let foot = tigerFoot(paw)
            if let i = tigerCompiled.asset.meshes.firstIndex(where: { $0.name == foot }) { return (foot, i) }
            if let i = tigerCompiled.asset.meshes.firstIndex(where: {
                $0.part >= 0 && $0.part < tigerCompiled.asset.parts.count && tigerCompiled.asset.parts[$0.part] == foot
            }) { return (foot, i) }
            return nil
        }
        /// World positions of the skinned vertices of mesh `mi` at the probe's drawn pose, through its body
        /// transform (the same transform `worldJointPositions` uses for joints).
        func tigerWorldVerts(_ probe: RootMotionProbe, _ mi: Int) -> [V3] {
            let pose = probe.currentPose()
            let mats = Skinning.matrices(pose: pose, skeleton: tigerSkel)
            var pos: [V3] = []
            var nrm: [V3] = []
            Skinning.apply(tigerCompiled.asset.meshes[mi], matrices: mats, positions: &pos, normals: &nrm)
            let f = probe.facing
            let yaw = atan2(f.x, f.z)
            let pitch = probe.bodyPitch.isFinite ? probe.bodyPitch : 0
            let rot = simd_quatf(angle: yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: -pitch, axis: V3(1, 0, 0))
            let rc = simd_float3x3(rot).columns
            let s = probe.modelScale.isFinite && probe.modelScale > 0 ? probe.modelScale : 1
            let rad = probe.radius.isFinite ? probe.radius : 0
            let origin = V3(probe.pos.x, probe.pos.y - rad, probe.pos.z)
            return pos.map { rc.0 * ($0.x * s) + rc.1 * ($0.y * s) + rc.2 * ($0.z * s) + origin }
        }
        var allOK = true
        var details: [String] = []
        // (clip, playback rate): walk.L/R at full rate and at the tiger's gait rate, plus tiger turn/stop end poses
        let cases: [(String, Float)] = [("walk.L", 1), ("walk.L", 0.45), ("walk.R", 1), ("walk.R", 0.45),
                                       ("turn.L90", 1), ("walk.stop", 1)]
        for (name, rate) in cases {
            guard let clip = tigerCompiled.asset.clips[name] else { allOK = false; details.append("\(name) missing"); continue }
            // the toe-tip vertex of each leg mesh per contact interval: the lowest vertex just before toe-off,
            // when the foot rolls over it — the pivot that stays planted through flat stance and roll alike.
            var toeVertex: [String: [(range: SIMD2<Float>, vertex: Int)]] = [:]
            for (foot, mi) in legMeshes {
                for r in clip.contacts[foot] ?? [] {
                    let sel = RootMotionProbe(compiled: tigerCompiled)
                    sel.play(name, fade: 0)
                    sel.clipTime = r.y - 0.05 * (r.y - r.x)
                    let verts = tigerWorldVerts(sel, mi)
                    if let best = verts.indices.min(by: { verts[$0].y < verts[$1].y }) {
                        toeVertex[foot, default: []].append((r, best))
                    }
                }
            }
            let probe = RootMotionProbe(compiled: tigerCompiled)
            let startPos = V3(0, probe.pos.y, 0)
            probe.pos = startPos
            probe.facing = V3(0, 0, 1)
            probe.playback = rate
            probe.play(name, fade: 0)
            let totals = probe.rootMotionClip(name)
            var prev = probe.worldJointPositions()
            var prevToe: [String: V3] = [:]
            for (foot, mi) in legMeshes {
                let verts = tigerWorldVerts(probe, mi)
                for (idx, pick) in (toeVertex[foot] ?? []).enumerated() where pick.vertex < verts.count {
                    prevToe["\(foot)#\(idx)"] = verts[pick.vertex]
                }
            }
            var pawFull: [Float] = []
            var pawTrim: [Float] = []
            var toeFull: [Float] = []
            var toeTrim: [Float] = []
            var toePerFoot: [String: [Float]] = [:]
            var steps = 0
            while steps < 600 {
                let t0 = probe.clipTime
                probe.advanceClips(h)
                steps += 1
                let t1 = probe.clipTime
                let now = probe.worldJointPositions()
                for paw in tigerPaws {
                    guard let a = prev[paw], let b = now[paw] else { continue }
                    let foot = tigerFoot(paw)
                    let ranges = clip.contacts[foot] ?? []
                    let sp = simd_length(V3(b.x - a.x, 0, b.z - a.z)) / h
                    guard sp.isFinite else { continue }
                    if rmFullyPlanted(ranges, t0, t1) { pawFull.append(sp) }
                    if rmTrimmedPlanted(ranges, t0, t1) { pawTrim.append(sp) }
                }
                for (foot, mi) in legMeshes {
                    let verts = tigerWorldVerts(probe, mi)
                    for (idx, pick) in (toeVertex[foot] ?? []).enumerated() {
                        let key = "\(foot)#\(idx)"
                        guard let a = prevToe[key], pick.vertex < verts.count else { continue }
                        let b = verts[pick.vertex]
                        prevToe[key] = b
                        let ranges = [pick.range]
                        let sp = simd_length(V3(b.x - a.x, 0, b.z - a.z)) / h
                        guard sp.isFinite else { continue }
                        if rmFullyPlanted(ranges, t0, t1) { toeFull.append(sp) }
                        if rmTrimmedPlanted(ranges, t0, t1) { toeTrim.append(sp); toePerFoot[foot, default: []].append(sp) }
                    }
                }
                prev = now
                if t1 >= clip.duration - 1e-9 { break }
            }
            // expected end: the clip's total travel (model axes) rotated by the start yaw (0 here), at modelScale
            let wantTravel = totals?.travel ?? .zero
            let wantYaw = totals?.yaw ?? .nan
            // `rootMotionClip` already returns travel at modelScale; start yaw is 0, so want = travel as-is
            let dx = probe.pos.x - startPos.x, dz = probe.pos.z - startPos.z
            let yawEnd = atan2(probe.facing.x, probe.facing.z)
            let dyawErr = abs(wrapAngle(yawEnd - wantYaw))
            let endErr = simd_length(V3(dx - wantTravel.x, 0, dz - wantTravel.z))
            let feetStr = legMeshes.map { (foot, _) in
                let s = toePerFoot[foot] ?? []
                return "\(foot) n\(s.count) mean \(String(format: "%.3f", rmMean(s))) p90 \(String(format: "%.3f", rmP90(s)))"
            }.joined(separator: "; ")
            // The gated measure: toe slide over trimmed contacts. Its floor is the authored clip's own paw
            // roll (the toe vertex travels ~0.03 m/s mean in the clip itself at full rate); the limits
            // 0.05 / 0.12 m/s sit above that floor and far below the slide a wrong root path gives
            // (0.2-0.4 m/s in the scene before the room-fit fix). End pose from the clip's root channels.
            let ok = totals != nil && endErr <= 0.01 && dyawErr <= Float.pi / 360
                && toeTrim.count >= 30 && rmMean(toeTrim) < 0.05 && rmP90(toeTrim) < 0.12
                && toeVertex.count == legMeshes.count && legMeshes.count == 4
            if !ok { allOK = false }
            details.append("\(name)@\(rate): end dx \(String(format: "%.4f", dx)) dz \(String(format: "%.4f", dz)) (want \(String(format: "%.4f", wantTravel.x))/\(String(format: "%.4f", wantTravel.z)), err \(String(format: "%.4f", endErr)) m), yaw \(String(format: "%.4f", yawEnd)) (want \(String(format: "%.4f", wantYaw)), errDeg \(String(format: "%.2f", dyawErr * 180 / Float.pi))); toe trimmed n\(toeTrim.count) mean \(String(format: "%.4f", rmMean(toeTrim))) p90 \(String(format: "%.4f", rmP90(toeTrim))) [\(feetStr)]; toe full n\(toeFull.count) mean \(String(format: "%.4f", rmMean(toeFull))) p90 \(String(format: "%.4f", rmP90(toeFull))); paw-joint full n\(pawFull.count) mean \(String(format: "%.4f", rmMean(pawFull))) p90 \(String(format: "%.4f", rmP90(pawFull))), trimmed n\(pawTrim.count) mean \(String(format: "%.4f", rmMean(pawTrim))) p90 \(String(format: "%.4f", rmP90(pawTrim))) = \(ok)")
        }
        expect(allOK, "model root motion curve",
               "tiger at (0,ground,0) yaw 0, fade 0 (probe scale, no room to clamp): " + details.joined(separator: " | "))
    }
}
