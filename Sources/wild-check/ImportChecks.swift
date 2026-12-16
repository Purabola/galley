import Foundation
import simd
import Darwin
import CoreGraphics
import ImageIO
import AsciiCore

// Checks for the glTF 2.0 importer: the two fixtures in Tests/Fixtures, the contract in docs/ASSETS.md, and the
// malformed inputs that must throw AssetError.

func runImportChecks() {
    section("glTF import", "fixtures, contract, malformed input")

    let dogURL = fixtureURL("testdog.glb")
    let placeURL = fixtureURL("testplace.glb")
    guard FileManager.default.fileExists(atPath: dogURL.path),
          FileManager.default.fileExists(atPath: placeURL.path) else {
        expect(false, "glTF fixtures", "missing fixture files at \(dogURL.path) / \(placeURL.path)")
        return
    }

    let dog: ModelAsset?
    let place: PlaceLayout?
    do {
        dog = try AssetLoader.animal(dogURL)
        place = try AssetLoader.place(placeURL)
    } catch {
        expect(false, "glTF load", "loading the fixtures threw: \(error)")
        return
    }
    guard let asset = dog, let layout = place else { return }

    // MARK: testdog meshes

    do {
        let wantParts = ["body", "head", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]
        let partsOK = asset.parts == wantParts
        let wantMeshes = ["body", "head", "head.thread", "ear.L", "ear.R",
                          "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]
        let namesOK = asset.meshes.map(\.name) == wantMeshes
        var trisByMesh: [String: Int] = [:]
        var totalTris = 0
        var attrOK = true
        var finiteOK = true
        var indicesOK = true
        var partOK = true
        var threadOK = true
        for m in asset.meshes {
            if m.isLines {
                trisByMesh[m.name] = 0
                if m.indices.count % 2 != 0 { indicesOK = false }
                if m.part != asset.part("head") { partOK = false }
                if !(m.name == "head.thread" && m.indices.count == 12 && m.positions.count == 12) { threadOK = false }
            } else {
                let tris = m.indices.count / 3
                trisByMesh[m.name] = tris
                totalTris += tris
                if m.indices.count % 3 != 0 { indicesOK = false }
                if m.normals.count != m.positions.count || m.uvs.count != m.positions.count { attrOK = false }
                if m.joints?.count != m.positions.count || m.weights?.count != m.positions.count { attrOK = false }
                if let p = asset.part(m.name), m.part != p { partOK = false }
            }
            for p in m.positions where !(p.x.isFinite && p.y.isFinite && p.z.isFinite) { finiteOK = false }
            for i in m.indices where Int(i) >= m.positions.count { indicesOK = false }
        }
        let countsOK = wantParts.allSatisfy { (trisByMesh[$0] ?? 0) == 12 } && totalTris == 108
        let keyOK = asset.key == "testdog" && asset.meshes.count == 10
        expect(partsOK && namesOK && countsOK && attrOK && finiteOK && indicesOK && partOK && threadOK && keyOK,
               "glTF testdog parts and meshes",
               "key '\(asset.key)', parts \(asset.parts), mesh order \(asset.meshes.map(\.name)), triangles per part \(wantParts.map { "\($0)=\(trisByMesh[$0] ?? 0)" }) total \(totalTris) (want 12 each, 108), head.thread lines \(threadOK), attributes \(attrOK), finite \(finiteOK), indices \(indicesOK), part numbers \(partOK)")

        // Body is 1 m along +Z with the head at +Z and the origin on the ground.
        if let body = asset.meshes.first(where: { $0.name == "body" }) {
            let lo = body.positions.reduce(V3(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1) }
            let hi = body.positions.reduce(V3(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1) }
            let lengthZ = hi.z - lo.z
            let headZ = asset.meshes.first(where: { $0.name == "head" })?.positions.map(\.z).max() ?? -999
            let boundsOK = abs(lengthZ - 1.0) < 1e-4 && headZ > hi.z && abs(asset.bounds.min.y) < 1e-3
            expect(boundsOK, "glTF testdog bounds and axes",
                   "body z \(String(format: "%.4f", lo.z))..\(String(format: "%.4f", hi.z)) length \(String(format: "%.4f", lengthZ)) m, head max z \(String(format: "%.3f", headZ)), asset bounds min y \(String(format: "%.4f", asset.bounds.min.y)) (origin on ground)")
        } else {
            expect(false, "glTF testdog bounds and axes", "no body mesh")
        }
    }

    // MARK: testdog skeleton

    do {
        guard let skel = asset.skeleton else {
            expect(false, "glTF testdog skeleton", "no skeleton")
            return
        }
        let want: Set<String> = ["root", "spine.1", "spine.2", "neck", "head", "tail.1", "tail.2",
                                 "leg.FL", "leg.FL.2", "leg.FR", "leg.FR.2", "leg.BL", "leg.BL.2", "leg.BR", "leg.BR.2"]
        let namesSet = Set(skel.names)
        let namesOK = skel.jointCount == 15 && namesSet == want && Set(skel.names).count == skel.names.count
        let arraysOK = skel.parents.count == 15 && skel.inverseBind.count == 15
            && skel.restTranslation.count == 15 && skel.restRotation.count == 15 && skel.restScale.count == 15
        var parentsOK = true
        for (j, p) in skel.parents.enumerated() {
            if p < -1 || p >= skel.jointCount || p == j { parentsOK = false }
        }
        func parentName(_ child: String, _ parent: String) -> Bool {
            guard let c = skel.index(of: child), let p = skel.index(of: parent) else { return false }
            return skel.parents[c] == p
        }
        let chainOK = skel.parents[skel.index(of: "root") ?? 0] == -1
            && parentName("spine.1", "root") && parentName("spine.2", "spine.1")
            && parentName("neck", "spine.2") && parentName("head", "neck")
            && parentName("tail.1", "spine.1") && parentName("tail.2", "tail.1")
            && parentName("leg.FL", "spine.2") && parentName("leg.FL.2", "leg.FL")
            && parentName("leg.BR", "spine.1") && parentName("leg.BR.2", "leg.BR")
        var inverseOK = true
        var finiteOK = true
        // Rest pose composed down the joint tree, times inverse bind, should be the identity.
        var restWorld = [simd_float4x4](repeating: matrix_identity_float4x4, count: skel.jointCount)
        func restOf(_ j: Int) -> simd_float4x4 {
            if j == 0 { restWorld[0] = matrix_identity_float4x4 }
            let local = trs(skel.restTranslation[j], skel.restRotation[j], skel.restScale[j])
            var w = local
            if skel.parents[j] >= 0 { w = restOf(skel.parents[j]) * local }
            restWorld[j] = w
            return w
        }
        for j in 0..<skel.jointCount {
            let w = restOf(j) * skel.inverseBind[j]
            for c in 0..<4 {
                for r in 0..<4 {
                    let want: Float = c == r ? 1 : 0
                    if abs(w[c][r] - want) > 2e-3 { inverseOK = false }
                    if !skel.inverseBind[j][c][r].isFinite { finiteOK = false }
                }
            }
            if !(skel.restTranslation[j].x.isFinite && skel.restTranslation[j].y.isFinite && skel.restTranslation[j].z.isFinite) {
                finiteOK = false
            }
        }
        expect(namesOK && arraysOK && parentsOK && chainOK && inverseOK && finiteOK, "glTF testdog skeleton",
               "\(skel.jointCount) joints \(skel.names), parents valid \(parentsOK), chain root->spine->neck->head \(chainOK), inverse bind matches rest pose \(inverseOK), finite \(finiteOK)")
    }

    // MARK: testdog clips

    do {
        let namesOK = asset.clips.keys.sorted() == ["idle", "sit", "turn.L90", "walk", "walk.stop"]
        let idle = asset.clips["idle"], walk = asset.clips["walk"], sit = asset.clips["sit"]
        let loopOK = idle?.loop == true && idle?.speed == 0 && walk?.loop == true
            && abs((walk?.speed ?? 0) - 0.8) < 1e-6 && sit?.loop == false && sit?.speed == 0
        let durationOK = abs((idle?.duration ?? 0) - 2.5) < 1e-4
            && abs((walk?.duration ?? 0) - 1.25) < 1e-4 && abs((sit?.duration ?? 0) - 1.25) < 1e-4
        var channelsOK = true
        var rootStill = true
        var timesOK = true
        let rootJoint = asset.skeleton?.index(of: "root") ?? 0
        for clip in asset.clips.values {
            // the Blender clips carry every joint (45 channels, first key at 1/24 s); the two root-motion
            // clips carry the root and the legs only (10 channels, first key at 0)
            if clip.channels.count != (clip.rootMotion ? 10 : 45) { channelsOK = false }
            for ch in clip.channels {
                if ch.joint < 0 || ch.joint >= 15 { channelsOK = false }
                if ch.times.isEmpty || ch.times.count != ch.values.count { timesOK = false }
                for k in 1..<max(ch.times.count, 1) where ch.times[k] < ch.times[k - 1] { timesOK = false }
                if let first = ch.times.first, abs(first - (clip.rootMotion ? 0 : 1.0 / 24.0)) > 1e-4 { timesOK = false }
                for v in ch.values where !(v.x.isFinite && v.y.isFinite && v.z.isFinite && v.w.isFinite) { channelsOK = false }
                if !clip.rootMotion, ch.joint == rootJoint, let first = ch.values.first {
                    for v in ch.values where simd_distance(v, first) > 1e-5 { rootStill = false }
                }
            }
        }
        // The root is animated in every clip: with constant keys in the in-place clips, moving in the
        // root-motion clips.
        let rootAnimated = asset.clips.values.allSatisfy { clip in
            clip.channels.contains { $0.joint == rootJoint }
        }
        func range(_ clip: ModelClip?, _ jointName: String, _ path: ModelClip.Path) -> Float {
            guard let clip = clip, let j = asset.skeleton?.index(of: jointName) else { return 0 }
            var lo = SIMD4<Float>(repeating: .greatestFiniteMagnitude)
            var hi = SIMD4<Float>(repeating: -.greatestFiniteMagnitude)
            var found = false
            for ch in clip.channels where ch.joint == j && ch.path == path {
                found = true
                for v in ch.values { lo = simd_min(lo, v); hi = simd_max(hi, v) }
            }
            return found ? simd_reduce_max(hi - lo) : 0
        }
        let motionOK = range(idle, "spine.1", .scale) > 0.01
            && range(walk, "leg.FL", .rotation) > 0.3
            && range(sit, "spine.1", .rotation) > 0.1
        expect(namesOK && loopOK && durationOK && channelsOK && rootStill && rootAnimated && timesOK && motionOK,
               "glTF testdog clips",
               "clips \(asset.clips.keys.sorted()), idle loop \(String(describing: idle?.loop)) speed \(String(describing: idle?.speed)) \(String(format: "%.2f", idle?.duration ?? 0)) s, walk loop \(String(describing: walk?.loop)) speed \(String(describing: walk?.speed)) \(String(format: "%.2f", walk?.duration ?? 0)) s, sit loop \(String(describing: sit?.loop)) \(String(format: "%.2f", sit?.duration ?? 0)) s, root-motion clips turn.L90/walk.stop \(String(format: "%.2f", asset.clips["turn.L90"]?.duration ?? 0))/\(String(format: "%.2f", asset.clips["walk.stop"]?.duration ?? 0)) s; channels 45 in-place / 10 root-motion \(channelsOK), key times from 1/24 s in-place, 0 root-motion \(timesOK), root still in in-place clips \(rootStill) and animated in every clip \(rootAnimated), breathing/leg swing/sit motion \(motionOK)")
    }

    // MARK: testdog textures

    do {
        guard let bc = asset.baseColor, let mask = asset.mask else {
            expect(false, "glTF testdog textures", "baseColor \(asset.baseColor != nil), mask \(asset.mask != nil)")
            return
        }
        let sizesOK = bc.width == 256 && bc.height == 256 && bc.pixels.count == 256 * 256 * 4 && bc.isSRGB
            && mask.width == 256 && mask.height == 256 && mask.pixels.count == 256 * 256 * 4 && !mask.isSRGB
        // make_fixtures.py writes the PNG rows bottom-up (Blender UVs); glTF flips V (v_gltf = 1 - v_fixture).
        func gltfUV(_ u: Float, _ vFixture: Float) -> SIMD2<Float> { SIMD2<Float>(u, 1 - vFixture) }
        let orange = bc.sample(uv: gltfUV(0.30, 0.35))
        let white = bc.sample(uv: gltfUV(0.30, 0.05))
        let baseOK = abs(orange.x - 196.0 / 255) < 0.02 && abs(orange.y - 106.0 / 255) < 0.02
            && abs(orange.z - 44.0 / 255) < 0.02
            && abs(white.x - 236.0 / 255) < 0.02 && abs(white.y - 236.0 / 255) < 0.02
            && abs(white.z - 230.0 / 255) < 0.02
        func texel(_ tex: ModelTexture, _ uv: SIMD2<Float>) -> (r: UInt8, g: UInt8, b: UInt8) {
            let x = max(0, min(tex.width - 1, Int(uv.x * Float(tex.width))))
            let row = max(0, min(tex.height - 1, Int(uv.y * Float(tex.height))))
            let i = (row * tex.width + x) * 4
            return (tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2])
        }
        let stripeUVs: [SIMD2<Float>] = [gltfUV(0.20, 0.35), gltfUV(0.40, 0.35),
                                          gltfUV(0.60, 0.35), gltfUV(0.80, 0.35)]
        let stripes = stripeUVs.map { texel(mask, $0) }
        let stripePixelsOK = stripes.allSatisfy { $0.r == 255 && $0.g == 0 && $0.b == 0 }
        let between = texel(mask, gltfUV(0.30, 0.35))
        let belly = texel(mask, gltfUV(0.30, 0.05))
        func headFrontUV(_ x: Float, _ z: Float) -> SIMD2<Float> {
            gltfUV(0.10 + 0.30 * (x + 0.11) / 0.22, 0.62 + 0.30 * (z - 0.50) / 0.28)
        }
        let eyeUV = headFrontUV(0.075, 0.70)
        let noseUV = headFrontUV(0.0, 0.56)
        let eye = texel(mask, eyeUV)
        let nose = texel(mask, noseUV)
        let maskOK = stripePixelsOK && between.r == 0 && belly.g == 255 && eye.b == 255 && nose.b == 170
        let stripeSample = mask.sample(uv: stripeUVs[0])
        let eyeSample = mask.sample(uv: eyeUV)
        let sampleOK = stripeSample.x > 0.9 && stripeSample.y < 0.05 && eyeSample.z > 0.9 && eyeSample.x < 0.1
        expect(sizesOK && baseOK && maskOK && sampleOK, "glTF testdog textures",
               "baseColor \(bc.width)x\(bc.height) sRGB=\(bc.isSRGB) orange (\(String(format: "%.3f", orange.x)),\(String(format: "%.3f", orange.y)),\(String(format: "%.3f", orange.z))) white (\(String(format: "%.3f", white.x)),\(String(format: "%.3f", white.y)),\(String(format: "%.3f", white.z))) = \(baseOK); mask \(mask.width)x\(mask.height) sRGB=\(mask.isSRGB) stripe pixels R=\(stripes.map(\.r)) between R=\(between.r) belly G=\(belly.g) eye B=\(eye.b) nose B=\(nose.b) = \(maskOK); sample stripe red \(String(format: "%.3f", stripeSample.x)) eye blue \(String(format: "%.3f", eyeSample.z)) = \(sampleOK)")
    }

    // MARK: testdog load time

    do {
        var times: [Double] = []
        for _ in 0..<9 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = try? AssetLoader.animal(dogURL)
            let t1 = DispatchTime.now().uptimeNanoseconds
            times.append(Double(t1 - t0) / 1_000_000.0)
        }
        times.sort()
        let median = times[times.count / 2]
        expect(median < 20.0, "glTF testdog load time",
               "median \(String(format: "%.3f", median)) ms, min \(String(format: "%.3f", times.first ?? 0)) ms, max \(String(format: "%.3f", times.last ?? 0)) ms over 9 loads (must be under 20 ms)")
    }

    // MARK: testplace meshes

    do {
        let keyOK = layout.key == "testplace"
        guard let terrain = layout.terrain else {
            expect(false, "glTF testplace meshes", "no terrain mesh")
            return
        }
        let terrainTris = terrain.indices.count / 3
        var slopeOK = true
        var finiteOK = true
        for p in terrain.positions {
            if !(p.x.isFinite && p.y.isFinite && p.z.isFinite) { finiteOK = false; continue }
            if abs(p.y - 0.02 * p.x) > 1e-4 { slopeOK = false }
        }
        let lo = terrain.positions.reduce(V3(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1) }
        let hi = terrain.positions.reduce(V3(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1) }
        let extentOK = abs((hi.x - lo.x) - 20) < 1e-3 && abs((hi.z - lo.z) - 20) < 1e-3

        var byName: [String: (material: UInt8, variant: String, mesh: ModelMesh)] = [:]
        for entry in layout.scenery { byName[entry.mesh.name] = entry }
        let matOK = byName["rock.1"]?.material == Mat.rock && byName["rock.2"]?.material == Mat.rock
            && byName["trunk.1"]?.material == Mat.trunk && byName["water.1"]?.material == Mat.water
            && byName["grass.1"]?.material == Mat.grass
        let sceneryCountOK = layout.scenery.count == 5 && byName.count == 5
        func triCount(_ name: String) -> Int {
            guard let m = byName[name]?.mesh else { return -1 }
            return m.isLines ? 0 : m.indices.count / 3
        }
        let trisOK = terrainTris == 200 && triCount("rock.1") == 12 && triCount("rock.2") == 12
            && triCount("trunk.1") == 44 && triCount("water.1") == 92
        let totalTris = terrainTris + layout.scenery.reduce(0) { $0 + ($1.mesh.isLines ? 0 : $1.mesh.indices.count / 3) }
        let grass = byName["grass.1"]?.mesh
        let grassOK = grass?.isLines == true && grass?.indices.count == 24 && grass?.positions.count == 18
        var bakedOK = false
        if let rock = byName["rock.1"]?.mesh {
            let rlo = rock.positions.reduce(V3(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1) }
            let rhi = rock.positions.reduce(V3(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1) }
            let cx = (rlo.x + rhi.x) / 2, cy = (rlo.y + rhi.y) / 2, cz = (rlo.z + rhi.z) / 2
            bakedOK = abs(cx + 3.0) < 0.01 && abs(cy - (-0.06 + 0.4)) < 0.01 && abs(cz + 2.0) < 0.01
        }
        expect(keyOK && finiteOK && slopeOK && extentOK && matOK && sceneryCountOK && trisOK && totalTris == 360
               && grassOK && bakedOK,
               "glTF testplace meshes",
               "key '\(layout.key)', terrain \(terrainTris) tris (200), y = 0.02x \(slopeOK), 20x20 m extent \(extentOK), scenery \(layout.scenery.map { "\($0.mesh.name):\($0.material)" }), materials \(matOK), triangles terrain 200 + rocks 12/12 + trunk 44 + water 92 = \(totalTris) (360), grass.1 lines \(String(describing: grass?.isLines)) \(grass?.indices.count ?? 0) indices (24), rock.1 world-baked centre \(bakedOK)")
    }

    // MARK: testplace landmarks

    do {
        var kinds: [String: LayoutLandmark] = [:]
        for lm in layout.landmarks {
            switch lm.kind {
            case .start(let realm): kinds["start.\(realm)"] = lm
            case .water: kinds["water"] = lm
            case .trunk: kinds["trunk"] = lm
            case .perch: kinds["perch"] = lm
            case .dig: kinds["dig"] = lm
            case .cache: kinds["cache"] = lm
            case .scratch: kinds["scratch"] = lm
            case .lookout: kinds["lookout"] = lm
            }
        }
        let countOK = layout.landmarks.count == 5
            && kinds["start.ground"] != nil && kinds["water"] != nil && kinds["trunk"] != nil
            && kinds["perch"] != nil && kinds["lookout"] != nil
        func near(_ a: V3, _ b: V3, _ tol: Float = 1e-3) -> Bool { simd_distance(a, b) <= tol }
        let startOK = kinds["start.ground"].map { near($0.at, V3(0, 0, 0)) && $0.index == 0 } ?? false
        let waterLM = kinds["water"]
        let waterOK = waterLM.map {
            near($0.at, V3(-5.5, -0.05, 0)) && near($0.halfExtent, V3(2, 1, 1.5)) && $0.b == nil
        } ?? false
        let trunkLM = kinds["trunk"]
        let trunkOK = trunkLM.map {
            $0.index == 1 && near($0.at, V3(2.5, 0.05, -1.5)) && ($0.b.map { near($0, V3(2.5, 2.05, -1.5)) } ?? false)
        } ?? false
        let perchLM = kinds["perch"]
        let perchOK = perchLM.map {
            $0.index == 1 && near($0.at, V3(-1, 1.8, -1)) && ($0.b.map { near($0, V3(0, 2.1, -1.2)) } ?? false)
        } ?? false
        let lookoutLM = kinds["lookout"]
        let lookoutOK = lookoutLM.map { $0.index == 1 && near($0.at, V3(5, 3.1, -4)) } ?? false
        expect(countOK && startOK && waterOK && trunkOK && perchOK && lookoutOK, "glTF testplace landmarks",
               "\(layout.landmarks.count) landmarks; start.ground \(startOK), water at \(waterLM?.at ?? .zero) halfExtent \(waterLM?.halfExtent ?? .zero) = \(waterOK), trunk.1 \(trunkLM?.at ?? .zero) -> b \(String(describing: trunkLM?.b)) = \(trunkOK), perch.1 \(perchLM?.at ?? .zero) -> b \(String(describing: perchLM?.b)) = \(perchOK), lookout.1 \(lookoutLM?.at ?? .zero) = \(lookoutOK)")
    }

    // MARK: testplace camera and sun

    do {
        var camOK = false
        var camDetail = "no camera"
        var camHeight: Float = 0
        if let cam = layout.camera {
            camHeight = cam.position.y
            let fwd = simd_act(cam.rotation, SIMD3<Float>(0, 0, -1))
            let qlen = simd_length(cam.rotation.imag) * simd_length(cam.rotation.imag)
                + cam.rotation.real * cam.rotation.real
            camOK = abs(cam.position.y - 1.2) < 1e-3 && abs(cam.position.x) < 1e-3 && abs(cam.position.z - 8) < 1e-3
                && abs(cam.yfov - 0.69395518) < 1e-3
                && abs(fwd.z + 1) < 0.01 && abs(fwd.x) < 0.01 && abs(fwd.y) < 0.01
                && abs(qlen - 1) < 1e-4
            camDetail = "position (\(String(format: "%.3f", cam.position.x)), \(String(format: "%.3f", cam.position.y)), \(String(format: "%.3f", cam.position.z))) yfov \(String(format: "%.4f", cam.yfov)) rad, forward (\(String(format: "%.3f", fwd.x)), \(String(format: "%.3f", fwd.y)), \(String(format: "%.3f", fwd.z)))"
        }

        var sunOK = false
        var sunDetail = "no sun"
        if let sun = layout.sun {
            // Expected direction: towards the light, local +Z of the sun node in the fixture JSON.
            var expected = V3(0, 0, 1)
            if let raw = try? GLB.load(placeURL), let nodes = raw.json["nodes"] as? [[String: Any]],
               let sunNode = nodes.first(where: { ($0["name"] as? String) == "sun" }),
               let r = sunNode["rotation"] as? [NSNumber], r.count == 4 {
                let q = simd_quatf(ix: r[0].floatValue, iy: r[1].floatValue, iz: r[2].floatValue, r: r[3].floatValue)
                expected = simd_act(q, V3(0, 0, 1))
                expected = simd_normalize(expected)
            }
            let len = simd_length(sun)
            sunOK = abs(len - 1) < 1e-4 && sun.y > 0 && simd_distance(sun, expected) < 1e-4
            sunDetail = "direction (\(String(format: "%.4f", sun.x)), \(String(format: "%.4f", sun.y)), \(String(format: "%.4f", sun.z))) length \(String(format: "%.6f", len)) expected (\(String(format: "%.4f", expected.x)), \(String(format: "%.4f", expected.y)), \(String(format: "%.4f", expected.z)))"
        }
        expect(camOK && sunOK, "glTF testplace camera and sun",
               "camera.hero height \(String(format: "%.3f", camHeight)) m; \(camDetail) = \(camOK); sun \(sunDetail) = \(sunOK)")
    }

    // MARK: malformed files

    do {
        guard let original = try? Data(contentsOf: dogURL) else {
            expect(false, "glTF corrupt files", "cannot read the fixture bytes")
            return
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-import-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        func writeTemp(_ data: Data, _ name: String) -> URL {
            let u = tempDir.appendingPathComponent(name)
            try? data.write(to: u)
            return u
        }
        func fails(_ url: URL, _ place: Bool, _ mention: String? = nil) -> (ok: Bool, message: String) {
            do {
                if place { _ = try AssetLoader.place(url) } else { _ = try AssetLoader.animal(url) }
                return (false, "did not throw")
            } catch let e as AssetError {
                let m = e.message
                if let want = mention, !m.lowercased().contains(want.lowercased()) {
                    return (false, "threw but message '\(m)' does not mention '\(want)'")
                }
                return (!m.isEmpty, m)
            } catch {
                return (false, "threw a non-AssetError: \(error)")
            }
        }

        // Truncation at several points of the file.
        let cuts = [0, 4, 11, 12, 19, 20, 100, 500, original.count / 2, original.count - 12, original.count - 1]
        var truncOK = true
        var truncDetail: [String] = []
        for cut in cuts {
            let url = writeTemp(original.prefix(cut), "dog_trunc_\(cut).glb")
            let r = fails(url, false)
            if !r.ok { truncOK = false; truncDetail.append("cut \(cut): \(r.message)") }
        }
        // A cut in the place fixture too.
        if let placeBytes = try? Data(contentsOf: placeURL) {
            let r = fails(writeTemp(placeBytes.prefix(placeBytes.count / 2), "place_trunc.glb"), true)
            if !r.ok { truncOK = false; truncDetail.append("place half: \(r.message)") }
        }

        // Flipped magic and wrong version.
        var flipped = original
        flipped[0] = 0x00
        let magicResult = fails(writeTemp(flipped, "dog_magic.glb"), false, "magic")
        var versioned = original
        versioned[4] = 0x01
        versioned[5] = 0x00
        versioned[6] = 0x00
        versioned[7] = 0x00
        let versionResult = fails(writeTemp(versioned, "dog_version.glb"), false, "version")

        // A JSON with an accessor that runs past its bufferView / the buffer.
        var accessorBad = false
        var accessorMessage = "no JSON mutation"
        if var (json, bin) = try? GLB.load(dogURL),
           var accessors = json["accessors"] as? [[String: Any]], !accessors.isEmpty {
            accessors[0]["count"] = 200_000
            json["accessors"] = accessors
            let url = writeTemp(makeGLB(json: json, bin: [UInt8](bin)), "dog_accessor.glb")
            let r = fails(url, false, "accessor 0")
            accessorBad = r.ok
            accessorMessage = r.message
        }

        // An accessor out of range of the binary chunk (bufferView length past the buffer).
        var viewBad = false
        var viewMessage = "no JSON mutation"
        if var (json, bin) = try? GLB.load(dogURL),
           var views = json["bufferViews"] as? [[String: Any]], !views.isEmpty {
            views[0]["byteLength"] = 9_999_999
            json["bufferViews"] = views
            let url = writeTemp(makeGLB(json: json, bin: [UInt8](bin)), "dog_view.glb")
            let r = fails(url, false, "bufferView")
            viewBad = r.ok
            viewMessage = r.message
        }

        // Sparse accessors are rejected with a clear message.
        var sparseBad = false
        var sparseMessage = "no JSON mutation"
        if var (json, bin) = try? GLB.load(dogURL),
           var accessors = json["accessors"] as? [[String: Any]], !accessors.isEmpty {
            accessors[0]["sparse"] = ["count": 1,
                                      "indices": ["bufferView": 0, "componentType": 5123],
                                      "values": ["bufferView": 0]]
            json["accessors"] = accessors
            let url = writeTemp(makeGLB(json: json, bin: [UInt8](bin)), "dog_sparse.glb")
            let r = fails(url, false, "sparse")
            sparseBad = r.ok
            sparseMessage = r.message
        }

        // An unsupported primitive mode names the mode.
        var modeBad = false
        var modeMessage = "no JSON mutation"
        if var (json, bin) = try? GLB.load(placeURL),
           var meshes = json["meshes"] as? [[String: Any]], !meshes.isEmpty,
           var prims = meshes[0]["primitives"] as? [[String: Any]], !prims.isEmpty {
            prims[0]["mode"] = 5
            meshes[0]["primitives"] = prims
            json["meshes"] = meshes
            let url = writeTemp(makeGLB(json: json, bin: [UInt8](bin)), "place_mode.glb")
            let r = fails(url, true, "TRIANGLE_STRIP")
            modeBad = r.ok && r.message.contains("5")
            modeMessage = r.message
        }

        // A JSON root that is not an object.
        let badRoot = makeGLB(jsonArray: [1, 2, 3], bin: [])
        let rootResult = fails(writeTemp(badRoot, "bad_root.glb"), false, "root")

        expect(truncOK && magicResult.ok && versionResult.ok && accessorBad && viewBad && sparseBad && modeBad
               && rootResult.ok,
               "glTF corrupt files",
               "truncation at \(cuts.count) cuts + place half all throw = \(truncOK)\(truncDetail.isEmpty ? "" : " (\(truncDetail.joined(separator: "; ")))"), flipped magic throws mentioning magic = \(magicResult.ok), wrong version throws = \(versionResult.ok), accessor past buffer throws = \(accessorBad) '\(accessorMessage.prefix(70))', bufferView past buffer throws = \(viewBad) '\(viewMessage.prefix(70))', sparse rejected = \(sparseBad) '\(sparseMessage.prefix(70))', mode 5 error names TRIANGLE_STRIP and 5 = \(modeBad) '\(modeMessage.prefix(70))', JSON root array throws = \(rootResult.ok)")
    }

    // MARK: synthetic asset: accessors, strides, normalized ints, LINEAR/STEP/CUBICSPLINE

    do {
        var bin = BinBuilder()
        // POSITION interleaved with a 4-byte gap: byteStride 16 for VEC3 float.
        let posView = bin.begin(stride: 16)
        for p: (Float, Float, Float) in [(0, 0, 0), (1, 0, 0), (0, 1, 0)] {
            bin.f32(p.0); bin.f32(p.1); bin.f32(p.2); bin.pad(4)
        }
        bin.endView(posView)
        let wView = bin.begin()
        for w: [UInt8] in [[255, 0, 0, 0], [0, 255, 0, 0], [0, 0, 255, 0]] { bin.append(w) }
        bin.endView(wView)
        let jView = bin.begin()
        for _ in 0..<3 { bin.append([0, 0, 0, 0]) }
        bin.endView(jView)
        let idxView = bin.begin()
        for i: UInt32 in [0, 1, 2] { bin.u32(i) }
        bin.endView(idxView)
        let timesView = bin.begin()
        for t: Float in [0, 1, 2] { bin.f32(t) }
        bin.endView(timesView)
        let linView = bin.begin()
        for v: Float in [1, 2, 3, 4, 5, 6, 7, 8, 9] { bin.f32(v) }
        bin.endView(linView)
        let stepView = bin.begin()
        for v: Float in [0, 0, 0, 1, 0, 0, 0.70710678, 0.70710678, 0, 0, 1, 0] { bin.f32(v) }
        bin.endView(stepView)
        let cubicView = bin.begin()
        for k in 0..<3 {
            for v: Float in [90, 90, 90] { bin.f32(v) }
            for v: Float in [Float(k * 3 + 1), Float(k * 3 + 2), Float(k * 3 + 3)] { bin.f32(v) }
            for v: Float in [91, 91, 91] { bin.f32(v) }
        }
        bin.endView(cubicView)
        let ibmView = bin.begin()
        for v: Float in [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] { bin.f32(v) }
        bin.endView(ibmView)
        let views: [[String: Any]] = bin.bufferViews

        let json: [String: Any] = [
            "asset": ["version": "2.0"],
            "scene": 0,
            "scenes": [["nodes": [0]]],
            "nodes": [
                ["name": "rig", "children": [1, 2], "extras": ["galley": ["parts": ["body"]]]],
                ["name": "root"],
                ["name": "body", "mesh": 0, "skin": 0],
            ],
            "meshes": [[
                "name": "body",
                "primitives": [[
                    "attributes": ["POSITION": 0, "WEIGHTS_0": 1, "JOINTS_0": 2],
                    "indices": 3, "mode": 4,
                ]],
            ]],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
                ["bufferView": 1, "componentType": 5121, "count": 3, "type": "VEC4", "normalized": true],
                ["bufferView": 2, "componentType": 5121, "count": 3, "type": "VEC4"],
                ["bufferView": 3, "componentType": 5125, "count": 3, "type": "SCALAR"],
                ["bufferView": 4, "componentType": 5126, "count": 3, "type": "SCALAR"],
                ["bufferView": 5, "componentType": 5126, "count": 3, "type": "VEC3"],
                ["bufferView": 6, "componentType": 5126, "count": 3, "type": "VEC4"],
                ["bufferView": 7, "componentType": 5126, "count": 9, "type": "VEC3"],
                ["bufferView": 8, "componentType": 5126, "count": 1, "type": "MAT4"],
            ],
            "bufferViews": views,
            "buffers": [["byteLength": bin.bytes.count]],
            "skins": [[
                "joints": [1],
                "inverseBindMatrices": 8,
            ]],
            "animations": [[
                "name": "test",
                "samplers": [
                    ["input": 4, "output": 5, "interpolation": "LINEAR"],
                    ["input": 4, "output": 6, "interpolation": "STEP"],
                    ["input": 4, "output": 7, "interpolation": "CUBICSPLINE"],
                ],
                "channels": [
                    ["sampler": 0, "target": ["node": 1, "path": "translation"]],
                    ["sampler": 1, "target": ["node": 1, "path": "rotation"]],
                    ["sampler": 2, "target": ["node": 1, "path": "scale"]],
                ],
                "extras": ["galley": ["loop": true, "speed": 1.5, "fadeIn": 0.2, "fadeOut": 0.3]],
            ], [
                "name": "plain",
                "samplers": [["input": 4, "output": 5, "interpolation": "LINEAR"]],
                "channels": [["sampler": 0, "target": ["node": 1, "path": "translation"]]],
            ], [
                "name": "badfade",
                "samplers": [["input": 4, "output": 5, "interpolation": "LINEAR"]],
                "channels": [["sampler": 0, "target": ["node": 1, "path": "translation"]]],
                "extras": ["galley": ["loop": false, "fadeIn": -1.0, "fadeOut": "x"]],
            ], [
                "name": "zerofade",
                "samplers": [["input": 4, "output": 5, "interpolation": "LINEAR"]],
                "channels": [["sampler": 0, "target": ["node": 1, "path": "translation"]]],
                "extras": ["galley": ["loop": false, "fadeIn": 0.0, "fadeOut": 0.0]],
            ]],
        ]
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-import-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let url = tempDir.appendingPathComponent("synthmodel.glb")
        try? makeGLB(json: json, bin: bin.bytes).write(to: url)
        do {
            let m = try AssetLoader.animal(url)
            let mesh = m.meshes.first
            let posOK = mesh?.positions.count == 3
                && simd_distance(mesh?.positions[1] ?? .zero, V3(1, 0, 0)) < 1e-5
                && simd_distance(mesh?.positions[2] ?? .zero, V3(0, 1, 0)) < 1e-5
            let weightOK = mesh?.weights?.first.map {
                abs($0.x - 1) < 1e-5 && abs($0.y) < 1e-5 && abs($0.z) < 1e-5 && abs($0.w) < 1e-5
            } ?? false
            let jointOK = mesh?.joints?.first == SIMD4<UInt16>(0, 0, 0, 0) && mesh?.indices == [0, 1, 2]
            let partsOK = m.parts == ["body"] && mesh?.part == 0 && mesh?.isLines == false
            let skelOK = m.skeleton?.jointCount == 1 && m.skeleton?.names == ["root"]
                && m.skeleton?.parents == [-1] && m.skeleton?.inverseBind.first?[0][0] == 1

            guard let clip = m.clips["test"] else {
                expect(false, "glTF synthetic animation", "no clip test")
                return
            }
            let clipMetaOK = clip.loop && abs(clip.speed - 1.5) < 1e-6 && abs(clip.duration - 2) < 1e-5
                && clip.channels.count == 3
            let fadeOK = abs(clip.fadeIn - 0.2) < 1e-6 && abs(clip.fadeOut - 0.3) < 1e-6
                && abs((m.clips["plain"]?.fadeIn ?? -1) - 0.25) < 1e-6
                && abs((m.clips["plain"]?.fadeOut ?? -1) - 0.25) < 1e-6
                && abs((m.clips["badfade"]?.fadeIn ?? -1) - 0.25) < 1e-6
                && abs((m.clips["badfade"]?.fadeOut ?? -1) - 0.25) < 1e-6
                && (m.clips["zerofade"]?.fadeIn ?? -1) == 0 && (m.clips["zerofade"]?.fadeOut ?? -1) == 0
                && ModelClip(name: "d").fadeIn == 0.25 && ModelClip(name: "d").fadeOut == 0.25
            func channel(_ path: ModelClip.Path) -> ModelClip.Channel? {
                clip.channels.first { $0.path == path }
            }
            let tr = channel(.translation)
            let rot = channel(.rotation)
            let sc = channel(.scale)
            let linearOK = tr?.interpolation == .linear && tr?.times == [0, 1, 2]
                && tr?.values == [SIMD4<Float>(1, 2, 3, 0), SIMD4<Float>(4, 5, 6, 0), SIMD4<Float>(7, 8, 9, 0)]
            let stepOK = rot?.interpolation == .step && rot?.times == [0, 1, 2]
                && (rot?.values.count ?? 0) == 3 && abs((rot?.values[2] ?? .zero).z - 1) < 1e-4
                && abs((rot?.values[2] ?? .zero).w) < 1e-4
            let cubicOK = sc?.interpolation == .linear && sc?.values == [SIMD4<Float>(1, 2, 3, 0),
                                                                         SIMD4<Float>(4, 5, 6, 0),
                                                                         SIMD4<Float>(7, 8, 9, 0)]
            expect(posOK && weightOK && jointOK && partsOK && skelOK && clipMetaOK && fadeOK && linearOK && stepOK && cubicOK,
                   "glTF synthetic animation and accessors",
                   "byteStride 16 positions \(posOK), normalized ubyte weights \(weightOK), ubyte joints and uint indices \(jointOK), parts \(partsOK), skin \(skelOK); clip test loop \(clip.loop) speed \(clip.speed) duration \(clip.duration) channels \(clip.channels.count); fadeIn/fadeOut from extras 0.2/0.3 \(String(format: "%.2f", clip.fadeIn))/\(String(format: "%.2f", clip.fadeOut)), absent -> 0.25/0.25, negative or non-number -> 0.25/0.25, zero stays 0, ModelClip default 0.25 = \(fadeOK); LINEAR \(linearOK), STEP \(stepOK), CUBICSPLINE middle values \(cubicOK)")
        } catch {
            expect(false, "glTF synthetic animation and accessors", "threw \(error)")
        }
    }

    // MARK: synthetic place: matrix node and world transform baking; NaN position; bad index; bad mode

    do {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-import-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        func terrainGLB(name: String, positions: [Float], indices: [UInt16], mode: Int = 4,
                        matrix: [Float]? = nil) -> Data {
            var bin = BinBuilder()
            let pv = bin.begin()
            for v in positions { bin.f32(v) }
            bin.endView(pv)
            let iv = bin.begin()
            for i in indices { bin.u16(i) }
            bin.endView(iv)
            var rootNode: [String: Any] = ["name": "group", "children": [1]]
            if let m = matrix { rootNode["matrix"] = m }
            let json: [String: Any] = [
                "asset": ["version": "2.0"],
                "scene": 0,
                "scenes": [["nodes": [0]]],
                "nodes": [
                    rootNode,
                    ["name": "terrain", "mesh": 0, "translation": [0, 0, 1]],
                ],
                "meshes": [[
                    "name": "terrain",
                    "primitives": [[
                        "attributes": ["POSITION": 0],
                        "indices": 1,
                        "mode": mode,
                    ]],
                ]],
                "accessors": [
                    ["bufferView": 0, "componentType": 5126, "count": positions.count / 3, "type": "VEC3"],
                    ["bufferView": 1, "componentType": 5123, "count": indices.count, "type": "SCALAR"],
                ],
                "bufferViews": bin.bufferViews,
                "buffers": [["byteLength": bin.bytes.count]],
            ]
            _ = name
            return makeGLB(json: json, bin: bin.bytes)
        }

        // Node matrix: scale 2 and translation (10, 1, 0), child translation (0, 0, 1).
        let matrix: [Float] = [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 10, 1, 0, 1]
        let good = terrainGLB(name: "good", positions: [0, 0, 0, 1, 0, 0, 0, 0, 1], indices: [0, 1, 2], matrix: matrix)
        let goodURL = tempDir.appendingPathComponent("synthplace.glb")
        try? good.write(to: goodURL)
        var matrixOK = false
        var matrixDetail = "threw"
        do {
            let p = try AssetLoader.place(goodURL)
            if let t = p.terrain, t.positions.count == 3 {
                let want = [V3(10, 1, 2), V3(12, 1, 2), V3(10, 1, 4)]
                matrixOK = zip(t.positions, want).allSatisfy { simd_distance($0, $1) < 1e-4 }
                matrixDetail = "positions \(t.positions)"
            }
        } catch {
            matrixDetail = "threw \(error)"
        }

        func placeThrows(_ data: Data, _ name: String, _ mention: String) -> (ok: Bool, message: String) {
            let u = tempDir.appendingPathComponent(name)
            try? data.write(to: u)
            do {
                _ = try AssetLoader.place(u)
                return (false, "did not throw")
            } catch let e as AssetError {
                return (e.message.lowercased().contains(mention.lowercased()), e.message)
            } catch {
                return (false, "non-AssetError \(error)")
            }
        }
        let nan: Float = Float.nan
        let nanData = terrainGLB(name: "nan", positions: [0, 0, 0, 1, nan, 0, 0, 0, 1], indices: [0, 1, 2])
        let nanResult = placeThrows(nanData, "nan.glb", "non-finite")
        let badIndexData = terrainGLB(name: "idx", positions: [0, 0, 0, 1, 0, 0, 0, 0, 1], indices: [0, 1, 7])
        let indexResult = placeThrows(badIndexData, "badindex.glb", "index 7")
        let modeData = terrainGLB(name: "mode", positions: [0, 0, 0, 1, 0, 0, 0, 0, 1], indices: [0, 1, 2], mode: 6)
        let modeResult = placeThrows(modeData, "badmode.glb", "triangle_fan")

        expect(matrixOK && nanResult.ok && indexResult.ok && modeResult.ok, "glTF synthetic place and bad data",
               "matrix node world transform baked: \(matrixOK) (\(matrixDetail)); NaN position throws = \(nanResult.ok) '\(nanResult.message.prefix(60))'; index out of range throws = \(indexResult.ok) '\(indexResult.message.prefix(60))'; mode 6 names TRIANGLE_FAN = \(modeResult.ok) '\(modeResult.message.prefix(60))'")
    }

    // MARK: synthetic layout: mesh-name variants, landmark radius, scratch scale, cache vs dig

    do {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-import-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let url = tempDir.appendingPathComponent("variantlayout.glb")
        try? makeVariantLayoutGLB().write(to: url)
        do {
            let v = try AssetLoader.place(url)
            var byName: [String: (material: UInt8, variant: String, mesh: ModelMesh)] = [:]
            for entry in v.scenery { byName[entry.mesh.name] = entry }
            // The glTF materials are named after other materials: only the mesh name may decide.
            let rawMats: [String] = {
                guard let raw = try? GLB.load(url), let arr = raw.json["materials"] as? [[String: Any]] else { return [] }
                return arr.map { ($0["name"] as? String) ?? "" }
            }()
            let meshNamesOK = v.scenery.count == 3 && byName.count == 3
                && byName["trunk.1"]?.variant == "" && byName["trunk.aspen.1"]?.variant == "aspen"
                && byName["rock.far.1"]?.variant == "far"
            let matsOK = byName["trunk.1"]?.material == Mat.trunk && byName["trunk.aspen.1"]?.material == Mat.trunk
                && byName["rock.far.1"]?.material == Mat.rock
                && byName["trunk.aspen.1"]?.mesh.material == 0 && byName["rock.far.1"]?.mesh.material == 1
                && rawMats.first == "rock" && rawMats.count > 1 && rawMats[1] == "trunk"
            let terrainOK = v.terrain != nil && v.camera != nil

            var trunk: LayoutLandmark? = nil, perch: LayoutLandmark? = nil, scratch: LayoutLandmark? = nil
            var cache: LayoutLandmark? = nil, dig: LayoutLandmark? = nil
            var lookouts: [Int: LayoutLandmark] = [:]
            var starts = 0
            for lm in v.landmarks {
                switch lm.kind {
                case .trunk: trunk = lm
                case .perch: perch = lm
                case .scratch: scratch = lm
                case .cache: cache = lm
                case .dig: dig = lm
                case .lookout: lookouts[lm.index] = lm
                case .water: break
                case .start: starts += 1
                }
            }
            func near(_ a: V3, _ b: V3, _ tol: Float = 1e-3) -> Bool { simd_distance(a, b) <= tol }
            let trunkOK = trunk.map {
                $0.index == 1 && near($0.at, V3(-2, 0, -2)) && ($0.b.map { near($0, V3(-2, 2.5, -2)) } ?? false)
                    && ($0.radius.map { abs($0 - 0.37) < 1e-4 } ?? false)
            } ?? false
            let perchOK = perch.map { $0.index == 2 && $0.radius == nil } ?? false
            let scratchOK = scratch.map {
                $0.index == 1 && near($0.at, V3(2, 0.5, -2)) && near($0.halfExtent, V3(0.25, 0.6, 0.25)) && $0.radius == nil
            } ?? false
            let lookOK = lookouts.count == 2 && lookouts[0].map {
                near($0.at, V3(0, 1.4, -3)) && near($0.halfExtent, V3(0.45, 0.4, 0.35))
            } ?? false
            let cacheDigOK = cache.map { $0.index == 1 && near($0.at, V3(1, 2.5, -1)) } ?? false
                && dig.map { $0.index == 1 && near($0.at, V3(-1, 0.1, -1)) && near($0.halfExtent, V3(0.5, 0.2, 0.4)) } ?? false
            let countOK = v.landmarks.count == 10 && starts == 3 && v.key == "variantlayout"
            expect(meshNamesOK && matsOK && terrainOK && trunkOK && perchOK && scratchOK && lookOK && cacheDigOK && countOK,
                   "glTF layout variants and landmarks",
                   "scenery \(v.scenery.map { "\($0.mesh.name):mat \($0.material) variant '\($0.variant)'" }) = \(meshNamesOK); glTF materials \(rawMats) ignored, trunk.aspen.1 material index \(byName["trunk.aspen.1"]?.mesh.material ?? -1), rock.far.1 \(byName["rock.far.1"]?.mesh.material ?? -1) = \(matsOK); terrain and camera = \(terrainOK); lm.trunk.1 \(String(describing: trunk?.at)) -> b \(String(describing: trunk?.b)) radius \(String(describing: trunk?.radius)) = \(trunkOK); lm.perch.2 with radius -0.5 ignored = \(perchOK); lm.scratch.1 at \(String(describing: scratch?.at)) scale \(String(describing: scratch?.halfExtent)) = \(scratchOK); lm.lookout.0 at \(String(describing: lookouts[0]?.at)) = \(lookOK); cache \(cacheDigOK), dig \(cacheDigOK) = \(cacheDigOK); \(v.landmarks.count) landmarks (10), \(starts) starts (3), key '\(v.key)' = \(countOK)")
        } catch {
            expect(false, "glTF layout variants and landmarks", "threw \(error)")
        }
    }

    // MARK: embedded mask image named <key>_mask, and the material extra mask

    do {
        let maskURL = fixtureURL("testdog_mask.png")
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-import-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        func withMask(materialExtra: Bool, name: String) -> Data? {
            guard var (json, bin) = try? GLB.load(dogURL),
                  let maskData = try? Data(contentsOf: maskURL) else { return nil }
            var bytes = [UInt8](bin)
            while bytes.count % 4 != 0 { bytes.append(0) }
            let offset = bytes.count
            bytes.append(contentsOf: [UInt8](maskData))
            var views = (json["bufferViews"] as? [[String: Any]]) ?? []
            let viewIndex = views.count
            views.append(["buffer": 0, "byteOffset": offset, "byteLength": maskData.count])
            json["bufferViews"] = views
            json["buffers"] = [["byteLength": bytes.count]]
            var images = (json["images"] as? [[String: Any]]) ?? []
            let imageName = materialExtra ? "dog_texture_mask_png" : (name + "_mask")
            images.append(["name": imageName, "bufferView": viewIndex, "mimeType": "image/png"])
            json["images"] = images
            if materialExtra {
                var mats = (json["materials"] as? [[String: Any]]) ?? []
                if !mats.isEmpty {
                    mats[0]["extras"] = ["galley": ["mask": imageName]]
                    json["materials"] = mats
                }
            }
            return makeGLB(json: json, bin: bytes)
        }

        func maskPixels(_ asset: ModelAsset) -> (stripe: UInt8, eye: UInt8, sRGB: Bool) {
            guard let mask = asset.mask, mask.width > 0, mask.height > 0, mask.pixels.count == mask.width * mask.height * 4 else {
                return (0, 0, true)
            }
            func texel(_ u: Float, _ vFixture: Float) -> (r: UInt8, g: UInt8, b: UInt8) {
                let v = 1 - vFixture
                let x = max(0, min(mask.width - 1, Int(u * Float(mask.width))))
                let row = max(0, min(mask.height - 1, Int(v * Float(mask.height))))
                let i = (row * mask.width + x) * 4
                return (mask.pixels[i], mask.pixels[i + 1], mask.pixels[i + 2])
            }
            let stripe = texel(0.20, 0.35)
            let eu: Float = 0.10 + 0.30 * (0.075 + 0.11) / 0.22
            let ev: Float = 0.62 + 0.30 * (0.70 - 0.50) / 0.28
            let eye = texel(eu, ev)
            return (stripe.r, eye.b, mask.isSRGB)
        }

        // Embedded image named testdog_mask, no sibling PNG next to the file.
        let dirA = tempDir.appendingPathComponent("embedded", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        let urlA = dirA.appendingPathComponent("testdog.glb")
        var embeddedOK = false
        if let data = withMask(materialExtra: false, name: "testdog") {
            try? data.write(to: urlA)
            if let a = try? AssetLoader.animal(urlA) {
                let p = maskPixels(a)
                embeddedOK = p.stripe == 255 && p.eye == 255 && !p.sRGB
            }
        }
        // Embedded image named something else, found through a material extra.
        let dirB = tempDir.appendingPathComponent("extra", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        let urlB = dirB.appendingPathComponent("testdog.glb")
        var extraOK = false
        if let data = withMask(materialExtra: true, name: "testdog") {
            try? data.write(to: urlB)
            if let a = try? AssetLoader.animal(urlB) {
                let p = maskPixels(a)
                extraOK = p.stripe == 255 && p.eye == 255 && !p.sRGB
            }
        }
        expect(embeddedOK && extraOK, "glTF mask sources",
               "embedded image named testdog_mask without a sibling PNG: stripe red 255, eye blue 255, data (not sRGB) = \(embeddedOK); same image found through material extras galley.mask = \(extraOK)")
    }

    // MARK: synthetic asset: skinned thread line, held prop parts, colour variants and thread colours

    do {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("galley-import-checks-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let url = tempDir.appendingPathComponent("variantprops.glb")
        let glb = makeVariantPropGLB()
        try? glb.write(to: url)
        do {
            let m = try AssetLoader.animal(url)
            let names = m.meshes.map(\.name)
            let orderOK = names == ["body", "head", "head.thread", "prop.cone", "prop.leaf"]
            let partsOK = m.parts == ["body", "head"]
            let body = m.meshes.first { $0.name == "body" }
            let head = m.meshes.first { $0.name == "head" }
            let thread = m.meshes.first { $0.name == "head.thread" }
            let cone = m.meshes.first { $0.name == "prop.cone" }
            let leaf = m.meshes.first { $0.name == "prop.leaf" }
            // body parts keep their numbers; props sit after them and never become parts
            let partOK = body?.part == 0 && head?.part == 1 && thread?.part == 1
                && cone?.part == 2 && leaf?.part == 3 && m.part("prop.cone") == nil && m.part("prop.leaf") == nil
            // the line primitive kept its JOINTS/WEIGHTS and material
            let threadOK = thread?.isLines == true && thread?.indices.count == 2
                && thread?.joints?.count == 2 && thread?.weights?.count == 2 && thread?.material == 1
            let propSkinnedOK = cone?.isLines == false && cone?.joints?.count == 3 && cone?.weights?.count == 3
                && leaf?.joints?.count == 3
            // the synthetic skinned line follows its bone: joint 1 moved up 1 m carries both endpoints
            var movedOK = false
            var movedDetail: Float = -1
            if let th = thread, let j = th.joints, let w = th.weights {
                var sp: [V3] = [], sn: [V3] = []
                let root = matrix_identity_float4x4
                var up = matrix_identity_float4x4
                up.columns.3 = SIMD4<Float>(0, 1, 0, 1)
                Skinning.apply(th, matrices: [root, up], positions: &sp, normals: &sn)
                var ok = sp.count == th.positions.count && sn.count == sp.count
                for i in 0..<min(sp.count, th.positions.count) {
                    let bind = th.positions[i]
                    // weights follow joint 1, which moved up 1 m
                    let followsBone = Int(j[i].x) == 1 && abs(w[i].x - 1) < 1e-5
                    let exp = followsBone ? bind + V3(0, 1, 0) : bind
                    let d = simd_distance(sp[i], exp)
                    movedDetail = max(movedDetail, d)
                    if d > 1e-4 { ok = false }
                    if !followsBone { ok = false }
                }
                movedOK = ok
            }
            // colour variants: default first, base textures decoded per image index, thread colours converted to sRGB
            let vnames = m.colourVariants.map(\.name)
            let variantOK = vnames == ["light", "dark"] && m.defaultColourVariant == "light"
            func srgb(_ c: Float) -> Float {
                let v = clamp01(c)
                return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
            }
            func firstPixel(_ t: ModelTexture?) -> (Int, Int, Int) {
                guard let t = t, t.pixels.count >= 4 else { return (-1, -1, -1) }
                return (Int(t.pixels[0]), Int(t.pixels[1]), Int(t.pixels[2]))
            }
            let lightTex = m.colourVariant("light")?.baseColor
            let darkTex = m.colourVariant("dark")?.baseColor
            let lp = firstPixel(lightTex), dp = firstPixel(darkTex), bp = firstPixel(m.baseColor)
            let texOK = lightTex?.width == 2 && lightTex?.height == 2 && lightTex?.isSRGB == true
                && abs(lp.0 - 255) <= 2 && lp.1 <= 2 && lp.2 <= 2
                && abs(dp.2 - 255) <= 2 && dp.0 <= 2 && dp.1 <= 2
                && bp == lp
            let lightThread = m.colourVariant("light")?.threadColors[1]
            let darkThread = m.colourVariant("dark")?.threadColors[1]
            let defaultThread = m.threadColors[1]
            let threadColourOK = lightThread.map { abs($0.x - 1) < 1e-4 } ?? false
                && darkThread.map { abs($0.x - srgb(0.2)) < 1e-4 && abs($0.y - srgb(0.2)) < 1e-4 } ?? false
                && defaultThread.map { abs($0.x - srgb(0.6)) < 1e-4 } ?? false
            expect(orderOK && partsOK && partOK && threadOK && propSkinnedOK && movedOK && variantOK && texOK
                   && threadColourOK,
                   "glTF synthetic props, skinned lines and variants",
                   "mesh order \(names) = \(orderOK); parts \(m.parts) (props not parts) = \(partsOK); part numbers body \(body?.part ?? -1), head \(head?.part ?? -1), head.thread \(thread?.part ?? -1), prop.cone \(cone?.part ?? -1), prop.leaf \(leaf?.part ?? -1) = \(partOK); head.thread lines \(thread?.isLines ?? false) joints \(thread?.joints?.count ?? 0) weights \(thread?.weights?.count ?? 0) material \(thread?.material ?? -1) = \(threadOK); prop skins cone \(cone?.joints?.count ?? 0)/\(cone?.weights?.count ?? 0) leaf \(leaf?.joints?.count ?? 0) = \(propSkinnedOK); skinned line moved with joint 1 by 1 m, worst error \(String(format: "%.2e", movedDetail)) = \(movedOK); variants \(vnames) default \(String(describing: m.defaultColourVariant)) = \(variantOK); variant textures light \(lp) dark \(dp) base \(bp) = \(texOK); thread colours light \(String(describing: lightThread)), dark \(String(describing: darkThread)), default factor \(String(describing: defaultThread)) (sRGB \(String(format: "%.3f", srgb(0.2)))) = \(threadColourOK)")

            // malformed variant extras throw a clear error
            func mutate(_ change: (inout [[String: Any]]) -> Void, name: String) -> (ok: Bool, message: String) {
                guard var (json, bin) = try? GLB.load(url),
                      var mats = json["materials"] as? [[String: Any]] else { return (false, "no JSON") }
                change(&mats)
                json["materials"] = mats
                let u = tempDir.appendingPathComponent(name)
                try? makeGLB(json: json, bin: [UInt8](bin)).write(to: u)
                do {
                    _ = try AssetLoader.animal(u)
                    return (false, "did not throw")
                } catch let e as AssetError {
                    return (true, e.message)
                } catch {
                    return (false, "non-AssetError \(error)")
                }
            }
            let badImage = mutate({ mats in
                var extras = (mats[0]["extras"] as? [String: Any]) ?? [:]
                var galley = (extras["galley"] as? [String: Any]) ?? [:]
                var variants = (galley["variants"] as? [String: Any]) ?? [:]
                variants["dark"] = ["baseColor": 99]
                galley["variants"] = variants
                extras["galley"] = galley
                mats[0]["extras"] = extras
            }, name: "bad_variant_image.glb")
            let badType = mutate({ mats in
                mats[0]["extras"] = ["galley": ["variants": [1, 2, 3]]]
            }, name: "bad_variant_type.glb")
            let badColour = mutate({ mats in
                var extras = (mats[1]["extras"] as? [String: Any]) ?? [:]
                var galley = (extras["galley"] as? [String: Any]) ?? [:]
                galley["variants"] = ["light": ["color": ["red", 1, 1]]]
                extras["galley"] = galley
                mats[1]["extras"] = extras
            }, name: "bad_variant_colour.glb")
            let badOK = badImage.ok && badImage.message.contains("dark") && badImage.message.contains("99")
                && badType.ok && badType.message.contains("galley.variants")
                && badColour.ok && badColour.message.contains("color")
            expect(badOK, "glTF bad variant extras",
                   "variant baseColor image 99 throws '\(badImage.message.prefix(80))'; non-object variants throws '\(badType.message.prefix(80))'; non-number variant colour throws '\(badColour.message.prefix(80))'")
        } catch {
            expect(false, "glTF synthetic props, skinned lines and variants", "threw \(error)")
        }
    }
}

// MARK: - helpers

private func fixtureURL(_ name: String) -> URL {
    let fm = FileManager.default
    let cwd = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Tests/Fixtures/\(name)")
    if fm.fileExists(atPath: cwd.path) { return cwd }
    let here = URL(fileURLWithPath: #filePath)
    let root = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return root.appendingPathComponent("Tests/Fixtures/\(name)")
}

private func trs(_ t: V3, _ r: simd_quatf, _ s: V3) -> simd_float4x4 {
    var tm = matrix_identity_float4x4
    tm.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
    let sm = simd_float4x4(diagonal: SIMD4<Float>(s.x, s.y, s.z, 1))
    return tm * simd_float4x4(r) * sm
}

private func appendU32(_ data: inout Data, _ value: UInt32) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

func makeGLB(json: [String: Any], bin: [UInt8]) -> Data {
    let jsonData = (try? JSONSerialization.data(withJSONObject: json, options: [])) ?? Data()
    return makeGLB(jsonData: jsonData, bin: bin)
}

func makeGLB(jsonArray: [Any], bin: [UInt8]) -> Data {
    let jsonData = (try? JSONSerialization.data(withJSONObject: jsonArray, options: [])) ?? Data()
    return makeGLB(jsonData: jsonData, bin: bin)
}

func makeGLB(jsonData input: Data, bin: [UInt8]) -> Data {
    var jsonData = input
    while jsonData.count % 4 != 0 { jsonData.append(0x20) }
    var binData = Data(bin)
    while binData.count % 4 != 0 { binData.append(0) }
    var chunks = Data()
    appendU32(&chunks, UInt32(jsonData.count))
    chunks.append(contentsOf: [0x4A, 0x53, 0x4F, 0x4E]) // JSON
    chunks.append(jsonData)
    if !binData.isEmpty {
        appendU32(&chunks, UInt32(binData.count))
        chunks.append(contentsOf: [0x42, 0x49, 0x4E, 0x00]) // BIN\0
        chunks.append(binData)
    }
    var out = Data()
    out.append(contentsOf: [0x67, 0x6C, 0x54, 0x46]) // glTF
    appendU32(&out, 2)
    appendU32(&out, UInt32(12 + chunks.count))
    out.append(chunks)
    return out
}

struct BinBuilder {
    var bytes: [UInt8] = []
    private var views: [[String: Any]] = []
    private var current: (index: Int, offset: Int, stride: Int?)?
    var bufferViews: [[String: Any]] { views }

    mutating func f32(_ v: Float) {
        var b = v.bitPattern.littleEndian
        withUnsafeBytes(of: &b) { bytes.append(contentsOf: $0) }
    }
    mutating func u32(_ v: UInt32) {
        var b = v.littleEndian
        withUnsafeBytes(of: &b) { bytes.append(contentsOf: $0) }
    }
    mutating func u16(_ v: UInt16) {
        var b = v.littleEndian
        withUnsafeBytes(of: &b) { bytes.append(contentsOf: $0) }
    }
    mutating func append(_ b: [UInt8]) { bytes.append(contentsOf: b) }
    mutating func pad(_ n: Int) { for _ in 0..<n { bytes.append(0) } }
    mutating func begin(stride: Int? = nil) -> Int {
        let index = views.count
        current = (index, bytes.count, stride)
        return index
    }
    mutating func endView(_ index: Int) {
        guard let cur = current, cur.index == index else { return }
        var view: [String: Any] = ["buffer": 0, "byteOffset": cur.offset, "byteLength": bytes.count - cur.offset]
        if let s = cur.stride { view["byteStride"] = s }
        views.append(view)
        current = nil
    }
}


// MARK: - synthetic animal with a skinned line, props and colour variants

/// A solid-colour PNG (2x2) for embedding in a synthetic glTF.
private func solidPNG(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> [UInt8] {
    let w = 2, h = 2
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    for i in 0..<(w * h) {
        pixels[i * 4] = r
        pixels[i * 4 + 1] = g
        pixels[i * 4 + 2] = b
        pixels[i * 4 + 3] = 255
    }
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let image: CGImage? = pixels.withUnsafeMutableBytes { buf -> CGImage? in
        guard let base = buf.baseAddress,
              let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: info) else { return nil }
        return ctx.makeImage()
    }
    guard let cg = image else { return [] }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return [] }
    CGImageDestinationAddImage(dest, cg, nil)
    guard CGImageDestinationFinalize(dest) else { return [] }
    return [UInt8](data as Data)
}

/// A synthetic animal following docs/ASSETS.md: one armature with `root` and `bone` (bone 1 m up), parts
/// `body` and `head`, a skinned line `head.thread` weighted to the bone, two skinned props `prop.cone` and
/// `prop.leaf`, and material extras giving two colour variants (`light` default, `dark`) with base-colour images and
/// thread colours. The material's baseColorFactor is the default thread colour.
func makeVariantPropGLB() -> Data {
    var bin = BinBuilder()
    var accessors: [[String: Any]] = []
    var meshes: [[String: Any]] = []

    func addMesh(_ name: String, positions: [(Float, Float, Float)],
                 normals: [(Float, Float, Float)]? = nil, uvs: [(Float, Float)]? = nil,
                 joints: [[UInt8]], weights: [[Float]], indices: [UInt16], mode: Int, material: Int) -> Int {
        let posView = bin.begin()
        for p in positions { bin.f32(p.0); bin.f32(p.1); bin.f32(p.2) }
        bin.endView(posView)
        var attrs: [String: Any] = [:]
        attrs["POSITION"] = accessors.count
        accessors.append(["bufferView": posView, "componentType": 5126, "count": positions.count, "type": "VEC3"])
        if let normals = normals {
            let v = bin.begin()
            for n in normals { bin.f32(n.0); bin.f32(n.1); bin.f32(n.2) }
            bin.endView(v)
            attrs["NORMAL"] = accessors.count
            accessors.append(["bufferView": v, "componentType": 5126, "count": normals.count, "type": "VEC3"])
        }
        if let uvs = uvs {
            let v = bin.begin()
            for t in uvs { bin.f32(t.0); bin.f32(t.1) }
            bin.endView(v)
            attrs["TEXCOORD_0"] = accessors.count
            accessors.append(["bufferView": v, "componentType": 5126, "count": uvs.count, "type": "VEC2"])
        }
        let jv = bin.begin()
        for j in joints { bin.append(j) }
        bin.endView(jv)
        attrs["JOINTS_0"] = accessors.count
        accessors.append(["bufferView": jv, "componentType": 5121, "count": joints.count, "type": "VEC4"])
        let wv = bin.begin()
        for w in weights { for c in w { bin.f32(c) } }
        bin.endView(wv)
        attrs["WEIGHTS_0"] = accessors.count
        accessors.append(["bufferView": wv, "componentType": 5126, "count": weights.count, "type": "VEC4"])
        let iv = bin.begin()
        for i in indices { bin.u16(i) }
        bin.endView(iv)
        let idxAcc = accessors.count
        accessors.append(["bufferView": iv, "componentType": 5123, "count": indices.count, "type": "SCALAR"])
        let mi = meshes.count
        meshes.append(["name": name, "primitives": [["attributes": attrs, "indices": idxAcc, "mode": mode,
                                                     "material": material]]])
        return mi
    }

    let onRoot: [[UInt8]] = [[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]]
    let onBone: [[UInt8]] = [[1, 0, 0, 0], [1, 0, 0, 0], [1, 0, 0, 0]]
    let wRoot: [[Float]] = [[1, 0, 0, 0], [1, 0, 0, 0], [1, 0, 0, 0]]
    let wBone: [[Float]] = [[1, 0, 0, 0], [1, 0, 0, 0], [1, 0, 0, 0]]
    let faceN: [(Float, Float, Float)] = [(0, 0, 1), (0, 0, 1), (0, 0, 1)]
    let triUV: [(Float, Float)] = [(0, 0), (1, 0), (0, 1)]
    let triIdx: [UInt16] = [0, 1, 2]

    let body = addMesh("body", positions: [(-0.2, 0, 0), (0.2, 0, 0), (0, 0.5, 0)], normals: faceN, uvs: triUV,
                       joints: onRoot, weights: wRoot, indices: triIdx, mode: 4, material: 0)
    let head = addMesh("head", positions: [(-0.1, 0.5, 0), (0.1, 0.5, 0), (0, 0.8, 0)], normals: faceN, uvs: triUV,
                       joints: onRoot, weights: wRoot, indices: triIdx, mode: 4, material: 0)
    let thread = addMesh("head.thread", positions: [(0, 0.8, 0), (0, 1.0, 0)],
                         joints: [[1, 0, 0, 0], [1, 0, 0, 0]], weights: [[1, 0, 0, 0], [1, 0, 0, 0]],
                         indices: [0, 1], mode: 1, material: 1)
    let cone = addMesh("prop.cone", positions: [(0.3, 0, 0), (0.5, 0, 0), (0.4, 0.2, 0)], normals: faceN, uvs: triUV,
                       joints: onBone, weights: wBone, indices: triIdx, mode: 4, material: 0)
    let leaf = addMesh("prop.leaf", positions: [(-0.5, 0, 0), (-0.3, 0, 0), (-0.4, 0.2, 0)], normals: faceN,
                       uvs: triUV, joints: onBone, weights: wBone, indices: triIdx, mode: 4, material: 0)

    // inverse bind: root identity, bone at (0, 1, 0) so its inverse bind translates by (0, -1, 0)
    let ibmView = bin.begin()
    for v: Float in [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1,
                     1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, -1, 0, 1] { bin.f32(v) }
    bin.endView(ibmView)
    let ibmAccessor = accessors.count
    accessors.append(["bufferView": ibmView, "componentType": 5126, "count": 2, "type": "MAT4"])

    let lightView = bin.begin()
    bin.append(solidPNG(255, 0, 0))
    bin.endView(lightView)
    let darkView = bin.begin()
    bin.append(solidPNG(0, 0, 255))
    bin.endView(darkView)

    let nodes: [[String: Any]] = [
        ["name": "rig", "children": [1, 3, 4, 5, 6, 7], "extras": ["galley": ["parts": ["body", "head"]]]],
        ["name": "root", "children": [2]],
        ["name": "bone", "translation": [0, 1, 0]],
        ["name": "body", "mesh": body, "skin": 0],
        ["name": "head", "mesh": head, "skin": 0],
        ["name": "head.thread", "mesh": thread, "skin": 0],
        ["name": "prop.cone", "mesh": cone, "skin": 0],
        ["name": "prop.leaf", "mesh": leaf, "skin": 0],
    ]
    let materials: [[String: Any]] = [
        ["name": "body",
         "pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicFactor": 0],
         "extras": ["galley": ["variant": "light",
                               "variants": ["light": ["baseColor": 0], "dark": ["baseColor": 1]]]]],
        ["name": "thread",
         "pbrMetallicRoughness": ["baseColorFactor": [0.6, 0.6, 0.6, 1]],
         "extras": ["galley": ["variants": ["light": ["color": [1, 1, 1, 1]],
                                            "dark": ["color": [0.2, 0.2, 0.2, 1]]]]]],
    ]
    let json: [String: Any] = [
        "asset": ["version": "2.0"],
        "scene": 0,
        "scenes": [["nodes": [0]]],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "textures": [["source": 0]],
        "images": [
            ["name": "light", "bufferView": lightView, "mimeType": "image/png"],
            ["name": "dark", "bufferView": darkView, "mimeType": "image/png"],
        ],
        "skins": [["joints": [1, 2], "inverseBindMatrices": ibmAccessor]],
        "accessors": accessors,
        "bufferViews": bin.bufferViews,
        "buffers": [["byteLength": bin.bytes.count]],
    ]
    return makeGLB(json: json, bin: bin.bytes)
}

// MARK: - synthetic layout with variants

/// A synthetic place layout following docs/ASSETS.md: a flat 20 x 20 m terrain, a plain `trunk.1`, a variant
/// `trunk.aspen.1`, a distant skyline `rock.far.1`, a trunk landmark with `extras.galley.radius`, a scratch whose
/// scale gives radius and half height, `lm.lookout.0`, a cache and a dig. The glTF materials are named after other
/// materials on purpose: the engine must read the material and the variant from the mesh name.
func makeVariantLayoutGLB() -> Data {
    var bin = BinBuilder()
    var accessors: [[String: Any]] = []
    var meshes: [[String: Any]] = []

    func addMesh(_ name: String, _ positions: [(Float, Float, Float)], _ indices: [UInt16], material: Int) -> Int {
        let posView = bin.begin()
        for p in positions { bin.f32(p.0); bin.f32(p.1); bin.f32(p.2) }
        bin.endView(posView)
        let idxView = bin.begin()
        for i in indices { bin.u16(i) }
        bin.endView(idxView)
        let posAcc = accessors.count
        accessors.append(["bufferView": posView, "componentType": 5126, "count": positions.count, "type": "VEC3"])
        accessors.append(["bufferView": idxView, "componentType": 5123, "count": indices.count, "type": "SCALAR"])
        let mesh = meshes.count
        meshes.append(["name": name, "primitives": [["attributes": ["POSITION": posAcc], "indices": posAcc + 1,
                                                       "mode": 4, "material": material]]])
        return mesh
    }

    func quad(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float, _ z: Float) -> [(Float, Float, Float)] {
        [(x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)]
    }
    let quadIdx: [UInt16] = [0, 1, 2, 0, 2, 3]

    let terrain = addMesh("terrain", [(-10, 0, -10), (10, 0, -10), (10, 0, 10), (-10, 0, 10)], quadIdx, material: 2)
    let trunk = addMesh("trunk.1", quad(-2.4, -1.6, 0, 3, -2), quadIdx, material: 2)
    let aspen = addMesh("trunk.aspen.1", quad(1.6, 2.4, 0, 3, -2), quadIdx, material: 0)
    let far = addMesh("rock.far.1", quad(-15, 15, 2, 10, -80), quadIdx, material: 1)

    let sceneNodes = [0, 1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15]
    let nodes: [[String: Any]] = [
        ["name": "camera.hero", "camera": 0, "translation": [0, 1.2, 8]],
        ["name": "terrain", "mesh": terrain],
        ["name": "trunk.1", "mesh": trunk],
        ["name": "trunk.aspen.1", "mesh": aspen],
        ["name": "rock.far.1", "mesh": far],
        ["name": "lm.trunk.1", "translation": [-2, 0, -2], "extras": ["galley": ["radius": 0.37]], "children": [6]],
        ["name": "b", "translation": [0, 2.5, 0]],
        ["name": "lm.perch.2", "translation": [-1, 1.8, -1], "extras": ["galley": ["radius": -0.5]]],
        ["name": "lm.scratch.1", "translation": [2, 0.5, -2], "scale": [0.25, 0.6, 0.25]],
        ["name": "lm.lookout.0", "translation": [0, 1.4, -3], "scale": [0.45, 0.4, 0.35]],
        ["name": "lm.lookout.1", "translation": [4, 3, -4]],
        ["name": "lm.cache.1", "translation": [1, 2.5, -1], "scale": [0.17, 0.25, 0.17]],
        ["name": "lm.dig.1", "translation": [-1, 0.1, -1], "scale": [0.5, 0.2, 0.4]],
        ["name": "lm.start.ground", "translation": [0, 0, 0]],
        ["name": "lm.start.trees", "translation": [0, 1.8, -1]],
        ["name": "lm.start.air", "translation": [0, 2.2, -1]],
    ]
    let json: [String: Any] = [
        "asset": ["version": "2.0"],
        "scene": 0,
        "scenes": [["nodes": sceneNodes]],
        "nodes": nodes,
        "meshes": meshes,
        "materials": [["name": "rock"], ["name": "trunk"], ["name": "ground"]],
        "cameras": [["type": "perspective", "perspective": ["yfov": 0.69395518, "znear": 0.1, "zfar": 500]]],
        "accessors": accessors,
        "bufferViews": bin.bufferViews,
        "buffers": [["byteLength": bin.bytes.count]],
    ]
    return makeGLB(json: json, bin: bin.bytes)
}
