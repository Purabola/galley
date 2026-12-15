// Galley V2 import: a creature drawn from an imported glTF animal (ModelAsset), with its clips, cross-fade, aiming,
// linear-blend skinning and the shared model look rules. The contract for the asset files is docs/ASSETS.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// One feature of an animal's mask texture (blue): the centre of a connected blue region, found once when the model
/// is loaded, which the creature projects as a single dot on its surface.
public struct ModelFeature {
    /// the centroid of the region in the mask's UV space
    public let uv: SIMD2<Float>
    /// the largest mask blue of the region, 0...1: what kind of feature it is, by the look's ranges
    public let blue: Float
    /// the mesh whose UV triangle holds the centre
    public let mesh: Int
    /// the three vertex indices of that triangle in the mesh
    public let corners: (Int, Int, Int)
    /// the barycentric weights of the centre in that triangle
    public let bary: V3

    public init(uv: SIMD2<Float>, blue: Float, mesh: Int, corners: (Int, Int, Int), bary: V3) {
        self.uv = uv
        self.blue = blue
        self.mesh = mesh
        self.corners = corners
        self.bary = bary
    }
}

/// One animal model as the engine uses it: the asset, the feature dots of its mask, and its body length along the
/// facing axis, which sets how a species `size` scales it.
public struct CompiledModel {
    public let asset: ModelAsset
    public let features: [ModelFeature]
    /// along the facing axis (+Z), in the model's own metres: the `body` part when it has one, else the whole bounds
    public let bodyLength: Float
    /// true for the placeholder ellipsoid used when the asset file is missing or could not be read
    public let isPlaceholder: Bool

    public init(asset: ModelAsset, features: [ModelFeature], bodyLength: Float, isPlaceholder: Bool) {
        self.asset = asset
        self.features = features
        self.bodyLength = bodyLength
        self.isPlaceholder = isPlaceholder
    }
}

/// A species drawn from an imported glTF animal. Each species loads its `ModelAsset` once (cached by key; a missing
/// or unreadable file falls back to a small placeholder ellipsoid and logs once). The base class give the animal a
/// simple life: it wanders between places on the ground with `walk` at the clip's own speed so feet do not slide,
/// stops with `idle`, sits now and then, and glances at the eye. Subclasses override `chooseClip(world:)` and
/// `step(dt:world:)` to drive their own behaviour, and `look` to tune the glyph rules.
open class ModelCreature: Creature {
    // MARK: species

    /// The species description. Every concrete model creature overrides this.
    open class var species: Species {
        Species(key: "model", name: "model", names: "models", title: "Model",
                about: "An imported model animal.", realms: [.ground], home: [], size: 1, most: 1, parts: 8, heft: 1)
    }

    /// The model key: the species' own key unless a subclass overrides it.
    open class var modelKey: String { species.key }

    /// The asset file key: the file name without its extension, `<key>.glb`, and the `<key>_mask.png` beside it.
    /// Defaults to the species key; a species that imports an asset exported under another name overrides this.
    open class var assetKey: String { modelKey }

    // MARK: loading

    private static var cache: [String: CompiledModel] = [:]
    /// how many missing or unreadable models have been logged so far (one per key, never more)
    public private(set) static var missingAssetLogs = 0

    /// The package root, found from this file's path.
    private static var packageRoot: URL {
        let here = URL(fileURLWithPath: #filePath)
        return here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Where an animal's `.glb` is looked for: `<repo>/assets/export/animals/<key>.glb`, then
    /// `<repo>/Tests/Fixtures/<key>.glb`. A key with a path separator or `..` finds nothing.
    public static func findAssetURL(forKey key: String) -> URL? {
        guard !key.isEmpty, !key.contains("/"), !key.contains("\\"), !key.contains("..") else { return nil }
        let fm = FileManager.default
        let root = packageRoot
        let candidates = [
            root.appendingPathComponent("assets/export/animals/\(key).glb"),
            root.appendingPathComponent("Tests/Fixtures/\(key).glb"),
        ]
        for url in candidates where fm.fileExists(atPath: url.path) { return url }
        return nil
    }

    /// The compiled model of a species key, loaded once and kept. A missing or unreadable file gives the placeholder
    /// ellipsoid and logs one line to standard error; it never throws or crashes.
    public static func compiledModel(_ key: String) -> CompiledModel {
        if let hit = cache[key] { return hit }
        let built = compile(key)
        cache[key] = built
        return built
    }

    /// The asset of a species key, loaded and cached as `compiledModel` does.
    public static func asset(forKey key: String) -> ModelAsset { compiledModel(key).asset }

    private static func compile(_ key: String) -> CompiledModel {
        guard let url = findAssetURL(forKey: key) else {
            logMissing("wild: model '\(key)' not found (looked in assets/export/animals and Tests/Fixtures); using the placeholder ellipsoid")
            let ph = placeholder(key: key)
            return CompiledModel(asset: ph, features: [], bodyLength: bodyLength(of: ph), isPlaceholder: true)
        }
        do {
            var asset = try AssetLoader.animal(url)
            if asset.key.isEmpty { asset.key = key }
            return CompiledModel(asset: asset, features: maskFeatures(of: asset), bodyLength: bodyLength(of: asset),
                                 isPlaceholder: false)
        } catch {
            logMissing("wild: model '\(key)' at \(url.path) could not be loaded (\(error)); using the placeholder ellipsoid")
            let ph = placeholder(key: key)
            return CompiledModel(asset: ph, features: [], bodyLength: bodyLength(of: ph), isPlaceholder: true)
        }
    }

    private static func logMissing(_ message: String) {
        missingAssetLogs += 1
        if let data = (message + "\n").data(using: .utf8) { FileHandle.standardError.write(data) }
    }

    /// A small ellipsoid standing on the ground, for a model whose file is missing: one part (`body`), no skeleton,
    /// no clips, no textures. UVs run around and along it so the look rules still have something to read.
    public static func placeholder(key: String) -> ModelAsset {
        let rings = 6, around = 8
        let rx: Float = 0.16, ry: Float = 0.19, rz: Float = 0.42, cy: Float = 0.32
        var positions: [V3] = []
        var normals: [V3] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity((rings + 1) * (around + 1))
        for i in 0...rings {
            let a = Float.pi * Float(i) / Float(rings)
            for j in 0...around {
                let b = TAU * Float(j) / Float(around)
                let nx = sin(a) * cos(b), ny = cos(a), nz = sin(a) * sin(b)
                positions.append(V3(rx * nx, cy + ry * ny, rz * nz))
                normals.append(norm(V3(nx / rx, ny / ry, nz / rz), V3(0, 1, 0)))
                uvs.append(SIMD2<Float>(Float(j) / Float(around), Float(i) / Float(rings)))
            }
        }
        for i in 0..<rings {
            for j in 0..<around {
                let a = UInt32(i * (around + 1) + j)
                let b = a + UInt32(around + 1)
                let c = a + 1
                let d = b + 1
                indices.append(contentsOf: [a, b, c, c, b, d])
            }
        }
        let mesh = ModelMesh(name: "body", part: 0, positions: positions, normals: normals, uvs: uvs,
                             indices: indices, isLines: false, material: 0)
        return ModelAsset(key: key, parts: ["body"], meshes: [mesh], skeleton: nil, clips: [:],
                          bounds: (min: V3(-rx, 0, -rz), max: V3(rx, cy + ry, rz)))
    }

    /// The model's length along its facing axis (+Z): the `body` part when there is one, else the whole bounds.
    private static func bodyLength(of asset: ModelAsset) -> Float {
        if let bodyPart = asset.part("body") {
            var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
            var found = false
            for m in asset.meshes where m.part == bodyPart && !m.isLines {
                for p in m.positions where p.z.isFinite {
                    lo = min(lo, p.z)
                    hi = max(hi, p.z)
                    found = true
                }
            }
            if found && hi - lo > 1e-3 { return hi - lo }
        }
        let d = asset.bounds.max.z - asset.bounds.min.z
        return d.isFinite && d > 1e-3 ? d : 1
    }

    // MARK: mask features

    /// Every connected blue region of the mask, with the centroid and the mesh triangle that holds it. Blue is data
    /// that is not sRGB: a region is pixels with blue above 6%, its kind its largest blue value, read later by the
    /// species' `look` ranges. Computed once per model.
    private static func maskFeatures(of asset: ModelAsset) -> [ModelFeature] {
        guard let mask = asset.mask, mask.width > 0, mask.height > 0,
              mask.pixels.count >= mask.width * mask.height * 4 else { return [] }
        let w = mask.width, h = mask.height
        let px = mask.pixels
        let threshold: UInt8 = 24
        let total = w * h
        var visited = [Bool](repeating: false, count: total)
        var stack: [Int] = []
        var region: [Int] = []
        var out: [ModelFeature] = []
        for start in 0..<total {
            if visited[start] || px[start * 4 + 2] < threshold { continue }
            stack.removeAll(keepingCapacity: true)
            region.removeAll(keepingCapacity: true)
            stack.append(start)
            visited[start] = true
            var sumX: Double = 0, sumY: Double = 0
            var maxBlue: UInt8 = 0
            while let i = stack.popLast() {
                region.append(i)
                let x = i % w, y = i / w
                let b = px[i * 4 + 2]
                if b > maxBlue { maxBlue = b }
                sumX += Double(x) + 0.5
                sumY += Double(y) + 0.5
                if x > 0 {
                    let j = i - 1
                    if !visited[j] && px[j * 4 + 2] >= threshold { visited[j] = true; stack.append(j) }
                }
                if x + 1 < w {
                    let j = i + 1
                    if !visited[j] && px[j * 4 + 2] >= threshold { visited[j] = true; stack.append(j) }
                }
                if y > 0 {
                    let j = i - w
                    if !visited[j] && px[j * 4 + 2] >= threshold { visited[j] = true; stack.append(j) }
                }
                if y + 1 < h {
                    let j = i + w
                    if !visited[j] && px[j * 4 + 2] >= threshold { visited[j] = true; stack.append(j) }
                }
            }
            guard !region.isEmpty else { continue }
            let count = Double(region.count)
            let uv = SIMD2<Float>(Float(sumX / count / Double(w)), Float(sumY / count / Double(h)))
            if let hit = locate(uv: uv, in: asset.meshes) {
                out.append(ModelFeature(uv: uv, blue: Float(maxBlue) / 255, mesh: hit.mesh, corners: hit.corners,
                                        bary: hit.bary))
            }
        }
        return out
    }

    private struct FeatureHit {
        let mesh: Int
        let corners: (Int, Int, Int)
        let bary: V3
    }

    /// The surface point whose UV is `uv`: the mesh triangle that holds it most comfortably, else the nearest
    /// vertex within 2% of the texture.
    private static func locate(uv: SIMD2<Float>, in meshes: [ModelMesh]) -> FeatureHit? {
        var best: FeatureHit?
        var bestScore: Float = -Float.greatestFiniteMagnitude
        for (mi, mesh) in meshes.enumerated() where !mesh.isLines {
            let n = mesh.positions.count
            guard n > 0, mesh.uvs.count == n, mesh.indices.count >= 3 else { continue }
            var loU = Float.greatestFiniteMagnitude, hiU = -Float.greatestFiniteMagnitude
            var loV = Float.greatestFiniteMagnitude, hiV = -Float.greatestFiniteMagnitude
            for q in mesh.uvs where q.x.isFinite && q.y.isFinite {
                loU = min(loU, q.x); hiU = max(hiU, q.x)
                loV = min(loV, q.y); hiV = max(hiV, q.y)
            }
            if uv.x < loU - 2e-3 || uv.x > hiU + 2e-3 || uv.y < loV - 2e-3 || uv.y > hiV + 2e-3 { continue }
            var k = 0
            while k + 2 < mesh.indices.count {
                let i0 = Int(mesh.indices[k]), i1 = Int(mesh.indices[k + 1]), i2 = Int(mesh.indices[k + 2])
                k += 3
                guard i0 < n, i1 < n, i2 < n else { continue }
                let a = mesh.uvs[i0], b = mesh.uvs[i1], c = mesh.uvs[i2]
                let v0x = b.x - a.x, v0y = b.y - a.y
                let v1x = c.x - a.x, v1y = c.y - a.y
                let v2x = uv.x - a.x, v2y = uv.y - a.y
                let den = v0x * v1y - v1x * v0y
                guard abs(den) > 1e-12 else { continue }
                let w1 = (v2x * v1y - v1x * v2y) / den
                let w2 = (v0x * v2y - v2x * v0y) / den
                let w0 = 1 - w1 - w2
                let m = min(w0, min(w1, w2))
                if m >= -2e-3 && m > bestScore {
                    bestScore = m
                    best = FeatureHit(mesh: mi, corners: (i0, i1, i2), bary: V3(w0, w1, w2))
                }
            }
        }
        if let b = best { return b }
        var near: FeatureHit?
        var nearD: Float = 0.02 * 0.02
        for (mi, mesh) in meshes.enumerated() where !mesh.isLines {
            let n = mesh.positions.count
            for (i, q) in mesh.uvs.enumerated() where i < n {
                guard q.x.isFinite, q.y.isFinite else { continue }
                let dx = q.x - uv.x, dy = q.y - uv.y
                let d = dx * dx + dy * dy
                if d < nearD {
                    nearD = d
                    near = FeatureHit(mesh: mi, corners: (i, i, i), bary: V3(1, 0, 0))
                }
            }
        }
        return near
    }

    // MARK: state

    /// What the base behaviour is doing.
    public enum Activity: String {
        case idle, walk, sit, stand
    }

    /// The compiled model of this species: asset, feature dots, body length.
    public let compiled: CompiledModel
    /// The animal's imported asset.
    public var asset: ModelAsset { compiled.asset }

    public var pos: V3
    public private(set) var vel: V3 = .zero
    private var faceDir: V3 = V3(0, 0, 1)
    /// a unit vector, level: where its front points
    public var facing: V3 {
        get { faceDir }
        set {
            let x = newValue.x.isFinite ? newValue.x : 0
            let z = newValue.z.isFinite ? newValue.z : 1
            faceDir = norm(V3(x, 0, z), V3(0, 0, 1))
        }
    }
    public var size: Float
    public var radius: Float { 0.22 * modelSize }
    public var reach: Float { 0.42 * modelSize }
    public var alarm: Float { 0 }
    /// the clip it is in now
    public var mood: String { currentClip }

    /// the clip it is in now
    public private(set) var currentClip: String = ""
    /// the clip it is fading out of, "" when not fading
    public private(set) var previousClip: String = ""
    /// the weight of the current clip in the cross-fade: 0 is all previous, 1 is all current
    public private(set) var fade: Float = 1
    /// seconds into the current clip
    public var clipTime: Float = 0
    /// seconds into the previous clip while a cross-fade is running
    public private(set) var previousTime: Float = 0
    /// the world point it looks at with `neck` and `head`, if any
    public var lookTarget: V3? = nil
    /// how much the aim is applied, 0...1
    public var lookWeight: Float = 0
    /// how far the aim may turn `head` (the neck takes up to 55% of that), radians
    public var aimLimit: Float = 0.7
    /// a multiplier on clip playback (the base behaviour's gait scale is on top of it)
    public var playback: Float = 1
    /// the look rules: ramp, marks, feature glyphs and colour floors, overridable per species
    open var look: ModelLook = ModelLook()
    /// what the base behaviour is doing now
    public var activity: Activity = .idle
    /// the speed knob, 1 as usual
    public var speedKnob: Float = 1

    private var fadeTime: Float = 0
    private let id: Int
    private var dice: RNG
    private var goal: V3 = .zero
    private var modeLeft: Float = 0
    private var groundSpeed: Float = 0
    private var lookLeft: Float = 0
    private var nextLookIn: Float = 5

    /// Across its body, or the species' usual size when the option is not a number or not positive.
    private var modelSize: Float { size.isFinite && size > 0 ? size : max(Self.species.size, 0.01) }

    /// The model's own metres to world metres: its `size` over its body length along the facing axis. The feet of a
    /// `walk` clip advance `clip.speed` model-metres a second, so in the world they advance `clip.speed * modelScale`.
    public var modelScale: Float {
        let b = compiled.bodyLength
        return b.isFinite && b > 1e-5 ? modelSize / b : 1
    }

    /// How fast its `walk` clip's feet move over the ground, world metres a second.
    public var walkSpeed: Float {
        let sp = compiled.asset.clips["walk"]?.speed ?? 0
        let base = sp.isFinite && sp > 0 ? sp : 0.8
        return base * modelScale
    }

    /// The default colour for a model with no base-colour texture.
    public static let defaultBase = rgb(214, 176, 128)

    // MARK: life

    public required init(_ birth: Birth) {
        compiled = ModelCreature.compiledModel(Self.assetKey)
        size = birth.size
        id = birth.id
        dice = birth.dice
        let s = size.isFinite && size > 0 ? size : max(Self.species.size, 0.01)
        let r = 0.22 * s
        let room = birth.world.room
        let start = room.landmarks(.start(.ground)).first?.at ?? room.stand(room.eye)
        var at = start
        if birth.index > 0 {
            let side: Float = birth.index % 2 == 0 ? -1 : 1
            at = start + V3(side * 1.5 * s * Float((birth.index + 1) / 2), 0, -0.5 * s * Float(birth.index))
            at = room.stand(at)
        }
        if birth.scattered { at = room.somewhereOnGround(&dice) }
        let g = room.ground(at.x, at.z)
        pos = V3(at.x, (g.isFinite ? g : 0) + r, at.z)
        let yaw = dice.range(-0.35, 0.35) + (dice.uni() < 0.5 ? 0 : .pi)
        faceDir = V3(sin(yaw), 0, cos(yaw))
        goal = room.somewhereOnGround(&dice)
        activity = .idle
        modeLeft = dice.range(0.6, 2.2)
        nextLookIn = dice.range(2.5, 7)
        currentClip = resolveClip("idle")
        previousClip = ""
        fade = 1
        clipTime = 0
    }

    open func set(_ knob: String, to value: Float) {
        if knob == "speed" {
            speedKnob = value.isFinite ? clampf(value, 0.05, 3) : 1
        }
    }

    open func wake(world: World) {
        let room = world.room
        let r = radius
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) {
            let at = room.stand(room.eye)
            pos = V3(at.x, groundHeight(room, at.x, at.z) + r, at.z)
        } else {
            pos = keepOnGround(pos, room, r)
        }
    }

    open func shove(_ by: V3) {
        let n = pos + by
        if n.x.isFinite && n.y.isFinite && n.z.isFinite { pos = n }
    }

    open func pushOut(_ p: V3, margin: Float) -> V3? {
        let d = p - pos, l = simd_length(d), r = 0.45 * modelSize + (margin.isFinite ? margin : 0)
        guard l < r, l > 1e-5, l.isFinite else { return nil }
        return pos + d * (r / l)
    }

    open func step(dt: Float, world: World) {
        let h = dt.isFinite && dt > 0 ? min(dt, 0.1) : 0
        stepBase(h, world: world)
    }

    // MARK: clips

    /// The clip a name resolves to: itself when the asset has it, else `idle`, else its first clip alphabetically,
    /// else "" (the rest pose).
    public func resolveClip(_ name: String) -> String {
        let clips = compiled.asset.clips
        if clips[name] != nil { return name }
        if clips["idle"] != nil { return "idle" }
        return clips.keys.sorted().first ?? ""
    }

    public func hasClip(_ name: String) -> Bool { compiled.asset.clips[name] != nil }

    /// Switches to a clip, cross-fading from the one playing over `duration` seconds. The same clip again is a
    /// no-op. With a duration of zero the switch is immediate.
    public func play(_ name: String, fade duration: Float = 0.22) {
        let resolved = resolveClip(name)
        if resolved == currentClip { return }
        previousClip = currentClip
        previousTime = clipTime
        currentClip = resolved
        clipTime = 0
        let d = duration.isFinite ? max(duration, 0) : 0
        fadeTime = d
        fade = (d > 0 && !previousClip.isEmpty) ? 0 : 1
    }

    /// The clip the base behaviour picks for what the animal is doing now; subclasses override to choose their own.
    open func chooseClip(world: World) -> String {
        switch activity {
        case .walk:
            return "walk"
        case .idle:
            return "idle"
        case .sit:
            if hasClip("sit.idle"), let sit = compiled.asset.clips["sit"],
               sit.duration.isFinite, clipTime >= sit.duration - 0.05 { return "sit.idle" }
            return "sit"
        case .stand:
            return "stand"
        }
    }

    /// How long the cross-fade into a clip lasts.
    open func transitionFade(to clip: String) -> Float {
        clip == "sit" || clip == "stand" ? 0.35 : 0.2
    }

    /// How fast a clip plays: `playback`, and for `walk` the speed the animal is really going over the ground over
    /// the clip's own speed, so its feet stay in step with its body.
    open func clipRate(_ name: String) -> Float {
        var r = playback.isFinite && playback > 0 ? playback : 1
        if name == "walk" {
            let w = walkSpeed
            if w > 1e-4 { r *= clampf(groundSpeed / w, 0.05, 2.5) }
        }
        return r.isFinite && r > 0 ? r : 0
    }

    /// Advances the current and previous clip clocks by `dt` seconds and the cross-fade weight.
    public func advanceClips(_ dt: Float) {
        let h = dt.isFinite && dt > 0 ? dt : 0
        if let clip = compiled.asset.clips[currentClip] {
            clipTime += h * clipRate(currentClip)
            if !clipTime.isFinite { clipTime = 0 }
            if clip.duration.isFinite && clip.duration > 0 {
                if clip.loop {
                    clipTime -= (clipTime / clip.duration).rounded(.down) * clip.duration
                    if clipTime < 0 || clipTime >= clip.duration { clipTime = 0 }
                } else {
                    clipTime = clampf(clipTime, 0, clip.duration)
                }
            }
        } else {
            clipTime += h
        }
        if fade < 1 {
            previousTime += h
            if let pclip = compiled.asset.clips[previousClip], pclip.duration.isFinite, pclip.duration > 0 {
                if pclip.loop {
                    previousTime -= (previousTime / pclip.duration).rounded(.down) * pclip.duration
                    if previousTime < 0 || previousTime >= pclip.duration { previousTime = 0 }
                } else {
                    previousTime = clampf(previousTime, 0, pclip.duration)
                }
            }
            fade = fadeTime > 0 ? min(1, fade + h / fadeTime) : 1
            if fade >= 1 {
                fade = 1
                previousClip = ""
            }
        }
    }

    // MARK: pose

    /// The pose the clips give at the current state, cross-faded. No aim is applied.
    public func currentPose() -> Pose {
        let skel = compiled.asset.skeleton ?? ModelSkeleton()
        var pose = Pose.sample(clip: compiled.asset.clips[currentClip], at: clipTime, rest: skel)
        let w = fade.isFinite ? clamp01(fade) : 0
        if w < 1, !previousClip.isEmpty {
            let prev = Pose.sample(clip: compiled.asset.clips[previousClip], at: previousTime, rest: skel)
            pose = Pose.blend(prev, pose, weight: w)
        }
        return pose
    }

    /// The pose drawn now: the clips' pose with the aim toward `lookTarget` applied at `lookWeight`.
    public func posedForDraw() -> Pose {
        var pose = currentPose()
        if let skel = compiled.asset.skeleton, let target = lookTarget {
            let w = lookWeight.isFinite ? clamp01(lookWeight) : 0
            if w > 0.001 { pose.aimHead(at: target, weight: w, limit: aimLimit, skeleton: skel) }
        }
        return pose
    }

    /// What kind of feature a mask blue value is, by this species' look: 1 eye, 2 nose, 3 mouth, 0 none.
    public func featureKind(blue: Float) -> Int {
        guard blue.isFinite else { return 0 }
        if blue >= look.eyeMin { return 1 }
        if look.noseRange.contains(blue) { return 2 }
        if look.mouthRange.contains(blue) { return 3 }
        return 0
    }

    // MARK: base behaviour

    /// The base look routine: now and then, when not walking, it turns to look at the eye for a moment and then
    /// looks away again. The weight eases in and out.
    open func updateLook(dt: Float, world: World) {
        let h = dt.isFinite && dt > 0 ? dt : 0
        if lookLeft > 0 { lookLeft -= h }
        if let target = lookTarget, !(target.x.isFinite && target.y.isFinite && target.z.isFinite) {
            lookTarget = nil
            lookLeft = 0
        }
        let want: Float = lookTarget != nil && lookLeft > 0 ? 1 : 0
        if !lookWeight.isFinite { lookWeight = 0 }
        lookWeight += (want - lookWeight) * min(h * 4, 1)
        if want == 0 && lookWeight < 0.02 {
            lookWeight = 0
            lookTarget = nil
        }
        if lookWeight < 0 { lookWeight = 0 }
        if lookWeight > 1 { lookWeight = 1 }
        nextLookIn -= h
        if nextLookIn <= 0 && lookTarget == nil {
            nextLookIn = dice.range(6, 16)
            if activity != .walk && activity != .stand {
                lookTarget = world.room.eye
                lookLeft = dice.range(1.6, 3.6)
            }
        }
    }

    private func groundHeight(_ room: Room, _ x: Float, _ z: Float) -> Float {
        let g = room.ground(x, z)
        return g.isFinite ? g : 0
    }

    private func keepOnGround(_ p: V3, _ room: Room, _ r: Float) -> V3 {
        let q = room.fit(p, radius: r)
        return V3(q.x, groundHeight(room, q.x, q.z) + r, q.z)
    }

    private func pickGoal(_ room: Room) {
        let s = modelSize
        var best = room.somewhereOnGround(&dice)
        for _ in 0..<3 {
            let dx = best.x - pos.x, dz = best.z - pos.z
            if dx * dx + dz * dz >= s * s { break }
            best = room.somewhereOnGround(&dice)
        }
        goal = best
    }

    private func stepBase(_ h: Float, world: World) {
        let room = world.room
        let s = modelSize
        let r = radius
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) || (pos.x.isFinite && abs(pos.x) > 100) {
            let at = room.stand(room.eye)
            pos = V3(at.x, groundHeight(room, at.x, at.z) + r, at.z)
            vel = .zero
            groundSpeed = 0
        }
        if !(faceDir.x.isFinite && faceDir.z.isFinite) { faceDir = V3(0, 0, 1) }
        var f = norm(V3(faceDir.x, 0, faceDir.z), V3(0, 0, 1))

        modeLeft -= h
        switch activity {
        case .walk:
            let to = goal - pos
            let gx = to.x.isFinite ? to.x : 0, gz = to.z.isFinite ? to.z : 0
            let dist = (gx * gx + gz * gz).squareRoot()
            if dist < 0.22 * s || modeLeft <= 0 {
                activity = .idle
                modeLeft = dice.range(1.2, 4.0)
                groundSpeed = 0
                vel = .zero
            } else {
                var want = norm(V3(gx, 0, gz), f)
                if let o = world.nearest(to: pos, not: id), o.size > s, simd_length(o.pos - pos) < 2 * o.size {
                    var away = pos - o.pos
                    away.y = 0
                    if away.x.isFinite && away.z.isFinite {
                        want = norm(want + norm(away, V3(1, 0, 0)) * 2, want)
                    }
                }
                let cur = atan2(f.x, f.z), tgt = atan2(want.x, want.z)
                let d = wrapAngle(tgt - cur)
                let maxTurn = 2.4 * h
                let turn = clampf(d, -maxTurn, maxTurn)
                f = V3(sin(cur + turn), 0, cos(cur + turn))
                let align = max(0, cos(d))
                let w = walkSpeed * (speedKnob.isFinite ? speedKnob : 1)
                let arrive = dist < 0.7 * s ? clampf(dist / (0.7 * s), 0, 1) : 1
                let target = w * align * arrive
                groundSpeed += (target - groundSpeed) * min(h * 5, 1)
                if !(groundSpeed >= 0) { groundSpeed = 0 }
                vel = f * groundSpeed
                var next = pos + V3(f.x * groundSpeed, 0, f.z * groundSpeed) * h
                if !(next.x.isFinite && next.z.isFinite) { next = pos }
                next = room.fit(next, radius: r)
                next.y = groundHeight(room, next.x, next.z) + r
                pos = next
            }
        case .idle:
            groundSpeed += (0 - groundSpeed) * min(h * 8, 1)
            if groundSpeed < 1e-3 { groundSpeed = 0 }
            vel = f * groundSpeed
            pos = keepOnGround(pos, room, r)
            if modeLeft <= 0 {
                if hasClip("sit") && dice.uni() < 0.28 {
                    activity = .sit
                    modeLeft = dice.range(2.4, 5.0)
                } else {
                    pickGoal(room)
                    activity = .walk
                    modeLeft = dice.range(6, 14)
                }
            }
        case .sit:
            groundSpeed = 0
            vel = .zero
            pos = keepOnGround(pos, room, r)
            if modeLeft <= 0 {
                if hasClip("stand") {
                    activity = .stand
                    modeLeft = max(compiled.asset.clips["stand"]?.duration ?? 0.8, 0.2)
                } else {
                    activity = .idle
                    modeLeft = dice.range(0.8, 2.2)
                }
            }
        case .stand:
            groundSpeed = 0
            vel = .zero
            pos = keepOnGround(pos, room, r)
            if modeLeft <= 0 {
                activity = .idle
                modeLeft = dice.range(0.8, 2.2)
            }
        }
        faceDir = f

        let want = chooseClip(world: world)
        if resolveClip(want) != currentClip {
            play(want, fade: transitionFade(to: want))
        }
        advanceClips(h)
        updateLook(dt: h, world: world)
    }

    // MARK: drawing

    /// A world point and its light for one skinned vertex.
    @inline(__always)
    private func worldVertex(_ p: V3, _ n: V3, rot: simd_quatf, scale s: Float, origin: V3, cam: Camera, light: V3)
        -> (s: V3, lum: Float) {
        let wp = rot.act(p * s) + origin
        let wn = norm(rot.act(n), V3(0, 1, 0))
        let lum = Shade.lum(normal: wn, at: wp, cam: cam, light: light)
        return (cam.project(wp), lum)
    }

    open func draw(_ pen: Pen, world: World) {
        let asset = compiled.asset
        let s = modelScale
        let cam = pen.cam
        let light = world.light
        let f = norm(V3(faceDir.x, 0, faceDir.z), V3(0, 0, 1))
        let yaw = atan2(f.x, f.z)
        let rot = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        let rad = radius.isFinite ? radius : 0
        let origin = V3(pos.x.isFinite ? pos.x : 0, (pos.y.isFinite ? pos.y : rad) - rad, pos.z.isFinite ? pos.z : 0)
        let pose = posedForDraw()
        var mats: [simd_float4x4] = []
        if let skel = asset.skeleton, skel.jointCount > 0 {
            mats = Skinning.matrices(pose: pose, skeleton: skel)
        }
        var sp: [V3] = []
        var sn: [V3] = []
        var vtx: [Vtx] = []
        for (mi, mesh) in asset.meshes.enumerated() {
            let n = mesh.positions.count
            guard n > 0 else { continue }
            Skinning.apply(mesh, matrices: mats, positions: &sp, normals: &sn)
            let part = max(mesh.part, 0)
            if mesh.isLines {
                var k = 0
                while k + 1 < mesh.indices.count {
                    let ia = Int(mesh.indices[k]), ib = Int(mesh.indices[k + 1])
                    k += 2
                    guard ia >= 0, ia < n, ib >= 0, ib < n else { continue }
                    let a = worldVertex(sp[ia], sn[ia], rot: rot, scale: s, origin: origin, cam: cam, light: light)
                    let b = worldVertex(sp[ib], sn[ib], rot: rot, scale: s, origin: origin, cam: cam, light: light)
                    let ua = ia < mesh.uvs.count ? mesh.uvs[ia] : SIMD2<Float>(0, 0)
                    let ub = ib < mesh.uvs.count ? mesh.uvs[ib] : SIMD2<Float>(0, 0)
                    let u = (ua.x.isFinite ? ua.x : 0) * 0.5 + (ub.x.isFinite ? ub.x : 0) * 0.5
                    let v = (ua.y.isFinite ? ua.y : 0) * 0.5 + (ub.y.isFinite ? ub.y : 0) * 0.5
                    pen.thread(a.s, b.s, lumA: a.lum, lumB: b.lum, par: V3(u, v, 0), part: part)
                }
            } else {
                vtx.removeAll(keepingCapacity: true)
                vtx.reserveCapacity(n)
                for i in 0..<n {
                    let wp = rot.act(sp[i] * s) + origin
                    let wn = norm(rot.act(sn[i]), V3(0, 1, 0))
                    let lum = Shade.lum(normal: wn, at: wp, cam: cam, light: light)
                    let uv = i < mesh.uvs.count ? mesh.uvs[i] : SIMD2<Float>(0, 0)
                    let u = uv.x.isFinite ? uv.x : 0
                    let v = uv.y.isFinite ? uv.y : 0
                    vtx.append(Vtx(s: cam.project(wp), lum: lum, p: V3(u, v, 0)))
                }
                var k = 0
                while k + 2 < mesh.indices.count {
                    let i0 = Int(mesh.indices[k]), i1 = Int(mesh.indices[k + 1]), i2 = Int(mesh.indices[k + 2])
                    k += 3
                    guard i0 >= 0, i0 < n, i1 >= 0, i1 < n, i2 >= 0, i2 < n else { continue }
                    pen.surface(vtx[i0], vtx[i1], vtx[i2], part: part)
                }
            }
            // the feature dots of this mesh: one single cell each, at its mask region's centre
            for feat in compiled.features where feat.mesh == mi {
                let kind = featureKind(blue: feat.blue)
                guard kind != 0 else { continue }
                let c = feat.corners
                guard c.0 >= 0, c.0 < sp.count, c.1 >= 0, c.1 < sp.count, c.2 >= 0, c.2 < sp.count else { continue }
                let b = feat.bary
                let lp = (sp[c.0] * b.x + sp[c.1] * b.y + sp[c.2] * b.z) * s
                let ln = norm(sn[c.0] * b.x + sn[c.1] * b.y + sn[c.2] * b.z, V3(0, 1, 0))
                let wp = rot.act(lp) + origin
                let wn = norm(rot.act(ln), V3(0, 1, 0))
                let lum = Shade.lum(normal: wn, at: wp, cam: cam, light: light)
                let u = feat.uv.x.isFinite ? feat.uv.x : 0
                let v = feat.uv.y.isFinite ? feat.uv.y : 0
                pen.dot(cam.project(wp), lum: lum, par: V3(u, v, Float(kind)), part: part)
            }
        }
    }

    // MARK: cells

    private func baseColor(at uv: SIMD2<Float>) -> V3 {
        guard let tex = compiled.asset.baseColor, tex.width > 0, tex.height > 0, tex.pixels.count >= 4 else {
            return ModelCreature.defaultBase
        }
        let c = tex.sample(uv: uv)
        return V3(c.x.isFinite ? clamp01(c.x) : 0, c.y.isFinite ? clamp01(c.y) : 0, c.z.isFinite ? clamp01(c.z) : 0)
    }

    private func maskColor(at uv: SIMD2<Float>) -> V3 {
        guard let tex = compiled.asset.mask, tex.width > 0, tex.height > 0, tex.pixels.count >= 4 else { return .zero }
        let c = tex.sample(uv: uv)
        return V3(c.x.isFinite ? clamp01(c.x) : 0, c.y.isFinite ? clamp01(c.y) : 0, c.z.isFinite ? clamp01(c.z) : 0)
    }

    /// The glyph a stripe mark runs in, from the way the mask's red changes between neighbouring cells of the same
    /// part: the stroke along the stripe, which runs square to the red gradient. Falls back to `look.stripeFallback`.
    private func stripeGlyph(_ patch: Patch) -> UInt8 {
        guard compiled.asset.mask != nil else { return look.stripeFallback }
        func redAt(_ dc: Int, _ dr: Int) -> Float {
            let q = patch.near(dc, dr)
            let s = maskColor(at: SIMD2<Float>(q.x.isFinite ? q.x : 0, q.y.isFinite ? q.y : 0))
            return s.x
        }
        for radius in [1, 2] {
            let gx = redAt(radius, 0) - redAt(-radius, 0)
            let gy = redAt(0, radius) - redAt(0, -radius)
            if abs(gx) + abs(gy) > 1e-3 {
                let g = strokeGlyph(-gy, gx)
                if g != 0 { return g }
            }
        }
        return look.stripeFallback
    }

    open func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        let p = patch.par
        let uv = SIMD2<Float>(p.x.isFinite ? p.x : 0, p.y.isFinite ? p.y : 0)
        let base = baseColor(at: uv)
        let l = patch.lum.isFinite ? clamp01(patch.lum) : 0

        // a feature dot that draw projected: par.z says which (1 eye, 2 nose, 3 mouth)
        let fz = p.z
        if fz.isFinite && fz >= 0.5 && fz <= 3.5 {
            let kind = Int(fz.rounded())
            var dotLook = look
            dotLook.dotsFromMask = true
            let blue: Float
            switch kind {
            case 1: blue = look.eyeMin.isFinite ? look.eyeMin : 1
            case 2: blue = (look.noseRange.lowerBound + look.noseRange.upperBound) * 0.5
            default: blue = (look.mouthRange.lowerBound + look.mouthRange.upperBound) * 0.5
            }
            return dotLook.cell(lum: l, base: base, mask: V3(0, 0, blue), rim: nil)
        }

        // everything else: blue is ignored here (feature dots come from draw), red and green from the mask
        let mask = maskColor(at: uv)
        var stroke: UInt8 = 0
        if mask.x > look.stripeThreshold {
            stroke = stripeGlyph(patch)
        }
        let rim = Shade.rim(patch, lum: l, below: look.rimBelow)
        var cellLook = look
        cellLook.dotsFromMask = false
        return cellLook.cell(lum: l, base: base, mask: mask, rim: rim, stroke: stroke)
    }
}
