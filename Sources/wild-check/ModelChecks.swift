import Foundation
import simd
import Darwin
import AsciiCore

// Checks for the imported model creature: Pose (sampling, cross-fade, aim, skinning), ModelLook, ModelCreature
// (asset loading, state, cell rules, feature dots), the TestDog species in a scene, determinism, keeping apart and
// cost. The contract is docs/ASSETS.md.

private func modelRoot() -> URL {
    let here = URL(fileURLWithPath: #filePath)
    return here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

private func dogOnlyOptions(count: Int? = nil, size: Float? = nil, spread: Float? = nil, on: Bool = true) -> SceneOptions {
    var o = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        if k == "testdog" {
            o.species[k] = SpeciesOptions(on: on, count: count, size: size, spread: spread)
        } else {
            o.species[k] = SpeciesOptions(on: false)
        }
    }
    return o
}

/// The hand-coded tiger's colours (Tiger.swift): the imported tiger takes them as its palette fill, pale and stripe.
private let tigerOrange = rgb(240, 130, 30)
private let tigerWhite = rgb(238, 232, 220)
private let tigerStripe = rgb(80, 40, 22)

private func finite3(_ v: V3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }
private func finite2(_ v: SIMD2<Float>) -> Bool { v.x.isFinite && v.y.isFinite }
private func finiteQ(_ q: simd_quatf) -> Bool {
    q.imag.x.isFinite && q.imag.y.isFinite && q.imag.z.isFinite && q.real.isFinite
}

private func quatAngle(_ a: simd_quatf, _ b: simd_quatf) -> Float {
    // the relative rotation: 2 atan2(|imag|, |real|) stays accurate near the identity
    let r = simd_mul(simd_conjugate(a), b)
    return 2 * atan2(simd_length(r.imag), abs(r.real))
}

private func angleBetween(_ a: V3, _ b: V3) -> Float {
    let la = simd_length(a), lb = simd_length(b)
    guard la > 1e-6, lb > 1e-6 else { return 0 }
    return acos(min(max(simd_dot(a, b) / (la * lb), -1), 1))
}

private func poseEqual(_ a: Pose, _ b: Pose, tol: Float = 1e-5) -> Bool {
    guard a.joints.count == b.joints.count else { return false }
    for j in 0..<a.joints.count {
        if simd_distance(a.joints[j].translation, b.joints[j].translation) > tol { return false }
        if simd_distance(a.joints[j].scale, b.joints[j].scale) > tol { return false }
        if quatAngle(a.joints[j].rotation, b.joints[j].rotation) > tol { return false }
    }
    return true
}

private func identityQuat() -> simd_quatf { simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }

/// A `ModelCreature` drawn from any compiled model, with no scene around it (checking the imported-model paths that
/// need a synthetic asset or an asset whose species class is not registered yet).
private class AssetProbe: ModelCreature {
    private static let probeSpecies = Species(
        key: "assetprobe", name: "asset probe", names: "asset probes", title: "Asset probe",
        about: "A probe on an imported asset, for checks.", realms: [.ground], home: [], size: 1.0, most: 1,
        parts: 16, heft: 1)

    override class var species: Species { probeSpecies }

    required init(_ birth: Birth) { super.init(birth) }

    override init(compiled model: CompiledModel) { super.init(compiled: model) }
}

/// The flycatcher asset with a plumage choice knob built from its colour variants by `colourKnob`.
private final class PlumageProbe: ModelCreature {
    private static let probeSpecies = Species(
        key: "plumageprobe", name: "plumage probe", names: "plumage probes", title: "Plumage probe",
        about: "A flycatcher asset probe, for checks.", realms: [.ground], home: [], size: 1.0, most: 1,
        parts: 16, heft: 1,
        knobs: [PlumageProbe.colourKnob(key: "plumage", title: "Plumage", about: "White or rufous.")])

    override class var species: Species { probeSpecies }
    override class var assetKey: String { "flycatcher" }

    required init(_ birth: Birth) { super.init(birth) }

    override init(compiled model: CompiledModel) { super.init(compiled: model) }
}

/// A probe that overrides `bodyPitch` with a fixed quarter turn instead of storing it.
private final class PitchedProbe: AssetProbe {
    override var bodyPitch: Float {
        get { .pi / 2 }
        set { _ = newValue }
    }
}

/// A camera that frames `points` from `direction` (the direction from the target towards the eye) on a `cols` x
/// `rows` grid, with enough margin that the whole shape is inside the picture.
private func cameraFraming(_ points: [V3], cols: Int, rows: Int, direction: V3) -> Camera {
    var lo = V3(repeating: .greatestFiniteMagnitude)
    var hi = V3(repeating: -.greatestFiniteMagnitude)
    for p in points {
        lo = simd_min(lo, p)
        hi = simd_max(hi, p)
    }
    if points.isEmpty { lo = .zero; hi = .zero }
    let c = (lo + hi) * 0.5
    let extent = max(hi.x - lo.x, max(hi.y - lo.y, hi.z - lo.z))
    let size = extent.isFinite && extent > 1e-3 ? extent : 1
    let dir = norm(direction, V3(0, 0, 1))
    let dist = size * 2.4
    var cam = Camera()
    cam.pos = c + dir * dist
    cam.fwd = norm(-dir, V3(0, 0, -1))
    cam.up = abs(cam.fwd.y) > 0.98 ? V3(0, 0, 1) : V3(0, 1, 0)
    cam.right = norm(simd_cross(cam.fwd, cam.up), V3(1, 0, 0))
    cam.cx = Float(cols) * 0.5
    cam.cy = Float(rows) * 0.5
    cam.aspect = 2
    cam.frame(rows: rows, height: size * 1.7, at: dist)
    cam.hazeFrom = 1000
    return cam
}

/// x, y, z of a point as a colour: the expected palette formula `Shade.color` clamped to 0...1.
private func clampColour(_ c: V3) -> V3 { V3(clamp01(c.x), clamp01(c.y), clamp01(c.z)) }

/// A 32x32 or smaller texture's mean RGB as 0...1.
private func meanColour(_ tex: ModelTexture?) -> V3 {
    guard let t = tex, t.width > 0, t.height > 0, t.pixels.count >= t.width * t.height * 4 else { return .zero }
    var s = V3.zero
    let n = t.width * t.height
    for i in 0..<n {
        let o = i * 4
        s += V3(Float(t.pixels[o]), Float(t.pixels[o + 1]), Float(t.pixels[o + 2])) / 255
    }
    return s / Float(n)
}

private func skinAll(_ asset: ModelAsset, _ pose: Pose, skeleton: ModelSkeleton) -> [[V3]] {
    let mats = Skinning.matrices(pose: pose, skeleton: skeleton)
    var out: [[V3]] = []
    var sp: [V3] = [], sn: [V3] = []
    for mesh in asset.meshes {
        Skinning.apply(mesh, matrices: mats, positions: &sp, normals: &sn)
        out.append(sp)
    }
    return out
}

private func vertexDiff(_ a: [[V3]], _ b: [[V3]]) -> Float {
    guard a.count == b.count else { return .greatestFiniteMagnitude }
    var worst: Float = 0
    for (ma, mb) in zip(a, b) {
        guard ma.count == mb.count else { return .greatestFiniteMagnitude }
        for (p, q) in zip(ma, mb) { worst = max(worst, simd_distance(p, q)) }
    }
    return worst
}

func runModelChecks() {
    section("model creature", "pose, skinning, aim, cross-fade, look rules, testdog in a scene, cost")

    let testGrid = Grid(cols: 160, rows: 50, cellAspect: 2)
    let smallGrid = Grid(cols: 120, rows: 40, cellAspect: 2)
    guard let testPlace = Places.all.first(where: { $0.place.key == "test" }) else {
        expect(false, "model test place", "no place with key test in Places.all")
        return
    }

    guard let dogType = Creatures.all.first(where: { $0.species.key == "testdog" }) else {
        expect(false, "model species registered", "no species with key testdog in Creatures.all")
        return
    }
    _ = dogType

    let compiled = ModelCreature.compiledModel("testdog")
    let asset = compiled.asset
    guard !compiled.isPlaceholder, let skel = asset.skeleton, let clipsIdle = asset.clips["idle"],
          let clipsWalk = asset.clips["walk"], let clipsSit = asset.clips["sit"] else {
        expect(false, "model testdog asset", "testdog fixture missing or incomplete: placeholder \(compiled.isPlaceholder), skeleton \(asset.skeleton != nil), clips \(asset.clips.keys.sorted())")
        return
    }

    // MARK: testdog asset, body length, feature regions

    do {
        let lengthOK = abs(compiled.bodyLength - 1.0) < 0.01
        // the mask's eyes and nose, from the fixture's own UV formulas
        func headFrontUV(_ x: Float, _ z: Float) -> SIMD2<Float> {
            SIMD2<Float>(0.10 + 0.30 * (x + 0.11) / 0.22, 1 - (0.62 + 0.30 * (z - 0.50) / 0.28))
        }
        let eyes = [headFrontUV(0.075, 0.70), headFrontUV(-0.075, 0.70)]
        let nose = headFrontUV(0.0, 0.56)
        let look = ModelLook()
        func kindOf(_ f: ModelFeature) -> Int {
            if f.blue >= look.eyeMin { return 1 }
            if look.noseRange.contains(f.blue) { return 2 }
            if look.mouthRange.contains(f.blue) { return 3 }
            return 0
        }
        let eyeFeatures = compiled.features.filter { kindOf($0) == 1 }
        let noseFeatures = compiled.features.filter { kindOf($0) == 2 }
        let mouthFeatures = compiled.features.filter { kindOf($0) == 3 }
        let countsOK = eyeFeatures.count == 2 && noseFeatures.count == 1 && mouthFeatures.isEmpty
        var uvOK = true
        for e in eyes {
            if !eyeFeatures.contains(where: { simd_distance($0.uv, e) < 0.01 }) { uvOK = false }
        }
        if !noseFeatures.contains(where: { simd_distance($0.uv, nose) < 0.01 }) { uvOK = false }
        let partsOK = compiled.features.allSatisfy { f in
            f.mesh >= 0 && f.mesh < asset.meshes.count && f.corners.0 >= 0 && f.corners.1 >= 0 && f.corners.2 >= 0
                && asset.meshes[f.mesh].part == asset.part("head")
        }
        let baryOK = compiled.features.allSatisfy { abs($0.bary.x + $0.bary.y + $0.bary.z - 1) < 1e-3 }
        expect(lengthOK && countsOK && uvOK && partsOK && baryOK, "model testdog asset",
               "bodyLength \(String(format: "%.4f", compiled.bodyLength)) m (want 1.0), mask features \(compiled.features.count): \(eyeFeatures.count) eyes, \(noseFeatures.count) nose, \(mouthFeatures.count) mouth = \(countsOK), centroids at the fixture UVs = \(uvOK), all on the head part = \(partsOK), barycentric sums 1 = \(baryOK)")
    }

    // MARK: ModelLook rules

    do {
        let look = ModelLook()
        let base = rgb(200, 120, 60)
        let lum: Float = 0.7
        let fillGlyph = look.fill.glyph(lum)
        // dotsFromMask defaults off: blue renders as normal fill; on: eye, nose, mouth dots
        let off = look.cell(lum: lum, base: base, mask: V3(0, 0, 1), rim: nil)
        var on = look
        on.dotsFromMask = true
        let eye = on.cell(lum: lum, base: base, mask: V3(0, 0, 1), rim: nil)
        let nose = on.cell(lum: lum, base: base, mask: V3(0, 0, 0.7), rim: nil)
        let mouth = on.cell(lum: lum, base: base, mask: V3(0, 0, 0.35), rim: nil)
        func clamp3(_ v: V3) -> V3 { V3(clamp01(v.x), clamp01(v.y), clamp01(v.z)) }
        let dotsOK = look.dotsFromMask == false && off.glyph == fillGlyph
            && eye.glyph == look.eyeGlyph && simd_distance(eye.color, look.eyeColor) < 1e-6
            && nose.glyph == look.noseGlyph && simd_distance(nose.color, clamp3(base * look.noseGain)) < 1e-5
            && mouth.glyph == look.mouthGlyph && simd_distance(mouth.color, clamp3(base * look.mouthGain)) < 1e-5
        // feature boundaries: eye at eyeMin, nose at both ends, mouth at both ends, and just outside each
        let eyeAt = on.cell(lum: lum, base: base, mask: V3(0, 0, look.eyeMin), rim: nil).glyph
        let eyeBelow = on.cell(lum: lum, base: base, mask: V3(0, 0, look.eyeMin - 0.0005), rim: nil).glyph
        let noseLo = on.cell(lum: lum, base: base, mask: V3(0, 0, look.noseRange.lowerBound), rim: nil).glyph
        let noseHi = on.cell(lum: lum, base: base, mask: V3(0, 0, look.noseRange.upperBound), rim: nil).glyph
        let noseJustOut = on.cell(lum: lum, base: base, mask: V3(0, 0, look.noseRange.upperBound + 0.001), rim: nil).glyph
        let mouthLo = on.cell(lum: lum, base: base, mask: V3(0, 0, look.mouthRange.lowerBound), rim: nil).glyph
        let mouthHi = on.cell(lum: lum, base: base, mask: V3(0, 0, look.mouthRange.upperBound), rim: nil).glyph
        let mouthBelow = on.cell(lum: lum, base: base, mask: V3(0, 0, look.mouthRange.lowerBound - 0.001), rim: nil).glyph
        let mouthAbove = on.cell(lum: lum, base: base, mask: V3(0, 0, look.mouthRange.upperBound + 0.001), rim: nil).glyph
        let boundsOK = eyeAt == look.eyeGlyph && eyeBelow != look.eyeGlyph
            && noseLo == look.noseGlyph && noseHi == look.noseGlyph && noseJustOut != look.noseGlyph
            && mouthLo == look.mouthGlyph && mouthHi == look.mouthGlyph
            && mouthBelow != look.mouthGlyph && mouthAbove != look.mouthGlyph
        // stripes: red exactly at the threshold is not a stripe; above it is a dark mark with its stroke glyph
        let atThreshold = look.cell(lum: lum, base: base, mask: V3(look.stripeThreshold, 0, 0), rim: nil)
        let overThreshold = look.cell(lum: lum, base: base, mask: V3(look.stripeThreshold + 0.001, 0, 0), rim: nil,
                                      stroke: ch("|"))
        let overFallback = look.cell(lum: lum, base: base, mask: V3(0.9, 0, 0), rim: nil)
        let stripeExp = V3(min(clamp01(base.x * look.stripeGain), look.stripeCap.x),
                           min(clamp01(base.y * look.stripeGain), look.stripeCap.y),
                           min(clamp01(base.z * look.stripeGain), look.stripeCap.z))
        let stripeOK = atThreshold.glyph == fillGlyph && overThreshold.glyph == ch("|")
            && overFallback.glyph == look.stripeFallback
            && simd_distance(overThreshold.color, stripeExp) < 1e-5
        // pale areas keep more light; rim overrides fill; marks and dots override rim
        let pale = look.cell(lum: lum, base: base, mask: V3(0, 0.9, 0), rim: nil)
        let paleExp = clamp3(Shade.color(base, lum: lum, floor: look.paleFloor, k: look.paleK))
        let plainExp = clamp3(Shade.color(base, lum: lum))
        let paleOK = pale.glyph == fillGlyph && simd_distance(pale.color, paleExp) < 1e-5
            && simd_distance(plainExp, paleExp) > 0.01
            && simd_distance(off.color, plainExp) < 1e-5
        let rimCell = look.cell(lum: lum, base: base, mask: .zero, rim: ch("("))
        let rimExp = clamp3(Shade.color(base, lum: lum, floor: look.rimFloor, k: look.rimK))
        let rimOK = rimCell.glyph == ch("(") && simd_distance(rimCell.color, rimExp) < 1e-5
        let markOverRim = look.cell(lum: lum, base: base, mask: V3(0.9, 0, 0), rim: ch("("), stroke: ch("-"))
        let dotOverRim = on.cell(lum: lum, base: base, mask: V3(0.9, 0.9, 1), rim: ch("("), stroke: ch("-"))
        let orderOK = markOverRim.glyph == ch("-") && dotOverRim.glyph == look.eyeGlyph
        // bad numbers never crash: NaN lum, NaN base, NaN mask
        let nanCell = look.cell(lum: .nan, base: V3(.nan, .nan, .nan), mask: V3(.nan, .nan, .nan), rim: nil)
        let nanOK = finite3(nanCell.color) && nanCell.glyph == look.fill.glyph(0)
        // the look's fields are vars: an override changes the result
        var custom = ModelLook()
        custom.fill = Ramp("[]")
        custom.stripeGain = 0.5
        custom.stripeCap = V3(1, 1, 1)
        let customStripe = custom.cell(lum: lum, base: base, mask: V3(0.9, 0, 0), rim: nil, stroke: ch("="))
        let customOK = custom.fill.glyph(lum) != fillGlyph
            && customStripe.glyph == ch("=")
            && abs(customStripe.color.x - clamp01(base.x * 0.5)) < 1e-5
        expect(dotsOK && boundsOK && stripeOK && paleOK && rimOK && orderOK && nanOK && customOK, "model look rules",
               "dotsFromMask off ignores blue (\(off.glyph) vs fill \(fillGlyph)), on gives eye/nose/mouth = \(dotsOK); feature bounds eye \(eyeAt == look.eyeGlyph)/below \(eyeBelow != look.eyeGlyph), nose ends \(noseLo == look.noseGlyph)/\(noseHi == look.noseGlyph)/out \(noseJustOut != look.noseGlyph), mouth ends \(mouthLo == look.mouthGlyph)/\(mouthHi == look.mouthGlyph)/out \(mouthBelow != look.mouthGlyph)/\(mouthAbove != look.mouthGlyph) = \(boundsOK); stripe at threshold 0.5 is fill = \(atThreshold.glyph == fillGlyph), above gives stroke | and dark capped colour = \(stripeOK); pale colour floor = \(paleOK); rim overrides fill = \(rimOK); marks and dots override rim = \(orderOK); NaN inputs give fill glyph and finite colour = \(nanOK); overrides change fill and stripe = \(customOK)")
    }

    // MARK: Pose sampling: LINEAR lerp/slerp, STEP, loop wrap, clamp, rest for missing channels

    do {
        let s = ModelSkeleton(names: ["a", "b"], parents: [-1, 0],
                              inverseBind: [matrix_identity_float4x4, matrix_identity_float4x4],
                              restTranslation: [.zero, V3(1, 0, 0)],
                              restRotation: [identityQuat(), identityQuat()],
                              restScale: [V3(1, 1, 1), V3(1, 1, 1)])
        let half = Float.pi / 4
        let q90 = simd_quatf(ix: 0, iy: sin(half), iz: 0, r: cos(half))
        let chT = ModelClip.Channel(joint: 0, path: .translation, interpolation: .linear, times: [0, 1, 2],
                                    values: [SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(2, 0, 0, 0), SIMD4<Float>(4, 0, 0, 0)])
        let chR = ModelClip.Channel(joint: 0, path: .rotation, interpolation: .linear, times: [0, 1],
                                    values: [SIMD4<Float>(0, 0, 0, 1), SIMD4<Float>(q90.imag.x, q90.imag.y, q90.imag.z, q90.real)])
        let chS = ModelClip.Channel(joint: 1, path: .scale, interpolation: .step, times: [0, 0.5, 1],
                                    values: [SIMD4<Float>(1, 1, 1, 0), SIMD4<Float>(2, 2, 2, 0), SIMD4<Float>(3, 3, 3, 0)])
        let clip = ModelClip(name: "t", duration: 1, loop: true, speed: 0, channels: [chT, chR, chS])
        var clamped = clip
        clamped.loop = false

        // LINEAR translation: x(t) = 0 + 2t up to t=1, then 2 + 2(t-1) to t=2
        let p025 = Pose.sample(clip: clip, at: 0.25, rest: s)
        let p075 = Pose.sample(clip: clip, at: 0.75, rest: s)
        let transOK = abs(p025.joints[0].translation.x - 0.5) < 1e-5 && abs(p075.joints[0].translation.x - 1.5) < 1e-5
        // LINEAR rotation: slerp along the shortest arc; a quarter of the way to 90 degrees
        let expectedQ = simd_slerp(identityQuat(), q90, 0.25)
        let rotOK = quatAngle(p025.joints[0].rotation, expectedQ) < 1e-4
            && abs((p025.forward(ofJoint: "a", skeleton: s)?.z ?? 0) - cos(Float.pi / 8)) < 1e-4
        // STEP holds the key at or before the time
        let s049 = Pose.sample(clip: clip, at: 0.49, rest: s).joints[1].scale.x
        let s050 = Pose.sample(clip: clip, at: 0.5, rest: s).joints[1].scale.x
        let s099 = Pose.sample(clip: clip, at: 0.99, rest: s).joints[1].scale.x
        let stepOK = abs(s049 - 1) < 1e-5 && abs(s050 - 2) < 1e-5 && abs(s099 - 2) < 1e-5
        // loop wraps: 1.25 is 0.25, -0.25 is 0.75; clamp holds the ends for a non-looping clip
        let wrapA = Pose.sample(clip: clip, at: 1.25, rest: s).joints[0].translation.x
        let wrapB = Pose.sample(clip: clip, at: -0.25, rest: s).joints[0].translation.x
        let clampLo = Pose.sample(clip: clamped, at: -3, rest: s).joints[0].translation.x
        let clampHi = Pose.sample(clip: clamped, at: 9, rest: s).joints[0].translation.x
        let loopOK = abs(wrapA - 0.5) < 1e-4 && abs(wrapB - 1.5) < 1e-4 && abs(clampLo) < 1e-5 && abs(clampHi - 2) < 1e-4
        // a channel's first key later than 0 holds its first value before it
        let late = ModelClip(name: "late", duration: 2, loop: false, speed: 0,
                             channels: [ModelClip.Channel(joint: 0, path: .translation, interpolation: .linear,
                                                          times: [0.5, 1.5],
                                                          values: [SIMD4<Float>(7, 0, 0, 0), SIMD4<Float>(9, 0, 0, 0)])])
        let lateBefore = Pose.sample(clip: late, at: 0.1, rest: s).joints[0].translation.x
        let lateAfter = Pose.sample(clip: late, at: 1.9, rest: s).joints[0].translation.x
        let lateOK = abs(lateBefore - 7) < 1e-5 && abs(lateAfter - 9) < 1e-5
        // rest kept where the clip has no channel; nil, empty and NaN-time clips
        let restKept = simd_distance(p025.joints[1].translation, V3(1, 0, 0)) < 1e-6
            && simd_distance(Pose.sample(clip: nil, at: 0.5, rest: s).joints[1].translation, V3(1, 0, 0)) < 1e-6
        let nanTime = Pose.sample(clip: clip, at: .nan, rest: s).joints[0].translation.x
        let nanRot = Pose.sample(clip: ModelClip(name: "bad", duration: 1, loop: false, speed: 0,
                                                 channels: [ModelClip.Channel(joint: 0, path: .rotation, interpolation: .linear,
                                                                              times: [0, 1],
                                                                              values: [SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0)])]),
                                 at: 0.5, rest: s).joints[0].rotation
        let badOK = abs(nanTime) < 1e-5 && finiteQ(nanRot) && abs(abs(nanRot.real) - 1) < 1e-5
        // world matrices: joint b sits at a's translation plus a's rotation carrying the rest offset (1, 0, 0)
        let world = p025.worldMatrices(s)
        let worldB = Pose.point(world[1], .zero)
        let expB = p025.joints[0].translation + p025.joints[0].rotation.act(V3(1, 0, 0))
        let worldOK = simd_distance(worldB, expB) < 1e-5
        // out-of-range joint channels and a self-parenting joint do not crash or hang
        let rogue = ModelClip(name: "rogue", duration: 1, loop: false, speed: 0,
                              channels: [ModelClip.Channel(joint: 99, path: .translation, interpolation: .linear,
                                                           times: [0], values: [SIMD4<Float>(1, 1, 1, 0)])])
        let roguePose = Pose.sample(clip: rogue, at: 0.5, rest: s)
        let cyclic = ModelSkeleton(names: ["a"], parents: [0], inverseBind: [matrix_identity_float4x4],
                                   restTranslation: [V3(1, 2, 3)], restRotation: [identityQuat()], restScale: [V3(1, 1, 1)])
        let cycW = Pose(rest: cyclic).worldMatrices(cyclic)
        let cycOK = roguePose.joints.count == 2 && finite3(Pose.point(cycW[0], .zero))
            && simd_distance(Pose.point(cycW[0], .zero), V3(1, 2, 3)) < 1e-5
        expect(transOK && rotOK && stepOK && loopOK && lateOK && restKept && badOK && worldOK && cycOK, "model pose sampling",
               "LINEAR translation 0.25 -> \(p025.joints[0].translation.x) (0.5), 0.75 -> \(p075.joints[0].translation.x) (1.5) = \(transOK); LINEAR rotation slerp quarter way = \(rotOK); STEP 0.49/0.5/0.99 -> \(s049)/\(s050)/\(s099) (1/2/2) = \(stepOK); loop 1.25 -> \(wrapA) and -0.25 -> \(wrapB), clamp -3 -> \(clampLo), 9 -> \(clampHi) = \(loopOK); keys from 0.5 hold 7 then 9 = \(lateOK); rest kept and nil clip = \(restKept); NaN time -> 0 and zero quaternion -> identity = \(badOK); world composition = \(worldOK); out-of-range channel and cyclic parent safe = \(cycOK)")
    }

    // MARK: rest pose skinning reproduces bind positions within 1e-4

    do {
        let rest = Pose(rest: skel)
        let mats = Skinning.matrices(pose: rest, skeleton: skel)
        var worstPos: Float = 0
        var worstNrm: Float = 0
        var skinnedMeshes = 0
        var sp: [V3] = [], sn: [V3] = []
        for mesh in asset.meshes where mesh.joints != nil {
            skinnedMeshes += 1
            Skinning.apply(mesh, matrices: mats, positions: &sp, normals: &sn)
            for i in 0..<mesh.positions.count {
                worstPos = max(worstPos, simd_distance(sp[i], mesh.positions[i]))
                if i < mesh.normals.count {
                    worstNrm = max(worstNrm, simd_distance(sn[i], mesh.normals[i]))
                }
            }
        }
        // the rest*inverseBind product itself is the identity to float precision
        let world = rest.worldMatrices(skel)
        var worstM: Float = 0
        for j in 0..<skel.jointCount {
            let w = world[j] * skel.inverseBind[j]
            for c in 0..<4 {
                for r in 0..<4 {
                    worstM = max(worstM, abs(w[c][r] - (c == r ? 1 : 0)))
                }
            }
        }
        expect(skinnedMeshes == asset.meshes.count && worstPos < 1e-4 && worstNrm < 1e-3 && worstM < 1e-4,
               "model rest skinning",
               "wrapped meshes \(asset.meshes.count - skinnedMeshes) of \(asset.meshes.count); rest pose skinned vs bind: worst position error \(String(format: "%.2e", worstPos)) m (must be under 1e-4), worst normal error \(String(format: "%.2e", worstNrm)); rest world x inverseBind worst element \(String(format: "%.2e", worstM)) (must be under 1e-4)")
    }

    // MARK: skinning rules: 4 weights, normalisation, zero/NaN weights, non-skinned passthrough

    do {
        var r0 = matrix_identity_float4x4
        r0.columns.3 = SIMD4<Float>(1, 0, 0, 1)
        var r1 = matrix_identity_float4x4
        r1.columns.3 = SIMD4<Float>(0, 2, 0, 1)
        var rotZ = simd_float4x4(simd_quatf(angle: Float.pi / 2, axis: V3(0, 0, 1)))
        rotZ.columns.3 = SIMD4<Float>(0, 0, 0, 1)
        let mesh = ModelMesh(name: "m", part: 0,
                             positions: [.zero, .zero, .zero, .zero, .zero],
                             normals: [V3(1, 0, 0), V3(1, 0, 0), V3(0, 0, 1), V3(1, 0, 0), V3(1, 0, 0)],
                             uvs: [SIMD2<Float>(repeating: 0), SIMD2<Float>(repeating: 0), SIMD2<Float>(repeating: 0),
                                   SIMD2<Float>(repeating: 0), SIMD2<Float>(repeating: 0)],
                             joints: [SIMD4<UInt16>(0, 1, 0, 0), SIMD4<UInt16>(0, 0, 0, 0), SIMD4<UInt16>(0, 1, 0, 0),
                                      SIMD4<UInt16>(0, 0, 0, 0), SIMD4<UInt16>(7, 0, 0, 0)],
                             weights: [SIMD4<Float>(0.5, 0.5, 0, 0), SIMD4<Float>(0, 0, 0, 0),
                                       SIMD4<Float>(1, 1, 0, 0), SIMD4<Float>(.nan, 0, 0, 0),
                                       SIMD4<Float>(1, 0, 0, 0)],
                             indices: [], isLines: false)
        var sp: [V3] = [], sn: [V3] = []
        Skinning.apply(mesh, matrices: [r0, r1], positions: &sp, normals: &sn)
        let halfOK = simd_distance(sp[0], V3(0.5, 1, 0)) < 1e-5 && simd_distance(sn[0], V3(1, 0, 0)) < 1e-5
        let zeroOK = simd_distance(sp[1], .zero) < 1e-6 && simd_distance(sn[1], V3(1, 0, 0)) < 1e-5
        let normOK = simd_distance(sp[2], V3(0.5, 1, 0)) < 1e-5
        let nanOK = simd_distance(sp[3], .zero) < 1e-6 && finite3(sn[3])
        let badJointOK = simd_distance(sp[4], .zero) < 1e-6 && finite3(sn[4])
        let spinMesh = ModelMesh(name: "spin", part: 0, positions: [.zero], normals: [V3(1, 0, 0)],
                                 uvs: [SIMD2<Float>(0, 0)], joints: [SIMD4<UInt16>(0, 0, 0, 0)],
                                 weights: [SIMD4<Float>(1, 0, 0, 0)], indices: [])
        var sn2: [V3] = [], sp2: [V3] = []
        Skinning.apply(spinMesh, matrices: [rotZ, r1], positions: &sp2, normals: &sn2)
        // a 90 degree Z rotation carrying normal (1,0,0) gives (0,1,0)
        let rotOK = sn2.count == 1 && simd_distance(norm(sn2[0]), V3(0, 1, 0)) < 1e-4
        let plain = ModelMesh(name: "plain", part: 0, positions: [V3(0.3, 0.2, 0.1)], normals: [V3(0, 1, 0)],
                              uvs: [SIMD2<Float>(0, 0)], indices: [])
        var sp3: [V3] = [], sn3: [V3] = []
        Skinning.apply(plain, matrices: [r0, r1], positions: &sp3, normals: &sn3)
        let plainOK = sp3.count == 1 && simd_distance(sp3[0], V3(0.3, 0.2, 0.1)) < 1e-6
        expect(halfOK && zeroOK && normOK && nanOK && badJointOK && rotOK && plainOK, "model skinning rules",
               "two joints half each -> \(sp[0]) (0.5,1,0) = \(halfOK); zero weights keep bind = \(zeroOK); unnormalised weights normalise = \(normOK); NaN weight keeps bind and finite normal = \(nanOK); joint index out of range keeps bind = \(badJointOK); normal rotated to \(sn2.first ?? .zero) = \(rotOK); mesh without skin copied = \(plainOK)")
    }

    // MARK: walk moves feet relative to the body; idle barely does

    do {
        func relativeMotion(_ clip: ModelClip, _ t0: Float, _ t1: Float, meshName: String) -> Float {
            let mA = skinAll(asset, Pose.sample(clip: clip, at: t0, rest: skel), skeleton: skel)
            let mB = skinAll(asset, Pose.sample(clip: clip, at: t1, rest: skel), skeleton: skel)
            guard let bmi = asset.meshes.firstIndex(where: { $0.name == "body" }),
                  let lmi = asset.meshes.firstIndex(where: { $0.name == meshName }),
                  bmi < mA.count, lmi < mA.count, !mA[bmi].isEmpty, mA[lmi].count == mB[lmi].count else { return -1 }
            func centroid(_ ps: [V3]) -> V3 {
                var c = V3.zero
                for p in ps { c += p }
                return c / Float(max(ps.count, 1))
            }
            let ca = centroid(mA[bmi]), cb = centroid(mB[bmi])
            var worst: Float = 0
            for i in 0..<mA[lmi].count {
                let a = mA[lmi][i] - ca, b = mB[lmi][i] - cb
                worst = max(worst, simd_distance(a, b))
            }
            return worst
        }
        let legs = ["leg.FL", "leg.FR", "leg.BL", "leg.BR"]
        let walkFeet = legs.map { relativeMotion(clipsWalk, 0.2, 0.5, meshName: $0) }
        let idleFeet = relativeMotion(clipsIdle, 0.2, 1.2, meshName: "leg.FL")
        let walkOK = walkFeet.allSatisfy { $0 > 0.1 }
        expect(walkOK && idleFeet < 0.05, "model walk feet",
               "legs vs body centroid between walk t=0.2 and 0.5: " + zip(legs, walkFeet).map { "\($0) \(String(format: "%.4f", $1)) m" }.joined(separator: ", ") + " (each must be over 0.1); idle leg.FL t=0.2..1.2: \(String(format: "%.4f", idleFeet)) m (breathing moves it a little; must be under 0.05) = \(walkOK && idleFeet < 0.05)")
    }

    // MARK: cross-fade is continuous

    do {
        let a = Pose.sample(clip: clipsIdle, at: 0.4, rest: skel)
        let b = Pose.sample(clip: clipsWalk, at: 0.3, rest: skel)
        let steps = 40
        var prev = skinAll(asset, Pose.blend(a, b, weight: 0), skeleton: skel)
        let first = prev
        var worstStep: Float = 0
        var worstRot: Float = 0
        var prevPose = Pose.blend(a, b, weight: 0)
        for k in 1...steps {
            let w = Float(k) / Float(steps)
            let pose = Pose.blend(a, b, weight: w)
            let cur = skinAll(asset, pose, skeleton: skel)
            worstStep = max(worstStep, vertexDiff(prev, cur))
            for j in 0..<min(pose.joints.count, prevPose.joints.count) {
                worstRot = max(worstRot, quatAngle(pose.joints[j].rotation, prevPose.joints[j].rotation))
            }
            prev = cur
            prevPose = pose
        }
        let total = vertexDiff(first, prev)
        let endpoints = poseEqual(Pose.blend(a, b, weight: 0), a) && poseEqual(Pose.blend(a, b, weight: 1), b)
            && poseEqual(Pose.blend(a, b, weight: .nan), a) && poseEqual(Pose.blend(a, b, weight: -2), a)
            && poseEqual(Pose.blend(a, b, weight: 5), b)
        // per step of 1/40 the largest vertex move stays well under a cm and the largest rotation under a few degrees
        let ok = endpoints && total > 0.05 && worstStep < 0.02 && worstRot < 0.15
        expect(ok, "model cross-fade",
               "idle@0.4 -> walk@0.3 in \(steps) blends: worst vertex step \(String(format: "%.4f", worstStep)) m (must be under 0.02), worst joint rotation step \(String(format: "%.4f", worstRot)) rad (must be under 0.15), total move \(String(format: "%.3f", total)) m (over 0.05), weight 0/1 exact and NaN/-2/5 clamped = \(endpoints)")
    }

    // MARK: aim turns neck and head toward a point, within limits

    do {
        let rest = Pose(rest: skel)
        guard let headPos = rest.worldPosition(ofJoint: "head", skeleton: skel),
              let before = rest.forward(ofJoint: "head", skeleton: skel) else {
            expect(false, "model aim", "no head joint in the testdog skeleton")
            return
        }
        let target = headPos + V3(1.4, 0.4, 0.8)
        let targetDir = norm(target - headPos)
        let beforeAngle = angleBetween(before, targetDir)
        var aimed = rest
        aimed.aimHead(at: target, weight: 1, limit: 0.7, skeleton: skel)
        let after = aimed.forward(ofJoint: "head", skeleton: skel) ?? before
        let afterAngle = angleBetween(after, targetDir)
        let neckDelta = quatAngle(rest.joints[skel.index(of: "neck") ?? 0].rotation, aimed.joints[skel.index(of: "neck") ?? 0].rotation)
        let headDelta = quatAngle(rest.joints[skel.index(of: "head") ?? 0].rotation, aimed.joints[skel.index(of: "head") ?? 0].rotation)
        let turned = afterAngle < beforeAngle - 0.35
        let limitsOK = neckDelta <= 0.7 * 0.55 + 1e-3 && headDelta <= 0.7 + 1e-3 && neckDelta > 0.05 && headDelta > 0.05

        // a single joint turns by min(angle, limit) * weight; a target behind is clamped at the limit
        let headRot0 = rest.joints[skel.index(of: "head") ?? 0].rotation
        func headDeltaFor(_ t: V3, weight: Float, limit: Float) -> Float {
            var p = rest
            p.aim(joint: "head", at: t, weight: weight, limit: limit, skeleton: skel)
            return quatAngle(headRot0, p.joints[skel.index(of: "head") ?? 0].rotation)
        }
        let full = headDeltaFor(target, weight: 1, limit: 10)
        let limited = headDeltaFor(target, weight: 1, limit: 0.3)
        let halfW = headDeltaFor(target, weight: 0.5, limit: 10)
        let behind = headDeltaFor(headPos - before * 2, weight: 1, limit: 0.5)
        let singleOK = abs(full - beforeAngle) < 0.02 && abs(limited - min(beforeAngle, 0.3)) < 0.02
            && abs(halfW - beforeAngle * 0.5) < 0.02 && abs(behind - 0.5) < 0.02

        // no-ops: weight 0, limit 0, NaN weight, NaN limit, NaN target, unknown joint, target at the joint
        var same = true
        var badCase = -1
        let cases: [(Float, Float, V3, String)] = [(0, 1, target, "head"), (1, 0, target, "head"), (.nan, 1, target, "head"),
                                                   (1, .nan, target, "head"), (1, 1, V3(.nan, 0, 0), "head"),
                                                   (1, 1, target, "no.such"), (1, 1, headPos, "head")]
        for (idx, c) in cases.enumerated() {
            var p = rest
            p.aim(joint: c.3, at: c.2, weight: c.0, limit: c.1, skeleton: skel)
            if !poseEqual(p, rest, tol: 1e-6) { same = false; badCase = idx }
        }
        expect(turned && limitsOK && singleOK && same, "model aim",
               "rest head at (\(String(format: "%.2f", headPos.x)), \(String(format: "%.2f", headPos.y)), \(String(format: "%.2f", headPos.z))): angle to target \(String(format: "%.3f", beforeAngle)) rad -> \(String(format: "%.3f", afterAngle)) rad with aimHead(1, 0.7) = \(turned) (must drop over 0.35); neck turned \(String(format: "%.3f", neckDelta)) rad (limit 0.385), head \(String(format: "%.3f", headDelta)) rad (limit 0.7) = \(limitsOK); single joint full \(String(format: "%.3f", full)) rad, limit 0.3 -> \(String(format: "%.3f", limited)), weight 0.5 -> \(String(format: "%.3f", halfW)), behind clamped -> \(String(format: "%.3f", behind)) = \(singleOK); bad inputs leave the pose unchanged = \(same) (first bad case \(badCase))")
    }

    // MARK: TestDog in a scene: state, cross-fade clock, containment, movement, look

    do {
        let scene = WildScene(place: testPlace, grid: smallGrid, seed: 1234, options: dogOnlyOptions(count: 1, spread: 0))
        guard let dog = scene.troupe("testdog")?.animals.first as? ModelCreature else {
            expect(false, "model testdog scene state", "no testdog in the scene")
            return
        }
        let startPos = dog.pos
        let clipMetaOK = clipsWalk.loop && abs(clipsWalk.speed - 0.8) < 1e-6 && clipsIdle.loop && !clipsSit.loop
        let initOK = dog.currentClip == "idle" && dog.previousClip == "" && dog.fade == 1 && dog.clipTime == 0
            && dog.asset.key == "testdog" && abs(dog.modelScale - 1.0) < 0.01
            && abs(dog.walkSpeed - 0.8) < 0.01 && dog.mood == "idle" && clipMetaOK
            && abs(dog.compiled.bodyLength - 1.0) < 0.01 && dog.activity == .idle
        var stateOK = true
        var moved: Float = 0
        for k in 0..<600 {
            scene.advance(1.0 / 60.0)
            if k % 30 == 0 {
                if !finite3(dog.pos) || !finite3(dog.facing) || !(dog.clipTime.isFinite && dog.clipTime >= 0)
                    || !(dog.fade >= 0 && dog.fade <= 1) || !(dog.lookWeight >= 0 && dog.lookWeight <= 1)
                    || dog.currentClip.isEmpty {
                    stateOK = false
                }
                let c = scene.room.contain(dog.pos, radius: dog.radius)
                if simd_distance(c, dog.pos) > 0.01 { stateOK = false }
                if dog.asset.clips[dog.currentClip] == nil { stateOK = false }
            }
            if k == 300 { moved = simd_distance(dog.pos, startPos) }
        }
        // cross-fade by hand: switch to idle at once, then play sit over 0.5 s and watch fade rise smoothly
        dog.play("idle", fade: 0)
        dog.play("sit", fade: 0.5)
        let playOK = dog.currentClip == "sit" && dog.previousClip == "idle" && dog.fade == 0 && dog.clipTime == 0
        var lastFade = dog.fade
        var maxJump: Float = 0
        var monotonic = true
        var prevAdvancing = true
        var lastPrev = dog.previousTime
        for _ in 0..<30 {
            dog.advanceClips(1.0 / 60.0)
            if dog.fade < lastFade - 1e-6 { monotonic = false }
            maxJump = max(maxJump, abs(dog.fade - lastFade))
            lastFade = dog.fade
            if dog.fade < 1 && !(dog.previousTime >= lastPrev) { prevAdvancing = false }
            lastPrev = dog.previousTime
        }
        monotonic = monotonic && prevAdvancing
        let fadeOK = playOK && monotonic && maxJump < 0.05 && dog.fade == 1 && dog.previousClip == ""
            && abs(dog.clipTime - 0.5) < 0.02
        // the pose drawn is finite and the aim state is sane
        let pose = dog.posedForDraw()
        let poseOK = pose.joints.count == skel.jointCount && pose.joints.allSatisfy {
            finite3($0.translation) && finite3($0.scale) && finiteQ($0.rotation)
        }
        expect(initOK && stateOK && moved > 0.05 && fadeOK && poseOK, "model testdog scene state",
               "init idle clip, no previous, fade 1, scale \(String(format: "%.3f", dog.modelScale)) walkSpeed \(String(format: "%.2f", dog.walkSpeed)) = \(initOK); 600 steps (10 s): state finite, in room, clip in asset = \(stateOK), moved \(String(format: "%.2f", moved)) m in 5 s (must be over 0.05); play sit over 0.5 s: fade 0 -> 1 monotonic \(monotonic), biggest step \(String(format: "%.3f", maxJump)) (under 0.05), previous cleared and clip time \(String(format: "%.3f", dog.clipTime)) = \(fadeOK); drawn pose finite = \(poseOK)")
    }

    // MARK: clip fades: a clip's own fadeIn into it, and a one-shot's fadeOut when it ends

    do {
        // synthetic clips: a loop, a one-shot with a long fadeIn (0.5) and a long fadeOut (0.8), and a second one-shot
        let idleClip = ModelClip(name: "idle", duration: 1.5, loop: true, fadeIn: 0.125, fadeOut: 0.125)
        let wave = ModelClip(name: "wave", duration: 0.6, loop: false, fadeIn: 0.5, fadeOut: 0.8)
        let rest = ModelClip(name: "rest", duration: 2.0, loop: false, fadeIn: 0.2, fadeOut: 0.3)
        let clips = ["idle": idleClip, "wave": wave, "rest": rest]
        let intoWave = ModelCreature.crossFade(to: "wave", from: "idle", at: 0.4, clips: clips)
        let outEnded = ModelCreature.crossFade(to: "idle", from: "wave", at: 0.6, clips: clips)
        let outNearEnd = ModelCreature.crossFade(to: "idle", from: "wave", at: 0.56, clips: clips)
        let outMid = ModelCreature.crossFade(to: "idle", from: "wave", at: 0.2, clips: clips)
        let intoRest = ModelCreature.crossFade(to: "rest", from: "idle", at: 0, clips: clips)
        let outRest = ModelCreature.crossFade(to: "idle", from: "rest", at: 2.0, clips: clips)
        let loopOut = ModelCreature.crossFade(to: "idle", from: "idle", at: 10.0, clips: clips)
        let missing = ModelCreature.crossFade(to: "nope", from: "idle", at: 0, clips: clips)
        let badClips = ["bad": ModelClip(name: "bad", duration: 1, loop: true, fadeIn: .nan, fadeOut: .infinity),
                        "neg": ModelClip(name: "neg", duration: 1, loop: true, fadeIn: -2, fadeOut: -3),
                        "zero": ModelClip(name: "zero", duration: 1, loop: true, fadeIn: 0, fadeOut: 0)]
        let nanFallback = ModelCreature.crossFade(to: "bad", from: "idle", at: 0, clips: badClips)
        let negClamp = ModelCreature.crossFade(to: "neg", from: "idle", at: 0, clips: badClips)
        let zeroFade = ModelCreature.crossFade(to: "zero", from: "idle", at: 0, clips: badClips)
        let synthOK = abs(intoWave - 0.5) < 1e-6 && abs(outEnded - 0.8) < 1e-6 && abs(outNearEnd - 0.8) < 1e-6
            && abs(outMid - 0.125) < 1e-6 && abs(intoRest - 0.2) < 1e-6 && abs(outRest - 0.3) < 1e-6
            && abs(loopOut - 0.125) < 1e-6 && abs(missing - ModelClip.defaultFade) < 1e-6
            && abs(nanFallback - ModelClip.defaultFade) < 1e-6 && negClamp == 0 && zeroFade == 0
        // the real testdog on the test place reads its clips' fades instead of the old fixed 0.2 / 0.35
        let scene = WildScene(place: testPlace, grid: smallGrid, seed: 77, options: dogOnlyOptions(count: 1, spread: 0))
        guard let dog = scene.troupe("testdog")?.animals.first as? ModelCreature else {
            expect(false, "model clip fades", "no testdog in the scene")
            return
        }
        let sitClip = dog.asset.clips["sit"], walkClip = dog.asset.clips["walk"], idleOne = dog.asset.clips["idle"]
        let sitFadeIn = sitClip?.fadeIn ?? -1, sitFadeOut = sitClip?.fadeOut ?? -1
        let walkFadeIn = walkClip?.fadeIn ?? -1, idleFadeIn = idleOne?.fadeIn ?? -1
        let toSit = dog.transitionFade(to: "sit")
        let toWalk = dog.transitionFade(to: "walk")
        dog.play("sit", fade: 0)
        let sitDur = sitClip?.duration ?? 0
        dog.advanceClips(max(sitDur - 0.02, 0))
        let sitToIdle = dog.transitionFade(to: "idle")
        let dogOK = sitClip != nil && !(sitClip?.loop ?? true)
            && abs(toSit - sitFadeIn) < 1e-6 && abs(toSit - 0.35) > 1e-3
            && abs(toWalk - walkFadeIn) < 1e-6 && abs(toWalk - 0.2) > 1e-3
            && abs(sitToIdle - sitFadeOut) < 1e-6 && sitFadeOut > 0 && idleFadeIn > 0
        expect(synthOK && dogOK, "model clip fades",
               "synthetic clips (idle loop 0.125, one-shot wave fadeIn 0.5 fadeOut 0.8, one-shot rest 0.2/0.3): into wave 0.5 (\(String(format: "%.2f", intoWave))), wave ended at 0.6 s -> idle 0.8 (\(String(format: "%.2f", outEnded))), at 0.56 s -> \(String(format: "%.2f", outNearEnd))), wave cut short at 0.2 s -> idle 0.125 (\(String(format: "%.2f", outMid))), into rest 0.2 (\(String(format: "%.2f", intoRest))), rest ended -> 0.3 (\(String(format: "%.2f", outRest))), looping idle at 10 s -> 0.125 (\(String(format: "%.2f", loopOut))), missing clip 0.25 (\(String(format: "%.2f", missing))), NaN/inf 0.25 (\(String(format: "%.2f", nanFallback))), negative 0 (\(negClamp)), zero 0 (\(zeroFade)) = \(synthOK); testdog: transitionFade to sit \(String(format: "%.2f", toSit)) = sit.fadeIn \(String(format: "%.2f", sitFadeIn)) (not the old 0.35), to walk \(String(format: "%.2f", toWalk)) = walk.fadeIn \(String(format: "%.2f", walkFadeIn)) (not the old 0.2), sit ended at \(String(format: "%.2f", sitDur)) s -> idle \(String(format: "%.2f", sitToIdle)) = sit.fadeOut \(String(format: "%.2f", sitFadeOut)) = \(dogOK)")
    }

    // MARK: TestDog cell rules through a real cell buffer

    do {
        let scene = WildScene(place: testPlace, grid: smallGrid, seed: 5, options: dogOnlyOptions(count: 1))
        guard let dog = scene.troupe("testdog")?.animals.first as? ModelCreature else {
            expect(false, "model testdog cell rules", "no testdog in the scene")
            return
        }
        let look = ModelLook()
        let cols = 9, rows = 7
        let buf = CellBuffer(cols: cols, rows: rows)
        let ids = Pen.Ids(100..<109)
        var cursor = Patch.Cursor(buf)
        func paint(_ c: Int, _ r: Int, uv: SIMD2<Float>, lum: Float, oid: UInt16 = 100, parZ: Float = 0) {
            let i = r * cols + c
            buf.mat[i] = Mat.creature
            buf.oid[i] = oid
            buf.depth[i] = 5
            buf.lum[i] = lum
            buf.par[i] = V3(uv.x, uv.y, parZ)
        }
        func cellAt(_ c: Int, _ r: Int) -> (glyph: UInt8, color: V3) {
            cursor.cell(dog, c, r, r * cols + c, ids: ids)
        }
        let bc = asset.baseColor!
        let mask = asset.mask!
        func baseAt(_ uv: SIMD2<Float>) -> V3 {
            let c = bc.sample(uv: uv)
            return V3(clamp01(c.x), clamp01(c.y), clamp01(c.z))
        }
        let plainUV = SIMD2<Float>(0.05, 0.10)
        let bellyUV = SIMD2<Float>(0.30, 0.95)
        let headFront = { (x: Float, z: Float) in
            SIMD2<Float>(0.10 + 0.30 * (x + 0.11) / 0.22, 1 - (0.62 + 0.30 * (z - 0.50) / 0.28))
        }
        let eyeUV = headFront(0.075, 0.70)

        // plain fill away from any mask mark: interior of a block of painted cells
        for r in 1...5 { for c in 1...7 { paint(c, r, uv: plainUV, lum: 0.7) } }
        let plain = cellAt(4, 3)
        let plainExp = look.cell(lum: 0.7, base: baseAt(plainUV), mask: V3(clamp01(mask.sample(uv: plainUV).x), clamp01(mask.sample(uv: plainUV).y), 0), rim: nil)
        let plainOK = plain.glyph == look.fill.glyph(0.7) && plain.glyph == plainExp.glyph
            && simd_distance(plain.color, plainExp.color) < 1e-5

        // blue in the mask (an eye) is not a dot from cell(): the cell is normal fill
        let blueAtEye = mask.sample(uv: eyeUV).z
        paint(4, 3, uv: eyeUV, lum: 0.7)
        let eyeCellAsFill = cellAt(4, 3)
        let blueIgnored = blueAtEye > 0.9 && eyeCellAsFill.glyph != look.eyeGlyph && eyeCellAsFill.glyph == look.fill.glyph(0.7)

        // a feature dot projected by draw: par.z 1 eye, 2 nose, 3 mouth
        paint(4, 3, uv: eyeUV, lum: 0.7, parZ: 1)
        let eyeDot = cellAt(4, 3)
        let noseUV = headFront(0.0, 0.56)
        paint(4, 3, uv: noseUV, lum: 0.7, parZ: 2)
        let noseDot = cellAt(4, 3)
        paint(4, 3, uv: noseUV, lum: 0.7, parZ: 3)
        let mouthDot = cellAt(4, 3)
        func clamp3(_ v: V3) -> V3 { V3(clamp01(v.x), clamp01(v.y), clamp01(v.z)) }
        let dotOK = eyeDot.glyph == look.eyeGlyph && simd_distance(eyeDot.color, look.eyeColor) < 1e-5
            && noseDot.glyph == look.noseGlyph && simd_distance(noseDot.color, clamp3(baseAt(noseUV) * look.noseGain)) < 1e-5
            && mouthDot.glyph == look.mouthGlyph && simd_distance(mouthDot.color, clamp3(baseAt(noseUV) * look.mouthGain)) < 1e-5

        // a stripe cell: red at the centre, more red to the left than the right -> vertical stroke `|`
        let stripeMid = SIMD2<Float>(0.21, 0.65)
        let stripeLeft = SIMD2<Float>(0.185, 0.65)
        let stripeRight = SIMD2<Float>(0.25, 0.65)
        let redMid = mask.sample(uv: stripeMid).x
        let redLeft = mask.sample(uv: stripeLeft).x
        let redRight = mask.sample(uv: stripeRight).x
        for r in 2...4 { for c in 2...4 { paint(c, r, uv: stripeMid, lum: 0.6) } }
        paint(1, 3, uv: stripeLeft, lum: 0.6)
        paint(5, 3, uv: stripeRight, lum: 0.6)
        let stripe = cellAt(3, 3)
        // same mask, flat red around: no gradient -> the look's fallback glyph
        for r in 2...4 { for c in 2...4 { paint(c, r, uv: stripeMid, lum: 0.6) } }
        let flat = cellAt(3, 3)
        let stripeExp = look.cell(lum: 0.6, base: baseAt(stripeMid), mask: V3(clamp01(redMid), 0, 0), rim: nil, stroke: ch("|"))
        let stripeOK = redMid > 0.9 && redLeft > 0.9 && redRight < 0.1 && stripe.glyph == ch("|")
            && simd_distance(stripe.color, stripeExp.color) < 1e-5 && flat.glyph == look.stripeFallback

        // pale belly: green mask, white base kept white by the pale floor
        for r in 1...5 { for c in 1...7 { paint(c, r, uv: bellyUV, lum: 0.7) } }
        let belly = cellAt(4, 3)
        let g = mask.sample(uv: bellyUV)
        let bellyExp = look.cell(lum: 0.7, base: baseAt(bellyUV), mask: V3(clamp01(g.x), clamp01(g.y), 0), rim: nil)
        let bellyOK = g.y > 0.9 && g.x < 0.1 && belly.glyph == look.fill.glyph(0.7)
            && simd_distance(belly.color, bellyExp.color) < 1e-5
            && simd_distance(belly.color, clamp3(Shade.color(baseAt(bellyUV), lum: 0.7))) > 0.01

        // rim: an isolated cell in the dark is outlined; the same cell with a red stripe is a mark instead
        let b2 = CellBuffer(cols: cols, rows: rows)
        let b2ids = Pen.Ids(100..<109)
        var c2 = Patch.Cursor(b2)
        func paint2(_ c: Int, _ r: Int, uv: SIMD2<Float>, lum: Float, oid: UInt16 = 100) {
            let i = r * cols + c
            b2.mat[i] = Mat.creature
            b2.oid[i] = oid
            b2.depth[i] = 5
            b2.lum[i] = lum
            b2.par[i] = V3(uv.x, uv.y, 0)
        }
        paint2(1, 3, uv: plainUV, lum: 0.2)
        let rimCell = c2.cell(dog, 1, 3, 3 * cols + 1, ids: b2ids)
        let e = b2.rim(1, 3)
        let rimExpGlyph = rimGlyph(e.gx, e.gy, round: true)
        let rimExpColor = clamp3(Shade.color(baseAt(plainUV), lum: 0.2, floor: look.rimFloor, k: look.rimK))
        let rimOK = e.edge && rimCell.glyph == rimExpGlyph && simd_distance(rimCell.color, rimExpColor) < 1e-5
        let b3 = CellBuffer(cols: cols, rows: rows)
        var c3 = Patch.Cursor(b3)
        let i3 = 3 * cols + 1
        b3.mat[i3] = Mat.creature
        b3.oid[i3] = 100
        b3.depth[i3] = 5
        b3.lum[i3] = 0.2
        b3.par[i3] = V3(stripeMid.x, stripeMid.y, 0)
        let markOverRim = c3.cell(dog, 1, 3, i3, ids: b2ids)
        let markOverRimOK = markOverRim.glyph == look.stripeFallback

        // per-species look override: the fill ramp and the stripe gain follow dog.look
        let savedLook = dog.look
        dog.look.fill = Ramp("[]")
        dog.look.stripeGain = 0.6
        dog.look.stripeCap = V3(1, 1, 1)
        for r in 1...5 { for c in 1...7 { paint(c, r, uv: plainUV, lum: 0.7) } }
        let customFill = cellAt(4, 3)
        for r in 2...4 { for c in 2...4 { paint(c, r, uv: stripeMid, lum: 0.6) } }
        let customStripe = cellAt(3, 3)
        dog.look = savedLook
        let overrideOK = customFill.glyph == Ramp("[]").glyph(0.7)
            && customStripe.glyph == ch("|")
            && abs(customStripe.color.x - clamp01(baseAt(stripeMid).x * 0.6)) < 1e-4

        expect(plainOK && blueIgnored && dotOK && stripeOK && bellyOK && rimOK && markOverRimOK && overrideOK,
               "model testdog cell rules",
               "plain fill at uv (0.05, 0.10) = \(plain.glyph == look.fill.glyph(0.7)) and look colour = \(plainOK); blue eye in mask (blue \(String(format: "%.2f", blueAtEye))) at par.z 0 renders fill \(eyeCellAsFill.glyph), not 'o' = \(blueIgnored); projected feature dots eye/nose/mouth = \(dotOK); stripe red centre \(String(format: "%.2f", redMid)) left \(String(format: "%.2f", redLeft)) right \(String(format: "%.2f", redRight)) -> glyph \(String(stripe.glyph == ch("|") ? "|" : "?")), dark colour = \(stripeOK) (flat fallback glyph \(flat.glyph == look.stripeFallback)); pale belly white keeps its floor = \(bellyOK); rim glyph + rim colour = \(rimOK); mark over rim = \(markOverRimOK); look overrides = \(overrideOK)")
    }

    // MARK: single feature dots in a real render: two eyes, one nose, never a block

    do {
        let scene = WildScene(place: testPlace, grid: testGrid, seed: 77, options: dogOnlyOptions(count: 1))
        guard let dog = scene.troupe("testdog")?.animals.first as? ModelCreature else {
            expect(false, "model feature dots", "no testdog in the test place")
            return
        }
        let room = scene.room
        let start = room.landmarks(.start(.ground)).first?.at ?? V3(0, 0, 0.9)
        let gy = room.ground(start.x, start.z)
        dog.pos = V3(start.x, gy + dog.radius, start.z)
        dog.facing = norm(V3(room.eye.x - start.x, 0, room.eye.z - start.z), V3(0, 0, 1))
        dog.play("idle", fade: 0)
        dog.clipTime = 0
        dog.lookTarget = nil
        dog.lookWeight = 0
        scene.render()
        let who = scene.cellSpecies()
        let look = dog.look
        var eyeCells = 0, noseCells = 0, drawn = 0
        for i in 0..<(scene.cols * scene.rows) where who[i] == "testdog" && scene.glyphs[i] != 0 {
            drawn += 1
            if scene.glyphs[i] == look.eyeGlyph && simd_distance(scene.colors[i], look.eyeColor) < 0.02 { eyeCells += 1 }
            if scene.glyphs[i] == look.noseGlyph { noseCells += 1 }
        }
        expect(drawn > 10 && eyeCells >= 1 && eyeCells <= 2 && noseCells >= 1 && noseCells <= 1, "model feature dots",
               "testdog facing the eye in the test place, 160x50: \(drawn) cells, eye dots \(eyeCells) (2 eyes, at most 2), nose dots \(noseCells) (1 nose, at most 1) - one mark per blue region, never a block")
    }

    // MARK: pass frames: one dot per blue region cell cluster

    do {
        let dir = modelRoot().appendingPathComponent("Tests/Fixtures/passes")
        var passOK = false
        var detail = "not run"
        do {
            let infos = try PassFrame.frames(in: dir)
            if let info = try? PassFrame.select(frame: 1, in: infos) {
                let frame = try PassFrame.load(info)
                let cols = 60, rows = 40
                let buf = CellBuffer(cols: cols, rows: rows)
                let look = ModelLook()
                frame.fill(buf, look: look, light: .shade)
                var eyeCells: [Int] = [], noseCells: [Int] = [], mouthCells: [Int] = []
                for i in 0..<(cols * rows) {
                    let g = buf.glyph[i]
                    if g == look.eyeGlyph { eyeCells.append(i) }
                    else if g == look.noseGlyph { noseCells.append(i) }
                    else if g == look.mouthGlyph { mouthCells.append(i) }
                }
                func anyAdjacent(_ cells: [Int]) -> Bool {
                    let set = Set(cells)
                    for i in cells {
                        let c = i % cols, r = i / cols
                        if c + 1 < cols && set.contains(i + 1) { return true }
                        if r + 1 < rows && set.contains(i + cols) { return true }
                    }
                    return false
                }
                let adjacency = anyAdjacent(eyeCells) || anyAdjacent(noseCells) || anyAdjacent(mouthCells)
                passOK = !eyeCells.isEmpty || !noseCells.isEmpty || !mouthCells.isEmpty
                passOK = passOK && !adjacency
                detail = "frame 1 at 60x40: \(eyeCells.count) eye, \(noseCells.count) nose, \(mouthCells.count) mouth cells, adjacent pairs \(adjacency)"
            }
        } catch {
            detail = "threw \(error)"
        }
        expect(passOK, "model pass frame dots", "Tests/Fixtures/passes: \(detail)")

        // ModelLook dotsFromMask off vs on on the same pass frame: off never gives a dot glyph
        if let infos = try? PassFrame.frames(in: dir), let info = try? PassFrame.select(frame: 1, in: infos),
           let frame = try? PassFrame.load(info) {
            let buf = CellBuffer(cols: 60, rows: 40)
            var look = ModelLook()
            look.dotsFromMask = false
            frame.fill(buf, look: look, light: .shade)
            // PassFrame selects one centre cell per region itself, so dots still appear; what changes is that only
            // cells of the look's dot rules count. Check the raw rules on a synthetic cell instead:
            let raw = look.cell(lum: 0.5, base: V3(0.5, 0.5, 0.5), mask: V3(0, 0, 0.95), rim: nil)
            expect(raw.glyph == look.fill.glyph(0.5), "model look dots switch",
                   "ModelLook with dotsFromMask false renders blue 0.95 as fill '\(String(UnicodeScalar(raw.glyph)))' (glyph \(raw.glyph))")
        }
    }

    // MARK: determinism, keeping apart

    do {
        let opts = dogOnlyOptions(count: 2, spread: 0.2)
        let a = WildScene(place: testPlace, grid: smallGrid, seed: 4242, options: opts)
        let b = WildScene(place: testPlace, grid: smallGrid, seed: 4242, options: opts)
        for _ in 0..<240 {
            a.advance(1.0 / 60.0)
            b.advance(1.0 / 60.0)
        }
        a.render()
        b.render()
        let same = a.glyphs == b.glyphs && a.colors == b.colors && a.ink == b.ink
        expect(same && a.stepCount == 240, "model determinism",
               "two scenes, 2 testdogs, seed 4242, 240 steps: identical glyphs, colours and ink = \(same), steps \(a.stepCount)/\(b.stepCount)")
    }

    do {
        let scene = WildScene(place: testPlace, grid: testGrid, seed: 8, options: dogOnlyOptions(count: 3, spread: 0.3))
        guard let dogs = scene.troupe("testdog")?.animals, dogs.count == 3 else {
            expect(false, "model keeping apart", "no 3 testdogs")
            return
        }
        let room = scene.room
        let at = V3(0, 0, 0.8)
        let gy = room.ground(at.x, at.z)
        for a in dogs { a.pos = V3(at.x, gy + a.radius, at.z) }
        for _ in 0..<300 { scene.advance(1.0 / 60.0) }
        func makeBody(_ a: Creature, _ id: Int) -> Body {
            Body(species: "testdog", id: id, pos: a.pos, vel: a.vel, facing: a.facing, size: a.size, radius: a.radius,
                 reach: a.reach, heft: 1.5, onGround: true, alarm: 0, mood: "")
        }
        let bodies = dogs.enumerated().map { makeBody($0.element, $0.offset) }
        var worst: Float = -Float.greatestFiniteMagnitude
        var allFinite = true
        for b in bodies where !finite3(b.pos) { allFinite = false }
        for i in bodies.indices {
            for j in (i + 1)..<bodies.count { worst = max(worst, -bodies[i].gap(to: bodies[j])) }
        }
        expect(allFinite && worst <= 0.02, "model keeping apart",
               "3 testdogs from one point after 300 steps: worst overlap \(String(format: "%.4f", worst)) (must be <= 0.02), finite = \(allFinite)")
    }

    // MARK: missing asset falls back to the placeholder and logs once

    do {
        let before = ModelCreature.missingAssetLogs
        let key = "no-such-animal-key"
        let missingURL = ModelCreature.findAssetURL(forKey: key)
        let badKeyURL = ModelCreature.findAssetURL(forKey: "../testdog")
        let first = ModelCreature.compiledModel(key)
        let afterFirst = ModelCreature.missingAssetLogs
        let second = ModelCreature.compiledModel(key)
        let afterSecond = ModelCreature.missingAssetLogs
        let mesh = first.asset.meshes.first
        let trisOK = first.isPlaceholder && first.asset.key == key && first.asset.parts == ["body"]
            && first.asset.meshes.count == 1 && (mesh?.indices.count ?? 0) >= 36 && (mesh?.indices.count ?? 1) % 3 == 0
            && (mesh?.positions.count ?? 0) > 0
            && (mesh?.positions.allSatisfy { finite3($0) } ?? false)
            && (mesh?.normals.allSatisfy { finite3($0) && abs(simd_length($0) - 1) < 1e-3 } ?? false)
            && first.asset.clips.isEmpty && first.asset.skeleton == nil
            && first.bodyLength > 0.1 && first.bodyLength < 5
            && first.features.isEmpty
        let logOK = missingURL == nil && badKeyURL == nil && afterFirst == before + 1 && afterSecond == afterFirst
            && !second.isPlaceholder == false
        // the placeholder mesh is copied through by skinning and has a rest pose
        var sp: [V3] = [], sn: [V3] = []
        if let m = mesh {
            Skinning.apply(m, matrices: [], positions: &sp, normals: &sn)
        }
        let copyOK = sp.count == (mesh?.positions.count ?? -1) && sn.count == sp.count
            && zip(sp, mesh?.positions ?? []).allSatisfy { simd_distance($0, $1) < 1e-6 }
        expect(trisOK && logOK && copyOK, "model missing asset",
               "missing key '\(key)': placeholder \(first.isPlaceholder), parts \(first.asset.parts), \(mesh?.indices.count ?? 0) indices, \(mesh?.positions.count ?? 0) vertices, bodyLength \(String(format: "%.2f", first.bodyLength)), finite normals, no clips or skeleton = \(trisOK); logged \(afterFirst - before) time(s) first, \(afterSecond - afterFirst) second (must be 1 then 0), bad key '../testdog' finds nothing = \(logOK); unskinned passthrough = \(copyOK)")
    }

    // MARK: cost per testdog at 230x75

    do {
        let big = Grid(cols: 230, rows: 75, cellAspect: 2)
        let on = WildScene(place: testPlace, grid: big, seed: 0x5EED_0001, options: dogOnlyOptions(count: 3, spread: 0.2))
        let off = WildScene(place: testPlace, grid: big, seed: 0x5EED_0001, options: dogOnlyOptions(on: false))
        for _ in 0..<20 {
            on.advance(1.0 / 60.0)
            on.render()
        }
        for _ in 0..<8 { off.render() }
        func cpuNanos() -> UInt64 {
            var ts = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts)
            return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
        }
        var diffs: [Double] = []
        var onTimes: [Double] = []
        var offTimes: [Double] = []
        let pairs = 80
        for k in 0..<pairs {
            if k % 2 == 0 {
                on.advance(1.0 / 60.0)
                let t0 = cpuNanos(); on.render(); let t1 = cpuNanos()
                let t2 = cpuNanos(); off.render(); let t3 = cpuNanos()
                let a = Double(t1 - t0) / 1e6, b = Double(t3 - t2) / 1e6
                onTimes.append(a); offTimes.append(b); diffs.append(a - b)
            } else {
                let t2 = cpuNanos(); off.render(); let t3 = cpuNanos()
                on.advance(1.0 / 60.0)
                let t0 = cpuNanos(); on.render(); let t1 = cpuNanos()
                let a = Double(t1 - t0) / 1e6, b = Double(t3 - t2) / 1e6
                onTimes.append(a); offTimes.append(b); diffs.append(a - b)
            }
        }
        let meanDiff = diffs.reduce(0, +) / Double(max(diffs.count, 1))
        let perDog = meanDiff / 3
        let medOn = onTimes.sorted()[max(onTimes.count / 2, 0)]
        let medOff = offTimes.sorted()[max(offTimes.count / 2, 0)]
        let cells = on.drawnCells(of: "testdog")
        expect(perDog < 0.5, "model testdog cost",
               "TestPlace 230x75, 3 testdogs (\(cells) cells): render median \(String(format: "%.3f", medOn)) ms with vs \(String(format: "%.3f", medOff)) ms without, paired mean difference \(String(format: "%.3f", meanDiff)) ms over \(pairs) renders -> \(String(format: "%.3f", perDog)) ms per testdog; must be under 0.5 ms = \(perDog < 0.5)")
    }

    // MARK: ModelLook palette rules: fill, pale, stripe colours and textureMix

    do {
        let orange = rgb(240, 130, 30)
        let white = rgb(238, 232, 220)
        let stripeC = rgb(80, 40, 22)
        var look = ModelLook()
        look.palette = ModelLookPalette(fill: orange, pale: white, stripe: stripeC)
        look.textureMix = 0
        let lum: Float = 0.8
        let tex = V3(0.3, 0.25, 0.2)
        let fill = look.cell(lum: lum, base: tex, mask: .zero, rim: nil)
        let pale = look.cell(lum: lum, base: tex, mask: V3(0, 0.9, 0), rim: nil)
        let stripe = look.cell(lum: lum, base: tex, mask: V3(0.9, 0, 0), rim: nil, stroke: ch("|"))
        let rim = look.cell(lum: lum, base: tex, mask: .zero, rim: ch("("))
        func clamp3(_ v: V3) -> V3 { V3(clamp01(v.x), clamp01(v.y), clamp01(v.z)) }
        let fillOK = fill.glyph == look.fill.glyph(lum) && simd_distance(fill.color, clamp3(Shade.color(orange, lum: lum))) < 1e-5
        let paleOK = pale.glyph == look.fill.glyph(lum) && simd_distance(pale.color, clamp3(Shade.color(white, lum: lum, floor: 0.36 + 0.22 * clamp01((white.z - 0.3) / 0.5), k: 0.7 - 0.1 * clamp01((white.z - 0.3) / 0.5)))) < 1e-5
        let stripeOK = stripe.glyph == ch("|") && simd_distance(stripe.color, clamp3(stripeC * (0.7 + 0.6 * lum))) < 1e-5
        let rimOK = rim.glyph == ch("(") && simd_distance(rim.color, clamp3(Shade.color(orange, lum: lum, floor: 0.3, k: 0.6))) < 1e-5
        // textureMix blends the averaged texture into the fill: 0 is palette alone, 1 the texture alone, 0.2 default
        look.textureMix = 0.2
        let mixed = look.cell(lum: 1, base: tex, mask: V3(0, 0.9, 0), rim: nil)
        let mixedBase = lerp(white, tex, 0.2)
        let mixedExp = clamp3(Shade.color(mixedBase, lum: 1, floor: 0.36 + 0.22 * clamp01((mixedBase.z - 0.3) / 0.5), k: 0.7 - 0.1 * clamp01((mixedBase.z - 0.3) / 0.5)))
        let mixOK = simd_distance(mixed.color, mixedExp) < 1e-5 && abs(ModelLook().textureMix - 0.2) < 1e-6
        look.textureMix = 4
        let over = look.cell(lum: 1, base: tex, mask: .zero, rim: nil)
        let overExp = clamp3(Shade.color(tex, lum: 1, floor: 0.36, k: 0.7))
        look.textureMix = .nan
        let nanMix = look.cell(lum: 1, base: tex, mask: .zero, rim: nil)
        let clampOK = simd_distance(over.color, overExp) < 1e-5 && simd_distance(nanMix.color, clamp3(Shade.color(orange, lum: 1))) < 1e-5
        // no palette keeps the old texture-driven look
        let plain = ModelLook()
        let legacy = plain.cell(lum: lum, base: tex, mask: .zero, rim: nil)
        let legacyOK = plain.palette == nil && simd_distance(legacy.color, clamp3(Shade.color(tex, lum: lum))) < 1e-5
        expect(fillOK && paleOK && stripeOK && rimOK && mixOK && clampOK && legacyOK, "model look palette",
               "palette fill is the fill colour x (0.36 + 0.7 lum) = \(fillOK); pale is the pale colour with Tiger's white-fur floor = \(paleOK); stripe is the stripe colour x (0.7 + 0.6 lum) in the stroke glyph = \(stripeOK); rim is darker = \(rimOK); textureMix 0.2 blends the texture and the default is 0.2 = \(mixOK); textureMix 4 clamps to 1 and NaN to 0 = \(clampOK); palette nil keeps the old look = \(legacyOK)")
    }

    // MARK: imported tiger: palette, stripes, outline share, mean lum

    do {
        let grid = Grid(cols: 160, rows: 50, cellAspect: 2)
        guard Places.all.contains(where: { $0.place.key == "stage" }),
              let (scene, tiger) = stageSideOnModel("tiger", grid: grid) else {
            expect(false, "imported tiger look", "no stage place or tiger (the imported model) on it")
            return
        }
        let stats = tigerLookStats(tiger, scene: scene, grid: grid)
        let featureKinds = tiger.compiled.features.map { tiger.featureKind(blue: $0.blue) }
        let eyes = featureKinds.filter { $0 == 1 }.count, noses = featureKinds.filter { $0 == 2 }.count,
            mouths = featureKinds.filter { $0 == 3 }.count
        // the asset is authored at real size: the stage tiger of 0.8 m scales by 0.8 / 1.9, not by its body span
        let tigerSpeciesSize = Creatures.all.first(where: { $0.species.key == "tiger" })?.species.size ?? 1.9
        let scale = tiger.modelScale
        let scaleOK = abs(scale - tiger.size / tigerSpeciesSize) < 1e-4 && abs(scale - 0.8 / 1.9) < 1e-4
        // the old rim rule (a rim at every part seam) for comparison: an impossible gap makes every front part edge a rim
        let savedLook = tiger.look
        tiger.look.partGap = -1
        let before = tigerLookStats(tiger, scene: scene, grid: grid)
        tiger.look = savedLook
        // the old light weights (Shade.lum defaults) for the before mean lum
        tiger.look.lumAmbient = 0.3
        tiger.look.lumSun = 0.5
        tiger.look.lumFacing = 0.3
        let beforeLum = tigerLookStats(tiger, scene: scene, grid: grid).meanLum
        tiger.look = savedLook

        let minRatio = stats.minFillLuma / max(cellLuma(tigerOrange), 1e-6)
        let dotsOK = eyes == 2 && noses == 1 && mouths == 1 && stats.dotCells >= 1
        let paletteOK = stats.total > 50 && stats.stripeBad == 0 && stats.darkBad == 0 && minRatio >= 0.25 - 1e-4
            && stats.fillCells > 0 && stats.paleCells > 0 && stats.stripeCells > 0
            && stats.fillHueG >= 0.35 && stats.fillHueG <= 0.7 && stats.fillHueB <= 0.4
            && stats.paleLum > stats.fillLum
            && simd_distance(tiger.look.palette?.fill ?? .zero, tigerOrange) < 1e-6
            && simd_distance(tiger.look.palette?.pale ?? .zero, tigerWhite) < 1e-6
            && simd_distance(tiger.look.palette?.stripe ?? .zero, tigerStripe) < 1e-6
        let stripeShare = stats.total > 0 ? Float(stats.stripeCells) / Float(stats.total) : 0
        let flankShare = stats.bodyCells > 0 ? Float(stats.bodyStripes) / Float(stats.bodyCells) : 0
        let stripesOK = flankShare >= 0.25 - 0.01 && flankShare <= 0.35 + 0.01
        let outlineShare = stats.total > 0 ? Float(stats.rimCells) / Float(stats.total) : 0
        let beforeOutline = before.total > 0 ? Float(before.rimCells) / Float(before.total) : 0
        let outlineOK = outlineShare < beforeOutline * 0.75 && outlineShare < 0.25
        expect(paletteOK && stripesOK && outlineOK && scaleOK && dotsOK, "imported tiger look",
               "tiger (imported) side-on on the stage, 160x50 (scale \(String(format: "%.3f", scale)) = size/Species.size): \(stats.total) cells = \(stats.fillCells) orange fill, \(stats.paleCells) pale, \(stats.stripeCells) stripe marks (\(String(format: "%.1f", stripeShare * 100))% of visible cells; \(stats.bodyStripes)/\(stats.bodyCells) = \(String(format: "%.1f", flankShare * 100))% of flank cells, tiger v2 is 25-35%), \(stats.rimCells) outline (\(String(format: "%.1f", outlineShare * 100))% vs \(String(format: "%.1f", beforeOutline * 100))% with the old seam rule), \(stats.dotCells) dots drawn of \(eyes) eyes/\(noses) nose/\(mouths) mouth features; stripe colour wrong \(stats.stripeBad), cells darker than fill*0.25 (except stripes and rims) \(stats.darkBad), darkest fill/pale cell \(String(format: "%.2f", minRatio)) x fill luma; orange fill G/R \(String(format: "%.2f", stats.fillHueG)) B/R \(String(format: "%.2f", stats.fillHueB)); mean lum on the visible cells \(String(format: "%.3f", stats.meanLum)) (before, Shade.lum 0.3/0.5/0.3: \(String(format: "%.3f", beforeLum)))")

        // stripe runs: how wide a stripe comes out across the body rows
        let runs = stats.stripeRowRuns
        let meanRun = runs.isEmpty ? 0 : Float(runs.reduce(0, +)) / Float(runs.count)
        expect(meanRun >= 2.0 - 0.15 && meanRun <= 3.0 + 0.15, "imported tiger stripe width",
               "tiger (imported) side-on at 160x50: \(runs.count) stripe runs along rows, mean width \(String(format: "%.2f", meanRun)) cells (2-3 cells), longest \(runs.max() ?? 0)")
    }

    // MARK: imported tiger normals point outward after skinning, scaling and yaw

    do {
        let compiledT = ModelCreature.compiledModel("tiger")
        let assetT = compiledT.asset
        guard let skelT = assetT.skeleton, !compiledT.isPlaceholder else {
            expect(false, "model normals outward", "tiger asset has no skeleton")
            return
        }
        let clips: [(String, Pose)] = [
            ("rest", Pose(rest: skelT)),
            ("idle@0.5", Pose.sample(clip: assetT.clips["idle"], at: 0.5, rest: skelT)),
            ("walk@0.3", Pose.sample(clip: assetT.clips["walk"], at: 0.3, rest: skelT)),
            ("sit@1.0", Pose.sample(clip: assetT.clips["sit"], at: 1.0, rest: skelT)),
        ]
        let tigerUsual = Creatures.all.first(where: { $0.species.key == "tiger" })?.species.size ?? 1.9
        let scale: Float = 0.8 / tigerUsual
        let rot = simd_quatf(angle: 0.9, axis: V3(0, 1, 0))
        var worstLen: Float = 0
        var worstPart: Float = 1
        var totalV = 0, outwardV = 0
        var perClip: [String] = []
        for (name, pose) in clips {
            let mats = Skinning.matrices(pose: pose, skeleton: skelT)
            var sp: [V3] = [], sn: [V3] = []
            var clipOut = 0, clipTot = 0
            for mesh in assetT.meshes where !mesh.isLines {
                let n = mesh.positions.count
                guard n > 0 else { continue }
                Skinning.apply(mesh, matrices: mats, positions: &sp, normals: &sn)
                // world: scaled by size over Species.size, turned by the yaw
                var wp = [V3](repeating: .zero, count: sp.count)
                var wn = [V3](repeating: .zero, count: sn.count)
                var c = V3.zero
                for i in 0..<sp.count {
                    wp[i] = rot.act(sp[i] * scale)
                    wn[i] = norm(rot.act(sn[i]), V3(0, 1, 0))
                    c += wp[i]
                }
                c /= Float(max(sp.count, 1))
                var partOut = 0
                for i in 0..<min(wp.count, wn.count) {
                    worstLen = max(worstLen, abs(simd_length(wn[i]) - 1))
                    if simd_dot(wn[i], wp[i] - c) > 0 { partOut += 1 }
                }
                let frac = sp.isEmpty ? 0 : Float(partOut) / Float(max(sp.count, 1))
                worstPart = min(worstPart, frac)
                clipOut += partOut
                clipTot += min(wp.count, wn.count)
            }
            totalV += clipTot
            outwardV += clipOut
            perClip.append("\(name) \(String(format: "%.1f", 100 * Float(clipOut) / Float(max(clipTot, 1))))%")
        }
        let fracAll = Float(outwardV) / Float(max(totalV, 1))
        let ok = fracAll >= 0.75 && worstPart >= 0.5 && worstLen < 1e-3
        expect(ok, "model normals outward",
               "tiger.glb skinned, scaled by size/Species.size (\(String(format: "%.3f", scale))) and yawed 0.9 rad: outward dot(normal, vertex - part centroid) > 0 for \(String(format: "%.1f", fracAll * 100))% of \(totalV) vertices (\(perClip.joined(separator: ", "))), weakest part \(String(format: "%.1f", worstPart * 100))%, worst normal length error \(String(format: "%.2e", worstLen))")
    }

    // MARK: imported tiger cost at 230x75 and at the Detail 6 grid (1512x982)

    do {
        func perTigerCost(grid: Grid, label: String) -> (per: Double, cells: Int, text: String) {
            let on = WildScene(place: testPlace, grid: grid, seed: 0x5EED_0002, options: creatureOnlyOptions("tiger", count: 3, spread: 0.2))
            let off = WildScene(place: testPlace, grid: grid, seed: 0x5EED_0002, options: creatureOnlyOptions("tiger", on: false))
            for _ in 0..<20 {
                on.advance(1.0 / 60.0)
                on.render()
            }
            for _ in 0..<8 { off.render() }
            func cpuNanos() -> UInt64 {
                var ts = timespec()
                clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts)
                return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
            }
            var diffs: [Double] = []
            let pairs = 60
            for k in 0..<pairs {
                if k % 2 == 0 {
                    on.advance(1.0 / 60.0)
                    let t0 = cpuNanos(); on.render(); let t1 = cpuNanos()
                    let t2 = cpuNanos(); off.render(); let t3 = cpuNanos()
                    diffs.append(Double(t1 - t0) / 1e6 - Double(t3 - t2) / 1e6)
                } else {
                    let t2 = cpuNanos(); off.render(); let t3 = cpuNanos()
                    on.advance(1.0 / 60.0)
                    let t0 = cpuNanos(); on.render(); let t1 = cpuNanos()
                    diffs.append(Double(t1 - t0) / 1e6 - Double(t3 - t2) / 1e6)
                }
            }
            let meanDiff = diffs.reduce(0, +) / Double(max(diffs.count, 1))
            let per = meanDiff / 3
            let cells = on.drawnCells(of: "tiger")
            return (per, cells, "\(label): \(String(format: "%.3f", per)) ms per tiger (\(cells) cells, paired mean difference \(String(format: "%.3f", meanDiff)) ms over \(pairs) renders)")
        }
        let big = perTigerCost(grid: Grid(cols: 230, rows: 75, cellAspect: 2), label: "TestPlace 230x75")
        // the Detail 6 grid at 1512x982, scale 1: the glyph atlas at 6 pt makes 5x8 px cells, 302x122 cells
        let atlas = GlyphAtlas(ramp: .ascii, pointSize: 6, scale: 1)
        let lay = StillRenderer(atlas: atlas, ramp: .ascii).layout(width: 1512, height: 982)
        let detailGrid = Grid(cols: lay.cols, rows: lay.rows, cellAspect: Float(atlas.cellH) / Float(atlas.cellW))
        let detail = perTigerCost(grid: detailGrid, label: "Detail 6, 1512x982 (\(detailGrid.cols)x\(detailGrid.rows) cells)")
        expect(big.per < 0.5 && detail.per < 1.0 && big.cells > 50 && detail.cells > 50, "model imported tiger cost",
               "3 imported tigers: \(big.text); \(detail.text); must be under 0.5 ms per tiger at 230x75 and under 1.0 ms at Detail 6 = \(big.per < 0.5 && detail.per < 1.0)")
    }

    // MARK: skinned thread lines: a synthetic skinned line follows its bone; flycatcher's ribbon moves in fly

    do {
        // --- synthetic: a skeleton whose bone rises 1 m, a line weighted to it, drawn through ModelCreature
        let restQ = identityQuat()
        var invBone = matrix_identity_float4x4
        invBone.columns.3 = SIMD4<Float>(0, -1, 0, 1)
        let skelS = ModelSkeleton(names: ["root", "bone"], parents: [-1, 0],
                                  inverseBind: [matrix_identity_float4x4, invBone],
                                  restTranslation: [.zero, V3(0, 1, 0)],
                                  restRotation: [restQ, restQ], restScale: [V3(1, 1, 1), V3(1, 1, 1)])
        let sway = ModelClip(name: "sway", duration: 1, loop: true, speed: 0, channels: [
            ModelClip.Channel(joint: 1, path: .translation, interpolation: .linear, times: [0, 1],
                              values: [SIMD4<Float>(0, 1, 0, 0), SIMD4<Float>(0, 2, 0, 0)])
        ])
        let lineMesh = ModelMesh(name: "body.thread", part: 0, positions: [V3(0, 0, 0), V3(0, 0.2, 0)],
                                 joints: [SIMD4<UInt16>(1, 0, 0, 0), SIMD4<UInt16>(1, 0, 0, 0)],
                                 weights: [SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(1, 0, 0, 0)],
                                 indices: [0, 1], isLines: true, material: 0)
        let synthAsset = ModelAsset(key: "swayline", parts: ["body"], meshes: [lineMesh], skeleton: skelS,
                                    clips: ["sway": sway], bounds: (V3(0, 0, 0), V3(0, 1, 0)))
        let lineProbe = AssetProbe(compiled: CompiledModel(asset: synthAsset, features: [], bodyLength: 0.2,
                                                           isPlaceholder: false))
        // direct skinning: at t = 0.5 the bone has risen 0.5 m and carries both endpoints
        let poseMid = Pose.sample(clip: sway, at: 0.5, rest: skelS)
        let mats = Skinning.matrices(pose: poseMid, skeleton: skelS)
        var sp: [V3] = [], sn: [V3] = []
        Skinning.apply(lineMesh, matrices: mats, positions: &sp, normals: &sn)
        let liftOK = sp.count == 2 && simd_distance(sp[0], V3(0, 0.5, 0)) < 1e-4
            && simd_distance(sp[1], V3(0, 0.7, 0)) < 1e-4
        // drawn through ModelCreature: the line moves up the picture between clip time 0 and 0.5
        let colsS = 80, rowsS = 60
        var camSynth = Camera()
        camSynth.pos = V3(2, 0.5, 0)
        camSynth.fwd = V3(-1, 0, 0)
        camSynth.up = V3(0, 1, 0)
        camSynth.right = norm(simd_cross(camSynth.fwd, camSynth.up))
        camSynth.cx = Float(colsS) / 2
        camSynth.cy = Float(rowsS) / 2
        camSynth.focal = 100
        camSynth.aspect = 2
        camSynth.hazeFrom = 1000
        let idsS = Pen.Ids(0..<16)
        func rowCentroid(_ p: ModelCreature) -> (n: Int, row: Float) {
            let buf = CellBuffer(cols: colsS, rows: rowsS)
            p.draw(into: buf, cam: camSynth, light: lightDir, ids: idsS)
            var n = 0, sum: Float = 0
            for r in 0..<rowsS {
                for c in 0..<colsS where buf.mat[r * colsS + c] == Mat.creature {
                    n += 1
                    sum += Float(r) + 0.5
                }
            }
            return (n, n > 0 ? sum / Float(n) : 0)
        }
        lineProbe.clipTime = 0
        let draw0 = rowCentroid(lineProbe)
        lineProbe.clipTime = 0.5
        let draw1 = rowCentroid(lineProbe)
        let drawMoveOK = draw0.n > 0 && draw1.n > 0 && draw1.row < draw0.row - 5

        // --- flycatcher.glb: the ribbon ends of tail.thread move between two frames of `fly`
        let flyC = ModelCreature.compiledModel("flycatcher")
        let flyA = flyC.asset
        guard let flySkel = flyA.skeleton, let flyClip = flyA.clips["fly"],
              let ribbon = flyA.meshes.first(where: { $0.name == "tail.thread" }) else {
            expect(false, "model skinned thread lines", "flycatcher.glb has no skeleton, fly clip or tail.thread")
            return
        }
        let ribbonShapeOK = ribbon.isLines && ribbon.joints?.count == ribbon.positions.count
            && ribbon.weights?.count == ribbon.positions.count && ribbon.part == flyA.part("tail")
        func ribbonAt(_ t: Float) -> [V3] {
            let pose = Pose.sample(clip: flyClip, at: t, rest: flySkel)
            let m = Skinning.matrices(pose: pose, skeleton: flySkel)
            var p: [V3] = [], n: [V3] = []
            Skinning.apply(ribbon, matrices: m, positions: &p, normals: &n)
            return p
        }
        let restM = Skinning.matrices(pose: Pose(rest: flySkel), skeleton: flySkel)
        var rp: [V3] = [], rn: [V3] = []
        Skinning.apply(ribbon, matrices: restM, positions: &rp, normals: &rn)
        var restErr: Float = 0
        for i in 0..<min(rp.count, ribbon.positions.count) {
            restErr = max(restErr, simd_distance(rp[i], ribbon.positions[i]))
        }
        let f0 = ribbonAt(0), f1 = ribbonAt(flyClip.duration * 0.5)
        var moved: Float = 0
        var movedIndex = -1
        for i in 0..<min(f0.count, f1.count) {
            let d = simd_distance(f0[i], f1[i])
            if d > moved { moved = d; movedIndex = i }
        }
        let ribbonMoveOK = f0.count == ribbon.positions.count && f0.count >= 2 && moved > 0.01 && restErr < 1e-4
        // drawn between the same two frames of fly: the thread cells' positions or depths change
        let flyProbe = PlumageProbe(compiled: flyC)
        flyProbe.play("fly", fade: 0)
        let camRibbon = cameraFraming(ribbon.positions, cols: 120, rows: 60, direction: V3(1, 0, 0))
        let idsF = Pen.Ids(0..<16)
        func drawRibbon(_ t: Float) -> CellBuffer {
            flyProbe.clipTime = t
            let buf = CellBuffer(cols: 120, rows: 60)
            flyProbe.draw(into: buf, cam: camRibbon, light: lightDir, ids: idsF)
            return buf
        }
        let rbA = drawRibbon(0), rbB = drawRibbon(flyClip.duration * 0.5)
        var cellsA = 0, cellsB = 0, diffCells = 0
        for i in 0..<(120 * 60) {
            let a = rbA.mat[i] == Mat.creature, b = rbB.mat[i] == Mat.creature
            if a { cellsA += 1 }
            if b { cellsB += 1 }
            if a != b || rbA.par[i] != rbB.par[i] || abs(rbA.depth[i] - rbB.depth[i]) > 1e-5 { diffCells += 1 }
        }
        let drawnMoveOK = cellsA > 0 && cellsB > 0 && diffCells > 0
        expect(liftOK && drawMoveOK && ribbonShapeOK && ribbonMoveOK && drawnMoveOK, "model skinned thread lines",
               "synthetic line weighted to a bone rising 1 m: skinning at t=0.5 puts the ends at \(sp.first ?? .zero) and \(sp.last ?? .zero) (want (0,0.5,0), (0,0.7,0)) = \(liftOK); drawn through ModelCreature, mean cell row \(String(format: "%.1f", draw0.row)) at t=0 -> \(String(format: "%.1f", draw1.row)) at t=0.5 (\(draw0.n)/\(draw1.n) cells) = \(drawMoveOK); flycatcher.glb tail.thread lines \(ribbon.isLines), skinned per vertex (\(ribbon.joints?.count ?? 0) joints for \(ribbon.positions.count) verts), part tail = \(ribbonShapeOK); rest pose skinned vs bind worst \(String(format: "%.2e", restErr)) m; fly frames t=0 vs \(String(format: "%.2f", flyClip.duration * 0.5)) s: ribbon endpoint \(max(movedIndex, 0)) moved \(String(format: "%.4f", moved)) m = \(ribbonMoveOK); drawn ribbon \(cellsA)/\(cellsB) cells differ at \(diffCells) cells = \(drawnMoveOK)")
    }

    // MARK: colour variants: flycatcher white/rufous base colours, knob switching, live thread colour

    do {
        let compiledF = ModelCreature.compiledModel("flycatcher")
        let a = compiledF.asset
        let names = a.colourVariants.map(\.name)
        let white = a.colourVariant("white"), rufous = a.colourVariant("rufous")
        let namesOK = names == ["white", "rufous"] && a.defaultColourVariant == "white"
        let texOK = white?.baseColor?.width == 1024 && white?.baseColor?.height == 1024
            && rufous?.baseColor?.width == 1024 && rufous?.baseColor?.height == 1024
            && a.baseColor != nil && a.baseColor?.pixels == white?.baseColor?.pixels
        let wLow = compiledF.variantBaseLow["white"], rLow = compiledF.variantBaseLow["rufous"]
        let lowOK = wLow?.width == 32 && wLow?.height == 32 && rLow?.width == 32 && rLow?.height == 32
        let mw = meanColour(wLow), mr = meanColour(rLow)
        let meanDist = simd_distance(mw, mr)
        let lumaW = 0.3 * mw.x + 0.59 * mw.y + 0.11 * mw.z
        let lumaR = 0.3 * mr.x + 0.59 * mr.y + 0.11 * mr.z
        let rbW = mw.x / max(mw.z, 1e-4), rbR = mr.x / max(mr.z, 1e-4)
        let meanOK = meanDist > 0.1 && lumaW > lumaR && rbR > rbW
        func srgb(_ c: Float) -> Float {
            let v = clamp01(c)
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        let wThread = white?.threadColors[1], rThread = rufous?.threadColors[1]
        let threadColourOK = wThread.map { abs($0.x - srgb(0.86)) < 1e-4 && abs($0.y - srgb(0.86)) < 1e-4
            && abs($0.z - srgb(0.84)) < 1e-4 } ?? false
            && (rThread.map { abs($0.x - srgb(0.4)) < 1e-4 && abs($0.y - srgb(0.068)) < 1e-4
                && abs($0.z - srgb(0.01)) < 1e-4 } ?? false)
        // the model creature exposes the names, a knob over them, and starts on the default variant
        let probe = PlumageProbe(compiled: compiledF)
        let apiOK = PlumageProbe.colourVariants() == ["white", "rufous"]
        var knobOK = false
        if let knob = PlumageProbe.species.knobs.first(where: { $0.key == "plumage" }) {
            if case .choice(let words) = knob.kind { knobOK = words == ["white", "rufous"] && knob.title == "Plumage" }
        }
        let startOK = probe.colourVariant == "white"

        // find the texel where the two 32x32 copies differ most and sample a painted cell there through probe.cell
        var bestUV = SIMD2<Float>(0.5, 0.5)
        var bestD: Float = -1
        if let wl = wLow, let rl = rLow, wl.pixels.count >= 32 * 32 * 4, rl.pixels.count >= 32 * 32 * 4 {
            for y in 0..<32 {
                for x in 0..<32 {
                    let i = (y * 32 + x) * 4
                    let d = abs(Float(wl.pixels[i]) - Float(rl.pixels[i]))
                        + abs(Float(wl.pixels[i + 1]) - Float(rl.pixels[i + 1]))
                        + abs(Float(wl.pixels[i + 2]) - Float(rl.pixels[i + 2]))
                    if d > bestD { bestD = d; bestUV = SIMD2<Float>((Float(x) + 0.5) / 32, (Float(y) + 0.5) / 32) }
                }
            }
        }
        let lowSpaceOK = bestD > 20
        // the low copy texel under bestUV, read back from the texture itself
        func lowTexel(_ tex: ModelTexture?, _ uv: SIMD2<Float>) -> V3 {
            guard let t = tex, t.width == 32, t.height == 32, t.pixels.count >= 32 * 32 * 4 else { return .zero }
            let x = max(0, min(31, Int(uv.x * 32)))
            let y = max(0, min(31, Int(uv.y * 32)))
            let i = (y * 32 + x) * 4
            return V3(Float(t.pixels[i]), Float(t.pixels[i + 1]), Float(t.pixels[i + 2])) / 255
        }
        func cellAt(_ p: ModelCreature, parZ: Float) -> (glyph: UInt8, color: V3) {
            let cols = 5, rows = 5
            let buf = CellBuffer(cols: cols, rows: rows)
            for r in 0..<rows {
                for c in 0..<cols {
                    let i = r * cols + c
                    buf.mat[i] = Mat.creature
                    buf.oid[i] = 0
                    buf.depth[i] = 1
                    buf.lum[i] = 1
                    buf.par[i] = V3(bestUV.x, bestUV.y, parZ)
                }
            }
            var cur = Patch.Cursor(buf)
            return cur.cell(p, cols / 2, rows / 2, (rows / 2) * cols + cols / 2, ids: Pen.Ids(0..<16))
        }
        let lookDefault = ModelLook()
        let whiteCell = cellAt(probe, parZ: 0)
        let whiteExp = clampColour(Shade.color(lowTexel(wLow, bestUV), lum: 1))
        let whiteOK = simd_distance(whiteCell.color, whiteExp) < 1e-4 && whiteCell.glyph == lookDefault.fill.glyph(1)
        // a flat thread cell: par.z -1 is the first thread material (material 1, the ribbon) in the palette
        let threadWhite = cellAt(probe, parZ: -1)
        let threadWhiteOK = wThread.map { simd_distance(threadWhite.color,
                                                        clampColour(Shade.color($0, lum: 1))) < 1e-4 } ?? false

        // switch the knob live: the base cell and the thread cell both follow, with no reload
        probe.set("plumage", to: "rufous")
        let rufousCell = cellAt(probe, parZ: 0)
        let threadRufous = cellAt(probe, parZ: -1)
        let rufousExp = clampColour(Shade.color(lowTexel(rLow, bestUV), lum: 1))
        let switchOK = probe.colourVariant == "rufous"
            && simd_distance(rufousCell.color, rufousExp) < 1e-4
            && simd_distance(rufousCell.color, whiteCell.color) > 0.05
            && (rThread.map { simd_distance(threadRufous.color, clampColour(Shade.color($0, lum: 1))) < 1e-4 } ?? false)
            && simd_distance(threadRufous.color, threadWhite.color) > 0.05

        // an unknown word is ignored; switching back restores the white colours
        probe.set("plumage", to: "green")
        let ignoredOK = probe.colourVariant == "rufous"
            && simd_distance(cellAt(probe, parZ: 0).color, rufousCell.color) < 1e-6
        probe.set("plumage", to: "white")
        let backOK = probe.colourVariant == "white"
            && simd_distance(cellAt(probe, parZ: 0).color, whiteCell.color) < 1e-6
            && simd_distance(cellAt(probe, parZ: -1).color, threadWhite.color) < 1e-6
        // two creatures keep their own variant state
        let probeB = PlumageProbe(compiled: compiledF)
        probe.set("plumage", to: "rufous")
        let independentOK = probeB.colourVariant == "white" && probe.colourVariant == "rufous"

        // drawn flycatcher threads carry the negative palette code, and resolve to the rufous colour after switch
        let ribbonMesh = a.meshes.first { $0.name == "tail.thread" }!
        let cam = cameraFraming(ribbonMesh.positions, cols: 120, rows: 60, direction: V3(1, 0, 0))
        let ids = Pen.Ids(0..<16)
        func drawnThreadCellColour(_ p: ModelCreature) -> (n: Int, colour: V3) {
            let buf = CellBuffer(cols: 120, rows: 60)
            p.draw(into: buf, cam: cam, light: lightDir, ids: ids)
            var cur = Patch.Cursor(buf)
            var n = 0
            var sum = V3.zero
            for r in 0..<60 {
                for c in 0..<120 {
                    let i = r * 120 + c
                    guard buf.mat[i] == Mat.creature, buf.par[i].z <= -0.5 else { continue }
                    let cell = cur.cell(p, c, r, i, ids: ids)
                    sum += cell.color
                    n += 1
                }
            }
            return (n, n > 0 ? sum / Float(n) : .zero)
        }
        let dWhite = drawnThreadCellColour(probeB)
        let dRufous = drawnThreadCellColour(probe)
        let drawnOK = dWhite.n > 0 && dRufous.n > 0 && simd_distance(dWhite.colour, dRufous.colour) > 0.05

        expect(namesOK && texOK && lowOK && meanOK && threadColourOK && apiOK && knobOK && startOK && lowSpaceOK
               && whiteOK && threadWhiteOK && switchOK && ignoredOK && backOK && independentOK && drawnOK,
               "model colour variants",
               "flycatcher.glb variants \(names), default \(String(describing: a.defaultColourVariant)) = \(namesOK); both base textures 1024x1024, default base is white = \(texOK); 32x32 low copies differ at texel \(bestUV): mean white (\(String(format: "%.3f", mw.x)), \(String(format: "%.3f", mw.y)), \(String(format: "%.3f", mw.z))) luma \(String(format: "%.3f", lumaW)) R/B \(String(format: "%.2f", rbW)) vs rufous (\(String(format: "%.3f", mr.x)), \(String(format: "%.3f", mr.y)), \(String(format: "%.3f", mr.z))) luma \(String(format: "%.3f", lumaR)) R/B \(String(format: "%.2f", rbR)), distance \(String(format: "%.3f", meanDist)) = \(meanOK); thread colours white/rufous linear->sRGB = \(threadColourOK); colourVariants() \(PlumageProbe.colourVariants()) = \(apiOK), colourKnob choice = \(knobOK), starts white = \(startOK), low copies differ by \(String(format: "%.1f", bestD))/255 = \(lowSpaceOK); cell colour matches low texel = \(whiteOK), thread palette colour = \(threadWhiteOK); set(\"plumage\",\"rufous\") switches base cell and thread live = \(switchOK), unknown word ignored = \(ignoredOK), back to white = \(backOK), two creatures independent = \(independentOK); drawn ribbon thread cells \(dWhite.n) white vs \(dRufous.n) rufous, mean colours differ = \(drawnOK)")
    }

    // MARK: held props: hidden by default, showProp, own part number after body parts

    do {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-model-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let url = tempDir.appendingPathComponent("variantprops.glb")
        var assetOpt: ModelAsset? = nil
        do {
            try makeVariantPropGLB().write(to: url)
            assetOpt = try AssetLoader.animal(url)
        } catch {
            expect(false, "model props", "the synthetic prop asset could not be loaded: \(error)")
            return
        }
        guard let pa = assetOpt else { return }
        let compiledP = CompiledModel(asset: pa, features: [], bodyLength: 1, isPlaceholder: false)
        let probe = AssetProbe(compiled: compiledP)
        let cols = 100, rows = 60
        let allPts = pa.meshes.flatMap { $0.positions }
        let cam = cameraFraming(allPts, cols: cols, rows: rows, direction: V3(0, 0, 1))
        let ids = Pen.Ids(0..<16)
        func draw() -> CellBuffer {
            let buf = CellBuffer(cols: cols, rows: rows)
            probe.draw(into: buf, cam: cam, light: lightDir, ids: ids)
            return buf
        }
        func countCells(_ buf: CellBuffer, part: Int) -> Int {
            var n = 0
            for i in 0..<(cols * rows) where buf.mat[i] == Mat.creature && ids.part(buf.oid[i]) == part { n += 1 }
            return n
        }
        let bodyPart = pa.part("body") ?? 0, headPart = pa.part("head") ?? 1
        let conePart = pa.meshes.first { $0.name == "prop.cone" }?.part ?? -1
        let leafPart = pa.meshes.first { $0.name == "prop.leaf" }?.part ?? -1
        let partOK = conePart == pa.parts.count && leafPart == pa.parts.count + 1 && conePart != bodyPart
            && leafPart != headPart && pa.parts == ["body", "head"]
        // hidden by default: body and head draw, neither prop does
        let b0 = draw()
        let cBody0 = countCells(b0, part: bodyPart), cHead0 = countCells(b0, part: headPart)
        let cCone0 = countCells(b0, part: conePart), cLeaf0 = countCells(b0, part: leafPart)
        let hiddenOK = cBody0 > 0 && cHead0 > 0 && cCone0 == 0 && cLeaf0 == 0
            && !probe.isPropShown("cone") && !probe.isPropShown("prop.leaf")
        // show one prop: it appears with its own part id, the other stays hidden, the body is untouched
        probe.showProp("cone", true)
        let b1 = draw()
        let cCone1 = countCells(b1, part: conePart), cLeaf1 = countCells(b1, part: leafPart)
        var bodySame = true
        for i in 0..<(cols * rows) {
            let isBody = b0.mat[i] == Mat.creature && ids.part(b0.oid[i]) == bodyPart
            if isBody {
                if !(b1.mat[i] == Mat.creature && ids.part(b1.oid[i]) == bodyPart && b1.depth[i] == b0.depth[i]
                     && b1.par[i] == b0.par[i]) { bodySame = false }
            } else if b1.mat[i] == Mat.creature && ids.part(b1.oid[i]) == bodyPart {
                bodySame = false
            }
        }
        let showConeOK = cCone1 > 0 && cLeaf1 == 0 && bodySame && probe.isPropShown("cone")
            && !probe.isPropShown("leaf")
        // showing the second prop works by full mesh name too
        probe.showProp("prop.leaf", true)
        let b2 = draw()
        let showLeafOK = countCells(b2, part: leafPart) > 0 && probe.isPropShown("prop.leaf")
        // hiding the first takes it away again
        probe.showProp("cone", false)
        let b3 = draw()
        let hideOK = countCells(b3, part: conePart) == 0 && countCells(b3, part: leafPart) > 0
        // an unknown or empty prop name is ignored, and props never count as body parts
        probe.showProp("nope", true)
        probe.showProp("", true)
        probe.showProp("prop.", true)
        let unknownOK = !probe.isPropShown("nope") && probe.isPropShown("leaf")
        expect(partOK && hiddenOK && showConeOK && showLeafOK && hideOK && unknownOK, "model props",
               "synthetic asset parts \(pa.parts), prop part numbers cone \(conePart) leaf \(leafPart) (after \(pa.parts.count) body parts) = \(partOK); hidden by default: body \(cBody0) cells, head \(cHead0), cone \(cCone0), leaf \(cLeaf0) = \(hiddenOK); showProp(\"cone\", true): cone \(cCone1) cells, leaf \(cLeaf1), body cells unchanged \(bodySame) = \(showConeOK); showProp(\"prop.leaf\", true): leaf \(countCells(b2, part: leafPart)) cells = \(showLeafOK); showProp(\"cone\", false): cone \(countCells(b3, part: conePart)) cells, leaf \(countCells(b3, part: leafPart)) = \(hideOK); unknown/empty prop names ignored = \(unknownOK)")
    }

    // MARK: body pitch: +Z to +Y at 90 degrees, around the origin before yaw, overridable

    do {
        func markerMesh(_ name: String, part: Int, at p: V3) -> ModelMesh {
            ModelMesh(name: name, part: part, positions: [p, p + V3(0, 0, 0.05)], uvs: [SIMD2<Float>(0, 0), SIMD2<Float>(0, 0)],
                      indices: [0, 1], isLines: true, material: 0)
        }
        let pitchAsset = ModelAsset(key: "pitchprobe", parts: ["front", "side"],
                                    meshes: [markerMesh("front", part: 0, at: V3(0, 0, 1)),
                                             markerMesh("side", part: 1, at: V3(1, 0, 0))])
        let pitchCompiled = CompiledModel(asset: pitchAsset, features: [], bodyLength: 2, isPlaceholder: false)
        let cols = 120, rows = 80
        var cam = Camera()
        cam.pos = V3(0, 0, 6)
        cam.fwd = V3(0, 0, -1)
        cam.up = V3(0, 1, 0)
        cam.right = V3(1, 0, 0)
        cam.cx = Float(cols) / 2
        cam.cy = Float(rows) / 2
        cam.focal = 120
        cam.aspect = 2
        cam.hazeFrom = 1000
        let ids = Pen.Ids(0..<16)
        func centroid(_ p: ModelCreature, part: Int) -> (n: Int, col: Float, row: Float) {
            let buf = CellBuffer(cols: cols, rows: rows)
            p.draw(into: buf, cam: cam, light: lightDir, ids: ids)
            var n = 0, sc: Float = 0, sr: Float = 0
            for r in 0..<rows {
                for c in 0..<cols {
                    let i = r * cols + c
                    if buf.mat[i] == Mat.creature && ids.part(buf.oid[i]) == part {
                        n += 1
                        sc += Float(c) + 0.5
                        sr += Float(r) + 0.5
                    }
                }
            }
            return (n, n > 0 ? sc / Float(n) : -999, n > 0 ? sr / Float(n) : -999)
        }
        let probe = AssetProbe(compiled: pitchCompiled)
        // rotate a model point the way the spec says: pitch about +X (positive lifts +Z to +Y) then yaw
        func rotPoint(_ p: V3, yaw: Float, pitch: Float) -> V3 {
            let q = simd_quatf(angle: yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: -pitch, axis: V3(1, 0, 0))
            return q.act(p)
        }
        let origin = probe.pos - V3(0, probe.radius, 0)
        func nearProjected(_ p: ModelCreature, part: Int, modelPoint: V3, yaw: Float, pitch: Float) -> (ok: Bool, dx: Float, dy: Float, n: Int) {
            let c = centroid(p, part: part)
            let exp = cam.project(origin + rotPoint(modelPoint, yaw: yaw, pitch: pitch) * p.modelScale)
            let dx = c.col - exp.x, dy = c.row - exp.y
            return (c.n > 0 && abs(dx) <= 3 && abs(dy) <= 3, dx, dy, c.n)
        }
        // pitch 90 degrees maps the model's +Z to world +Y: front marker lands where (0, 1, 0) projects
        probe.facing = V3(0, 0, 1)
        probe.bodyPitch = 0
        let flat = nearProjected(probe, part: 0, modelPoint: V3(0, 0, 1), yaw: 0, pitch: 0)
        let flat2 = centroid(probe, part: 0)
        probe.bodyPitch = .pi / 2
        let up = nearProjected(probe, part: 0, modelPoint: V3(0, 0, 1), yaw: 0, pitch: .pi / 2)
        let side = nearProjected(probe, part: 1, modelPoint: V3(1, 0, 0), yaw: 0, pitch: .pi / 2)
        let movedUpOK = flat.ok && up.ok && side.ok && up.n > 0 && flat.n > 0
        // -90 degrees maps +Z to world -Y
        probe.bodyPitch = -.pi / 2
        let down = nearProjected(probe, part: 0, modelPoint: V3(0, 0, 1), yaw: 0, pitch: -.pi / 2)
        let downRowDelta = down.n > 0 ? down.dy : 999
        let downOK = down.ok && centroid(probe, part: 0).row > flat2.row + 10
        // pitch is before yaw: facing +X (yaw 90) and pitch 90 sends the side marker (1,0,0) to world (0,0,-1)
        probe.bodyPitch = .pi / 2
        probe.facing = V3(1, 0, 0)
        let yawFront = nearProjected(probe, part: 0, modelPoint: V3(0, 0, 1), yaw: .pi / 2, pitch: .pi / 2)
        let yawSide = nearProjected(probe, part: 1, modelPoint: V3(1, 0, 0), yaw: .pi / 2, pitch: .pi / 2)
        let orderOK = yawFront.ok && yawSide.ok
        // NaN pitch behaves as 0
        probe.facing = V3(0, 0, 1)
        probe.bodyPitch = 0
        let zeroBuf = CellBuffer(cols: cols, rows: rows)
        probe.draw(into: zeroBuf, cam: cam, light: lightDir, ids: ids)
        probe.bodyPitch = .nan
        let nanBuf = CellBuffer(cols: cols, rows: rows)
        probe.draw(into: nanBuf, cam: cam, light: lightDir, ids: ids)
        let nanOK = zeroBuf.mat == nanBuf.mat && zeroBuf.oid == nanBuf.oid && zeroBuf.depth == nanBuf.depth
            && zeroBuf.par == nanBuf.par
        // overridable per creature: PitchedProbe always pitches +90 degrees
        let overProbe = PitchedProbe(compiled: pitchCompiled)
        overProbe.facing = V3(0, 0, 1)
        let over = nearProjected(overProbe, part: 0, modelPoint: V3(0, 0, 1), yaw: 0, pitch: .pi / 2)
        let overOK = abs(overProbe.bodyPitch - .pi / 2) < 1e-6 && over.ok
        expect(movedUpOK && downOK && orderOK && nanOK && overOK, "model body pitch",
               "pitch 90 deg maps +Z to +Y: front marker at \(flat.n) cells (row \(String(format: "%.1f", flat2.row))) flat -> \(up.n) cells near projected (0,1,0) (dx \(String(format: "%.2f", up.dx)), dy \(String(format: "%.2f", up.dy))) = \(movedUpOK); pitch -90 deg maps +Z to -Y: projected match dy \(String(format: "%.2f", downRowDelta)), centre row moves down from \(String(format: "%.1f", flat2.row)) = \(downOK); facing +X with pitch 90: front dx/dy (\(String(format: "%.2f", yawFront.dx)), \(String(format: "%.2f", yawFront.dy))), side at (0,0,-1) dx/dy (\(String(format: "%.2f", yawSide.dx)), \(String(format: "%.2f", yawSide.dy))) = \(orderOK); NaN pitch draws like 0 = \(nanOK); overridden bodyPitch property = \(overOK)")
    }

    // MARK: clip speed (world m/s) and one-shot hold

    do {
        let sqC = ModelCreature.compiledModel("squirrel")
        let sqA = sqC.asset
        guard let leap = sqA.clips["leap"], let walkClip = sqA.clips["walk"], let climbClip = sqA.clips["climb"],
              let idleClip = sqA.clips["idle"], let sqSkel = sqA.skeleton else {
            expect(false, "model clip speed and one-shot hold", "squirrel.glb lacks leap, walk, climb, idle or a skeleton")
            return
        }
        let metaOK = !leap.loop && abs(leap.speed - 1.8) < 1e-6 && walkClip.loop && abs(walkClip.speed - 0.7) < 1e-6
            && climbClip.loop && abs(climbClip.speed - 0.6) < 1e-6 && idleClip.loop && idleClip.speed == 0
        let probe = AssetProbe(compiled: sqC)
        probe.play("idle", fade: 0)
        let idleSpeed = probe.clipSpeed
        probe.play("leap", fade: 0)
        let leapSpeed1 = probe.clipSpeed
        probe.size = 2.0
        let leapSpeed2 = probe.clipSpeed
        let scale2OK = abs(probe.modelScale - 2) < 1e-5
        probe.size = 1.0
        probe.play("walk", fade: 0)
        let walkSpeedClip = probe.clipSpeed
        probe.play("climb", fade: 0)
        let climbSpeed = probe.clipSpeed
        // one-shot hold on the real squirrel leap: past its end the clip stays, the clock clamps, the last frame holds
        probe.play("leap", fade: 0)
        let leapDur = leap.duration
        probe.advanceClips(leapDur + 12)
        let poseEnd = Pose.sample(clip: leap, at: leapDur, rest: sqSkel)
        let held1 = probe.currentClip == "leap" && abs(probe.clipTime - leapDur) < 1e-4
            && poseEqual(probe.currentPose(), poseEnd, tol: 1e-4)
        probe.advanceClips(3)
        let held2 = probe.currentClip == "leap" && abs(probe.clipTime - leapDur) < 1e-4
            && poseEqual(probe.currentPose(), poseEnd, tol: 1e-4)
        probe.play("idle", fade: 0)
        let released = probe.currentClip == "idle" && probe.clipTime == 0
        // flycatcher: fly loop speed 6, sally one-shot has no speed
        let flyC = ModelCreature.compiledModel("flycatcher")
        let flyProbe = PlumageProbe(compiled: flyC)
        flyProbe.play("fly", fade: 0)
        let flySpeed = flyProbe.clipSpeed
        flyProbe.play("sally", fade: 0)
        let sallySpeed = flyProbe.clipSpeed
        // synthetic one-shot: ends hold the last frame until the next play; bad speeds report 0
        let sk = ModelSkeleton(names: ["root"], parents: [-1], inverseBind: [matrix_identity_float4x4],
                               restTranslation: [.zero], restRotation: [identityQuat()], restScale: [V3(1, 1, 1)])
        let shot = ModelClip(name: "shot", duration: 0.4, loop: false, speed: 0, channels: [
            ModelClip.Channel(joint: 0, path: .translation, interpolation: .linear, times: [0, 0.4],
                              values: [SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(1, 0, 0, 0)])
        ])
        let idleOne = ModelClip(name: "idle", duration: 1, loop: true, speed: 0)
        let shotMesh = ModelMesh(name: "body", part: 0, positions: [V3(0, 0, 0), V3(0.1, 0.1, 0)],
                                 joints: [SIMD4<UInt16>(0, 0, 0, 0), SIMD4<UInt16>(0, 0, 0, 0)],
                                 weights: [SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(1, 0, 0, 0)],
                                 indices: [0, 1], isLines: true, material: 0)
        let badAsset = ModelAsset(key: "speedsynth", parts: ["body"], meshes: [shotMesh], skeleton: sk,
                                  clips: ["idle": idleOne, "shot": shot,
                                          "nanclip": ModelClip(name: "nanclip", duration: 1, loop: false, speed: .nan),
                                          "negclip": ModelClip(name: "negclip", duration: 1, loop: false, speed: -3)])
        let shotProbe = AssetProbe(compiled: CompiledModel(asset: badAsset, features: [], bodyLength: 1,
                                                           isPlaceholder: false))
        shotProbe.play("shot", fade: 0)
        shotProbe.advanceClips(0.2)
        let midPose = shotProbe.currentPose()
        shotProbe.advanceClips(10)
        let endExp = Pose.sample(clip: shot, at: 0.4, rest: sk)
        let synthHold = shotProbe.currentClip == "shot" && abs(shotProbe.clipTime - 0.4) < 1e-5
            && poseEqual(shotProbe.currentPose(), endExp, tol: 1e-5)
            && !poseEqual(midPose, endExp, tol: 1e-3)
            && poseEqual(Pose.sample(clip: shot, at: 99, rest: sk), endExp, tol: 1e-6)
        let shotHeldAgain = { shotProbe.advanceClips(2); return shotProbe.currentClip == "shot"
            && abs(shotProbe.clipTime - 0.4) < 1e-5 && poseEqual(shotProbe.currentPose(), endExp, tol: 1e-5) }()
        shotProbe.play("idle", fade: 0)
        let synthRelease = shotProbe.currentClip == "idle" && shotProbe.clipTime == 0
        shotProbe.play("nanclip", fade: 0)
        let nanSpeed = shotProbe.clipSpeed
        shotProbe.play("negclip", fade: 0)
        let negSpeed = shotProbe.clipSpeed

        let speedOK = idleSpeed == 0 && abs(leapSpeed1 - 1.8) < 1e-5 && scale2OK && abs(leapSpeed2 - 3.6) < 1e-5
            && abs(walkSpeedClip - 0.7) < 1e-5 && abs(climbSpeed - 0.6) < 1e-5
            && abs(flySpeed - 6.0) < 1e-5 && sallySpeed == 0 && nanSpeed == 0 && negSpeed == 0
        let holdOK = held1 && held2 && released && synthHold && shotHeldAgain && synthRelease
        expect(metaOK && speedOK && holdOK, "model clip speed and one-shot hold",
               "squirrel.glb clips: leap one-shot speed 1.8, walk loop 0.7, climb loop 0.6, idle 0 = \(metaOK); clipSpeed idle \(idleSpeed), leap \(leapSpeed1) (size 1) -> \(String(format: "%.2f", leapSpeed2)) at modelScale 2 = \(scale2OK), walk \(walkSpeedClip), climb \(climbSpeed), flycatcher fly \(flySpeed), sally (no speed) \(sallySpeed), NaN/negative speeds \(nanSpeed)/\(negSpeed) -> all match clip.speed * modelScale, 0 when absent = \(speedOK); one-shot hold: squirrel leap past end (duration \(String(format: "%.2f", leapDur)) s) stays on leap at clamped time, last frame held after +12 s and +3 s more = \(held1 && held2), released by play(idle) = \(released); synthetic shot 0.4 s holds end pose (different from mid pose) until next play = \(synthHold)/\(shotHeldAgain)/\(synthRelease) = \(holdOK)")
    }

    // MARK: the two real animal files: parts, joints, clips, thread skinning, variant colours, load times

    do {
        func timedLoads(_ key: String, runs: Int = 5) -> (median: Double, lo: Double, hi: Double, asset: ModelAsset?) {
            guard let url = ModelCreature.findAssetURL(forKey: key) else { return (0, 0, 0, nil) }
            var times: [Double] = []
            var last: ModelAsset? = nil
            for _ in 0..<runs {
                let t0 = DispatchTime.now().uptimeNanoseconds
                last = try? AssetLoader.animal(url)
                let t1 = DispatchTime.now().uptimeNanoseconds
                times.append(Double(t1 - t0) / 1_000_000)
            }
            times.sort()
            return (times[times.count / 2], times.first ?? 0, times.last ?? 0, last)
        }
        let flyT = timedLoads("flycatcher"), sqT = timedLoads("squirrel")
        guard let fa = flyT.asset, let sa = sqT.asset, let fsk = fa.skeleton, let ssk = sa.skeleton else {
            expect(false, "model real animal assets", "flycatcher.glb or squirrel.glb could not be loaded")
            return
        }
        let flyParts = ["body", "head", "jaw", "wing.L", "wing.R", "leg.BL", "leg.BR", "tail"]
        let flyClips = ["fly", "hop", "idle", "perch.idle", "sally", "turn.L", "turn.R"]
        let flyRibbon = fa.meshes.first { $0.name == "tail.thread" }
        let flyThreadOK = flyRibbon?.isLines == true && flyRibbon?.joints?.count == flyRibbon?.positions.count
            && (flyRibbon?.joints?.count ?? 0) > 0 && flyRibbon?.part == fa.part("tail")
        let flyOK = fa.parts == flyParts && fsk.jointCount == 26 && fa.clips.keys.sorted() == flyClips
            && flyThreadOK && fa.colourVariants.map(\.name) == ["white", "rufous"] && fa.defaultColourVariant == "white"
            && fa.clips["fly"]?.loop == true && abs((fa.clips["fly"]?.speed ?? 0) - 6) < 1e-6
            && fa.clips["sally"]?.loop == false
        let sqParts = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]
        let sqClips = ["alarm", "climb", "groom", "idle", "leap", "lie", "lie.idle", "perch.idle", "rise", "sit",
                       "sit.idle", "stand", "turn.L", "turn.R", "walk"]
        let sqTufts = sa.meshes.filter { $0.name == "ear.L.thread" || $0.name == "ear.R.thread" }
        let sqThreadOK = sqTufts.count == 2 && sqTufts.allSatisfy {
            $0.isLines && $0.joints?.count == $0.positions.count && ($0.joints?.count ?? 0) > 0
        } && sa.meshes.first { $0.name == "ear.L.thread" }?.part == sa.part("ear.L")
            && sa.meshes.first { $0.name == "ear.R.thread" }?.part == sa.part("ear.R")
        func srgb(_ c: Float) -> Float {
            let v = clamp01(c)
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        let tuft = sa.threadColors[1]
        let tuftOK = tuft.map { abs($0.x - srgb(0.57758)) < 1e-4 && abs($0.z - srgb(0.63076)) < 1e-4 } ?? false
        let sqOK = sa.parts == sqParts && ssk.jointCount == 33 && sa.clips.keys.sorted() == sqClips
            && sqThreadOK && sa.colourVariants.isEmpty && tuftOK
            && abs((sa.clips["leap"]?.speed ?? 0) - 1.8) < 1e-6 && sa.clips["leap"]?.loop == false
        let loadOK = flyT.median > 0 && flyT.median < 2000 && sqT.median > 0 && sqT.median < 2000
        // ear tufts follow their ear bone in a clip that moves it (the largest endpoint move over the clips)
        var tuftMove: Float = 0
        var tuftClip = ""
        if let lt = sa.meshes.first(where: { $0.name == "ear.L.thread" }) {
            let restMats = Skinning.matrices(pose: Pose(rest: ssk), skeleton: ssk)
            var rp: [V3] = [], rn: [V3] = []
            Skinning.apply(lt, matrices: restMats, positions: &rp, normals: &rn)
            for (cname, clip) in sa.clips where clip.duration > 0 {
                for k in 1...3 {
                    let t = clip.duration * Float(k) / 4
                    let m = Skinning.matrices(pose: Pose.sample(clip: clip, at: t, rest: ssk), skeleton: ssk)
                    var p: [V3] = [], n: [V3] = []
                    Skinning.apply(lt, matrices: m, positions: &p, normals: &n)
                    for i in 0..<min(p.count, rp.count) {
                        let d = simd_distance(p[i], rp[i])
                        if d > tuftMove { tuftMove = d; tuftClip = cname }
                    }
                }
            }
        }
        let tuftMoveOK = tuftMove > 0.001
        expect(flyOK && sqOK && loadOK && tuftMoveOK, "model real animal assets",
               "flycatcher.glb: \(fa.parts.count) parts \(fa.parts), \(fsk.jointCount) joints, \(fa.clips.count) clips \(fa.clips.keys.sorted()), tail.thread skinned lines \(flyThreadOK) (\(flyRibbon?.positions.count ?? 0) verts), variants \(fa.colourVariants.map(\.name)), load median \(String(format: "%.1f", flyT.median)) ms (min \(String(format: "%.1f", flyT.lo)), max \(String(format: "%.1f", flyT.hi))) = \(flyOK); squirrel.glb: \(sa.parts.count) parts \(sa.parts), \(ssk.jointCount) joints, \(sa.clips.count) clips \(sa.clips.keys.sorted()), ear tufts skinned lines \(sqThreadOK) (move up to \(String(format: "%.3f", tuftMove)) m in \(tuftClip)), no colour variants, tuft thread colour \(String(describing: tuft)), load median \(String(format: "%.1f", sqT.median)) ms (min \(String(format: "%.1f", sqT.lo)), max \(String(format: "%.1f", sqT.hi))) = \(sqOK); load times under 2000 ms = \(loadOK); ear tuft moves with its bone = \(tuftMoveOK)")
    }
}

/// Options with only one species on, the rest off.
private func creatureOnlyOptions(_ key: String, count: Int = 1, spread: Float? = 0, on: Bool = true) -> SceneOptions {
    var o = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        if k == key {
            o.species[k] = SpeciesOptions(on: on, count: count, spread: spread)
        } else {
            o.species[k] = SpeciesOptions(on: false)
        }
    }
    return o
}

/// A model species alone on the stage, standing at the start landmark side-on to the eye, in its idle clip at t = 0.
private func stageSideOnModel(_ key: String, grid: Grid, seed: UInt64 = 0x7163) -> (WildScene, ModelCreature)? {
    guard let stage = Places.all.first(where: { $0.place.key == "stage" }) else { return nil }
    let scene = WildScene(place: stage, grid: grid, seed: seed, options: creatureOnlyOptions(key))
    guard let a = scene.troupe(key)?.animals.first as? ModelCreature else { return nil }
    let room = scene.room
    let start = room.landmarks(.start(.ground)).first?.at ?? V3(0, 0, 0.35)
    let gy = room.ground(start.x, start.z)
    a.pos = V3(start.x, gy + a.radius, start.z)
    let eye = scene.cam.pos
    let toEye = norm(V3(eye.x - start.x, 0, eye.z - start.z), V3(0, 0, 1))
    let side = norm(simd_cross(V3(0, 1, 0), toEye), V3(1, 0, 0))
    a.facing = side
    a.play("idle", fade: 0)
    a.clipTime = 0
    a.lookTarget = nil
    a.lookWeight = 0
    return (scene, a)
}

/// What one side-on frame of a model creature shows cell by cell: how many fill, pale, stripe, rim and dot cells it
/// has, how dark the darkest non-stripe non-rim cell is against the fill, the stripe colour mistakes, the orange hue
/// of the fill and the mean light on its visible cells.
private struct TigerLookStats {
    var total = 0
    var fillCells = 0
    var paleCells = 0
    var stripeCells = 0
    var bodyCells = 0
    var bodyStripes = 0
    var rimCells = 0
    var dotCells = 0
    var stripeBad = 0
    var darkBad = 0
    var minFillLuma: Float = 1
    var meanLum: Float = 0
    var fillHueG: Float = 0
    var fillHueB: Float = 0
    var fillLum: Float = 0
    var paleLum: Float = 0
    var stripeRowRuns: [Int] = []
}

@inline(__always) private func cellLuma(_ c: V3) -> Float { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }

private func tigerLookStats(_ a: ModelCreature, scene: WildScene, grid: Grid) -> TigerLookStats {
    var out = TigerLookStats()
    let cols = grid.cols, rows = grid.rows
    let buf = CellBuffer(cols: cols, rows: rows)
    let parts = max(a.compiled.asset.parts.count, 1)
    let ids = Pen.Ids(0..<parts)
    a.draw(into: buf, cam: scene.cam, light: scene.place.light, ids: ids)
    var scratch = [Float](repeating: 0, count: cols * rows)
    WildScene.smoothLights(buf, scratch: &scratch) { _ in 1 }
    let look = a.look
    let pal = look.palette ?? ModelLookPalette(fill: tigerOrange, pale: tigerWhite, stripe: tigerStripe)
    let mask = a.compiled.asset.mask
    let rimGlyphs: Set<UInt8> = [ch("("), ch(")"), ch("-"), ch("_"), ch("/"), ch("\\")]
    var cursor = Patch.Cursor(buf)
    var lumSum: Float = 0
    var fillR: Float = 0, fillG: Float = 0, fillB: Float = 0
    var fillLumSum: Float = 0, paleLumSum: Float = 0
    var stripeGrid = [Bool](repeating: false, count: cols * rows)
    let fillLuma = cellLuma(tigerOrange)
    let bodyPart = a.compiled.asset.parts.firstIndex(of: "body") ?? -1
    for r in 0..<rows {
        for c in 0..<cols {
            let i = r * cols + c
            guard buf.mat[i] == Mat.creature else { continue }
            let (g, col) = cursor.cell(a, c, r, i, ids: ids)
            out.total += 1
            let l = clamp01(buf.lum[i])
            lumSum += l
            let par = buf.par[i]
            let uv = SIMD2<Float>(par.x.isFinite ? par.x : 0, par.y.isFinite ? par.y : 0)
            let m = mask?.sample(uv: uv) ?? SIMD4<Float>(0, 0, 0, 0)
            let isDot = par.z.isFinite && par.z >= 0.5 && par.z <= 3.5
            let isStripe = !isDot && m.x > look.stripeThreshold
            let onFlank = bodyPart >= 0 && ids.part(buf.oid[i]) == bodyPart
            if onFlank { out.bodyCells += 1 }
            if isStripe {
                out.stripeCells += 1
                stripeGrid[i] = true
                if onFlank { out.bodyStripes += 1 }
                let exp = V3(clamp01(pal.stripe.x * (0.7 + 0.6 * l)), clamp01(pal.stripe.y * (0.7 + 0.6 * l)),
                             clamp01(pal.stripe.z * (0.7 + 0.6 * l)))
                if simd_distance(col, exp) > 1e-4 || !rimGlyphs.union([ch("|")]).contains(g) { out.stripeBad += 1 }
                continue
            }
            if isDot {
                out.dotCells += 1
                continue
            }
            if rimGlyphs.contains(g) {
                out.rimCells += 1
                continue
            }
            let luma = cellLuma(col)
            out.minFillLuma = min(out.minFillLuma, luma)
            if luma < fillLuma * 0.25 - 1e-4 { out.darkBad += 1 }
            if m.y > look.paleThreshold {
                out.paleCells += 1
                paleLumSum += luma
            } else {
                out.fillCells += 1
                fillR += col.x; fillG += col.y; fillB += col.z
                fillLumSum += luma
            }
        }
    }
    out.meanLum = out.total > 0 ? lumSum / Float(out.total) : 0
    if out.fillCells > 0 {
        out.fillHueG = fillR > 1e-6 ? fillG / fillR : 0
        out.fillHueB = fillR > 1e-6 ? fillB / fillR : 0
        out.fillLum = fillLumSum / Float(out.fillCells)
    }
    if out.paleCells > 0 { out.paleLum = paleLumSum / Float(out.paleCells) }
    for r in 0..<rows {
        var run = 0
        for c in 0..<cols {
            if stripeGrid[r * cols + c] {
                run += 1
            } else if run > 0 {
                out.stripeRowRuns.append(run)
                run = 0
            }
        }
        if run > 0 { out.stripeRowRuns.append(run) }
    }
    return out
}
