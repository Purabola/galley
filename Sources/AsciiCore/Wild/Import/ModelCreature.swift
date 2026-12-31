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
    /// along the facing axis (+Z), in the model's own metres: the `body` part when it has one, else the whole bounds.
    /// Kept for tools and checks; the drawn scale comes from `size` over `Species.size`, not from this.
    public let bodyLength: Float
    /// true for the placeholder ellipsoid used when the asset file is missing or could not be read
    public let isPlaceholder: Bool
    /// a box-downsampled 32x32 copy of the base colour texture, made once at load: a cell samples it for the gentle
    /// variation a palette's `textureMix` blends in, never the full-resolution fur streaks
    public let baseLow: ModelTexture?
    /// the same 32x32 low copy of each colour variant's own base-colour texture, by variant name, made once at load
    /// so that turning the species' variant knob swaps the copy live. A variant that keeps the default texture has
    /// no entry here and uses `baseLow`.
    public let variantBaseLow: [String: ModelTexture]

    public init(asset: ModelAsset, features: [ModelFeature], bodyLength: Float, isPlaceholder: Bool,
                baseLow: ModelTexture? = nil, variantBaseLow: [String: ModelTexture] = [:]) {
        self.asset = asset
        self.features = features
        self.bodyLength = bodyLength
        self.isPlaceholder = isPlaceholder
        self.baseLow = baseLow ?? asset.baseColor.flatMap { ModelCreature.downsampled($0, size: 32) }
        var lows = variantBaseLow
        for v in asset.colourVariants where lows[v.name] == nil {
            if let bc = v.baseColor, let low = ModelCreature.downsampled(bc, size: 32) { lows[v.name] = low }
        }
        self.variantBaseLow = lows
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

    /// The colour variant names of this species' asset, in knob order: the default variant first, then the rest by
    /// name. Empty when the asset declares no colour variants (`galley.variant` / `galley.variants` in MATERIALS).
    open class func colourVariants() -> [String] {
        compiledModel(assetKey).asset.colourVariants.map(\.name)
    }

    /// A choice knob over this species' colour variants, for a species to put in its `Species.knobs`:
    /// `colourKnob(key: "plumage", title: "Plumage", about: "...")` gives a knob whose words are this species'
    /// `colourVariants()`, the default first. Call it on the species class (or `Self`) inside its own declarations,
    /// so the names come from that species' asset. Turning it calls `set(_:to:)`, which switches the base colour
    /// and the thread colour live.
    open class func colourKnob(key: String, title: String, about: String) -> Species.Knob {
        Species.Knob(key: key, title: title, about: about, kind: .choice(colourVariants()))
    }

    // MARK: loading

    private static var cache: [String: CompiledModel] = [:]
    /// how many missing or unreadable models have been logged so far (one per key, never more)
    public private(set) static var missingAssetLogs = 0

    /// Where an animal's `.glb` is looked for: `assets/export/animals/<key>.glb`, then `Tests/Fixtures/<key>.glb`,
    /// under the bundle's Resources first and the repository last (`AssetPaths.roots`). A key with a path separator
    /// or `..` finds nothing.
    public static func findAssetURL(forKey key: String) -> URL? {
        guard !key.isEmpty, !key.contains("/"), !key.contains("\\"), !key.contains("..") else { return nil }
        return AssetPaths.find(["assets/export/animals/\(key).glb", "Tests/Fixtures/\(key).glb"])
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
                                 isPlaceholder: false, baseLow: asset.baseColor.flatMap { downsampled($0, size: 32) })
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

    /// A box-downsampled copy of a texture, `size` by `size`: each texel is the mean of the source rectangle it
    /// covers. A texture with no pixels gives nil. Made once at load; a cell samples this and never the full-res fur.
    public static func downsampled(_ tex: ModelTexture, size: Int) -> ModelTexture? {
        let w = tex.width, h = tex.height
        guard w > 0, h > 0, size > 0, tex.pixels.count >= w * h * 4 else { return nil }
        let px = tex.pixels
        var out = [UInt8](repeating: 0, count: size * size * 4)
        for ty in 0..<size {
            let y0 = ty * h / size
            let y1 = min(max((ty + 1) * h / size, y0 + 1), h)
            for tx in 0..<size {
                let x0 = tx * w / size
                let x1 = min(max((tx + 1) * w / size, x0 + 1), w)
                var sr = 0, sg = 0, sb = 0, sa = 0, n = 0
                for y in y0..<y1 {
                    let row = y * w
                    for x in x0..<x1 {
                        let i = (row + x) * 4
                        sr += Int(px[i])
                        sg += Int(px[i + 1])
                        sb += Int(px[i + 2])
                        sa += Int(px[i + 3])
                        n += 1
                    }
                }
                let o = (ty * size + tx) * 4
                if n > 0 {
                    out[o] = UInt8(clamping: (sr + n / 2) / n)
                    out[o + 1] = UInt8(clamping: (sg + n / 2) / n)
                    out[o + 2] = UInt8(clamping: (sb + n / 2) / n)
                    out[o + 3] = UInt8(clamping: (sa + n / 2) / n)
                }
            }
        }
        return ModelTexture(width: size, height: size, pixels: out, isSRGB: tex.isSRGB)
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
    /// that is not sRGB: a region is pixels with blue above 6% at one blue value (a mark touching a mark of another
    /// value, a nose against the lip line, is two regions), its kind that value, read later by the species' `look`
    /// ranges. Computed once per model.
    private static func maskFeatures(of asset: ModelAsset) -> [ModelFeature] {
        guard let mask = asset.mask, mask.width > 0, mask.height > 0,
              mask.pixels.count >= mask.width * mask.height * 4 else { return [] }
        let w = mask.width, h = mask.height
        let px = mask.pixels
        let threshold: Int = 24
        /// two texels belong to the same mark when their blue is within this much (a mark is hard-edged here)
        let sameMark: Int = 8
        let total = w * h
        var visited = [Bool](repeating: false, count: total)
        var stack: [Int] = []
        var out: [ModelFeature] = []
        for start in 0..<total {
            let base = Int(px[start * 4 + 2])
            if visited[start] || base < threshold { continue }
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            visited[start] = true
            var sumX: Double = 0, sumY: Double = 0
            var count: Double = 0
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                sumX += Double(x) + 0.5
                sumY += Double(y) + 0.5
                count += 1
                func visit(_ j: Int) {
                    guard !visited[j] else { return }
                    let b = Int(px[j * 4 + 2])
                    if b >= threshold && abs(b - base) <= sameMark {
                        visited[j] = true
                        stack.append(j)
                    }
                }
                if x > 0 { visit(i - 1) }
                if x + 1 < w { visit(i + 1) }
                if y > 0 { visit(i - w) }
                if y + 1 < h { visit(i + w) }
            }
            guard count > 0 else { continue }
            let uv = SIMD2<Float>(Float(sumX / count / Double(w)), Float(sumY / count / Double(h)))
            if let hit = locate(uv: uv, in: asset.meshes) {
                out.append(ModelFeature(uv: uv, blue: Float(base) / 255, mesh: hit.mesh, corners: hit.corners,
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
        for (mi, mesh) in meshes.enumerated() where !mesh.isLines && !mesh.name.hasPrefix("prop.") {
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
        for (mi, mesh) in meshes.enumerated() where !mesh.isLines && !mesh.name.hasPrefix("prop.") {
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
    private var velValue: V3 = .zero
    /// Its velocity over the ground, world metres a second. Settable by subclasses and by the movement methods.
    open var vel: V3 {
        get { velValue }
        set {
            let v = newValue
            velValue = v.x.isFinite && v.y.isFinite && v.z.isFinite ? v : .zero
        }
    }
    private var faceDir: V3 = V3(0, 0, 1)
    /// a unit vector, level: where its front points
    open var facing: V3 {
        get { faceDir }
        set {
            let x = newValue.x.isFinite ? newValue.x : 0
            let z = newValue.z.isFinite ? newValue.z : 1
            faceDir = norm(V3(x, 0, z), V3(0, 0, 1))
        }
    }
    private var sinkValue: Float = 0
    /// Metres the body is drawn and held below its standing height, for wading or soaking. The room clamp for this
    /// creature lets it down that far, and the drawing follows its lowered position. A negative or non-number value
    /// is 0; the default is 0.
    open var sink: Float {
        get { sinkValue }
        set {
            let s = newValue
            sinkValue = s.isFinite && s > 0 ? min(s, 100) : 0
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
    public var previousClip: String { outgoing.last?.clip ?? "" }
    /// the weight of the current clip in the cross-fade: 0 is all previous, 1 is all current
    public private(set) var fade: Float = 1
    /// seconds into the current clip
    public var clipTime: Float = 0
    /// seconds into the previous clip while a cross-fade is running
    public var previousTime: Float { outgoing.last?.time ?? 0 }
    /// A clip that is fading out: its clock, the rate it was playing at, and its own fade over the clips below it.
    private struct Outgoing: Equatable {
        var clip: String
        var time: Float
        var rate: Float
        var fade: Float
        var fadeTime: Float
    }
    /// The clips fading out, the oldest first. A switch in the middle of a cross-fade keeps the whole mix that is on
    /// screen under the new clip, so its fade starts from that mix and not from the interrupted clip alone.
    private var outgoing: [Outgoing] = []
    /// more unfinished fades than this on top of each other lose the faintest one
    private static let mostOutgoing = 5
    /// the rate the current clip last played at, which it keeps while it fades out
    private var currentRate: Float = 1
    /// the current clip came in with no fade, or carries the body: its root motion counts in full, whatever the fade
    private var cutIn = false
    /// the current clip's pose is on screen alone; what fades out under it is in `fadingPose` only
    private(set) var planted = false
    /// the world point it looks at with `neck` and `head`, if any
    public var lookTarget: V3? = nil
    /// how much the aim is applied, 0...1
    public var lookWeight: Float = 0
    /// how far the aim may turn `head` (the neck takes up to 55% of that), radians
    public var aimLimit: Float = 0.7
    /// how far to each side and up or down of straight ahead it looks, radians
    var lookReach = SIMD2<Float>(1.25, 0.75)
    /// the fastest the head turns to a look, radians a second, and how hard it starts and stops, radians a second squared
    var lookPace: (speed: Float, push: Float) = (4, 24)
    /// The look the head is in: yaw and pitch in the model's space (`Pose.lookAngles`) and how much of the turn there
    /// is taken. `followLook` moves it; nil while it is not looking at anything.
    private var gaze: V3? = nil
    private var gazeRate = V3.zero
    /// the body's heading when the look last moved
    private var gazeHeading: Float = 0
    /// Small surface features may need relief to stay visible against a raised brow.
    var featureRelief: Float { 0 }
    /// a multiplier on clip playback (the base behaviour's gait scale is on top of it)
    public var playback: Float = 1
    /// the look rules: ramp, marks, feature glyphs and colour floors, overridable per species
    open var look: ModelLook = ModelLook()
    /// what the base behaviour is doing now
    public var activity: Activity = .idle
    /// the speed knob, 1 as usual
    public var speedKnob: Float = 1

    /// The colour variant chosen now: one of `colourVariants()`, or "" when the asset has no variants. Set by the
    /// species' choice knob through `set(_:to:)`.
    public private(set) var colourVariant: String = ""

    /// Radians the model is pitched about its side axis (+X) around the model origin, before yaw: positive lifts the
    /// model's front (+Z) towards up (+Y), so +π/2 stands the animal upright onto a trunk for `climb` (and maps the
    /// model's +Z to world +Y before yaw). A species sets it per creature or overrides it; not a number is 0.
    open var bodyPitch: Float = 0

    /// How fast the current clip moves the body over the ground, world metres a second: the clip's own `speed`
    /// (metres a second in the model's scale) times `modelScale`, 0 when it has none. A one-shot clip with a `speed`
    /// (a leap) reports it here while it plays, so behaviour can move the body during it; a clip without one, or a
    /// speed that is not a positive number, reports 0.
    public var clipSpeed: Float {
        let sp = compiled.asset.clips[currentClip]?.speed ?? 0
        guard sp.isFinite, sp > 0 else { return 0 }
        let v = sp * modelScale
        return v.isFinite && v > 0 ? v : 0
    }

    /// Whether a root-motion clip is carrying the body now: the current clip is a root-motion clip with blend
    /// weight above 0, or the clip fading out is one with weight above 0. While this is true the base movement
    /// (`moveToward`, `turnToward` and the base step's own walking) does not also move or turn the body: the
    /// root-motion clip does that itself, each fixed step, by exactly what its `root` joint does (see
    /// `docs/ASSETS.md`). A subclass that drives its own locomotion in an overridden `step` must likewise skip
    /// its own movement while this is true, and call `advanceClips` as usual so the clip's movement is applied.
    public var rootMotionActive: Bool {
        let clips = compiled.asset.clips
        let w = fade.isFinite ? clamp01(fade) : 1
        if w > 0 || cutIn, clips[currentClip]?.rootMotion == true { return true }
        return w < 1 && outgoing.contains { clips[$0.clip]?.rootMotion == true }
    }

    /// The total movement a root-motion clip makes over its whole length: its `root` joint's total yaw and its
    /// total X/Z travel, so species code can pick a clip for the turn it needs (`turn.L90` for a quarter turn)
    /// and know how far it will go. `yaw` is in radians, positive for a left (counter-clockwise seen from
    /// above) turn, the same sign convention as `facing`'s yaw: a clip that turns the animal +90° to its left
    /// reports `+π/2`. A turn past 180° is unwrapped by sampling the clip, so a full spin reports ±2π rather
    /// than 0 (exactly ±π itself keeps the sign the sampling gives it). `travel` is the displacement in world
    /// metres at the current `modelScale`, as a level vector in the model's own axes (+Z is the model's
    /// forward, +X its left): rotate it by the body's yaw for a world-space displacement. `duration` is the
    /// clip's length in seconds. Nil when the asset has no clip of that name, the clip is not a root-motion
    /// clip, or the skeleton has no `root` joint.
    public func rootMotionClip(_ name: String) -> (yaw: Float, travel: V3, duration: Float)? {
        guard let clip = compiled.asset.clips[name], clip.rootMotion,
              let skel = compiled.asset.skeleton, let rootJoint = skel.index(of: "root") else { return nil }
        let duration = clip.duration.isFinite && clip.duration > 0 ? clip.duration : 0
        guard let start = rootTransform(of: clip, at: 0, skeleton: skel, joint: rootJoint) else { return nil }
        // the end of one pass through the clip (a looping clip's duration samples back at its start)
        let endT = clip.loop && duration > 0 ? max(duration - 1e-4, 0) : duration
        guard let end = rootTransform(of: clip, at: endT, skeleton: skel, joint: rootJoint) else { return nil }
        var totalYaw: Float = 0
        if duration > 0 {
            let steps = max(1, min(Int((duration * 30).rounded(.up)), 600))
            var prevRel = Pose.yaw(aboutUpOf: start.rotation, relativeTo: start.rotation)
            for i in 1...steps {
                let t = endT * Float(i) / Float(steps)
                guard let now = rootTransform(of: clip, at: t, skeleton: skel, joint: rootJoint) else { break }
                let rel = Pose.yaw(aboutUpOf: now.rotation, relativeTo: start.rotation)
                let d = wrapAngle(rel - prevRel)
                if d.isFinite { totalYaw += d }
                prevRel = rel
            }
        }
        let dx = end.translation.x - start.translation.x
        let dz = end.translation.z - start.translation.z
        let sc = modelScale.isFinite && modelScale > 0 ? modelScale : 1
        let travel = V3(dx.isFinite ? dx * sc : 0, 0, dz.isFinite ? dz * sc : 0)
        guard totalYaw.isFinite, travel.x.isFinite, travel.z.isFinite else { return nil }
        return (totalYaw, travel, duration)
    }

    /// The `root` joint's local transform of `clip` sampled at `time` (the sample honours the clip's looping or
    /// clamping, and `time` is a clip clock, so playback rate is already in it), or nil when the skeleton has
    /// no such joint.
    private func rootTransform(of clip: ModelClip, at time: Float, skeleton: ModelSkeleton,
                               joint: Int) -> (translation: V3, rotation: simd_quatf)? {
        guard joint >= 0, joint < skeleton.jointCount else { return nil }
        let pose = Pose.sample(clip: clip, at: time, rest: skeleton)
        guard joint < pose.joints.count else { return nil }
        return (pose.joints[joint].translation, pose.joints[joint].rotation)
    }

    /// The change of one root-motion clip's `root` between two clip times: yaw about the up axis (measured
    /// against the clip's start rotation, unwrapped between the two times) and translation in the model's X/Z.
    /// Nil when the skeleton has no `root` joint.
    private func rootDelta(of clip: ModelClip, from t0: Float, to t1: Float, skeleton: ModelSkeleton,
                           joint: Int, start: (translation: V3, rotation: simd_quatf))
        -> (dYaw: Float, dXZ: V3)? {
        guard let a = rootTransform(of: clip, at: t0, skeleton: skeleton, joint: joint),
              let b = rootTransform(of: clip, at: t1, skeleton: skeleton, joint: joint) else { return nil }
        let yawA = Pose.yaw(aboutUpOf: a.rotation, relativeTo: start.rotation)
        let yawB = Pose.yaw(aboutUpOf: b.rotation, relativeTo: start.rotation)
        let dYaw = wrapAngle(yawB - yawA)
        let mx = b.translation.x - a.translation.x
        let mz = b.translation.z - a.translation.z
        // The root's translation is in the frame the clip starts in, but the body has already turned by the yaw
        // the clip made so far (`yawA` at the start of this step): express the step in the root's own frame at
        // the step's start (turned back by `yawA`), so that `applyRootMotion` rotating it by the body's yaw
        // before the step (start yaw + `yawA`, unweighted) gives exactly the clip's own step rotated by the
        // start yaw. Taking the yaw at the middle of the step instead would rotate every step back by half a
        // step's turn on top of that (a small steady drift off the clip's path).
        let a0 = yawA
        let ca = cos(a0), sa = sin(a0)
        let dx = mx * ca - mz * sa
        let dz = mx * sa + mz * ca
        guard dYaw.isFinite, dx.isFinite, dz.isFinite else { return nil }
        return (dYaw, V3(dx, 0, dz))
    }

    /// The base-colour texture of the current colour variant (nil when the asset has none)
    private var currentBase: ModelTexture? = nil
    /// its 32x32 low copy, the one a cell samples
    private var currentBaseLow: ModelTexture? = nil
    /// the thread colour palette of the current variant: its material indices, and the colours they resolve to
    private var threadIndex: [Int: Int] = [:]
    private var threadPalette: [V3] = []
    /// prop meshes by mesh index (`prop.<name>` gives `<name>`) and the prop names shown now; props start hidden
    private var propKeyByMesh: [Int: String] = [:]
    private var propNames: Set<String> = []
    private var shownProps: Set<String> = []

    private var fadeTime: Float = 0
    private let id: Int
    private var dice: RNG
    private var goal: V3 = .zero
    private var modeLeft: Float = 0
    private var groundSpeed: Float = 0
    private var lookLeft: Float = 0
    private var nextLookIn: Float = 5
    /// the room last seen (at birth or on the last step), so the movement methods can keep the body in it
    private var lastRoom: Room? = nil

    /// What the skinned geometry of the last draw was for: the clips, their clocks, the fade and the aim. A frame
    /// draws the animal twice (the shadow map and the picture), so the second draw skins nothing again.
    private struct SkinKey: Equatable {
        var clip: String
        var time: Float
        var outgoing: [Outgoing]
        var fade: Float
        var target: V3
        var weight: Float
        var limit: Float
        /// the body transform a world look target is converted through, so a turn or move re-aims the head
        var pos: V3
        var facing: V3
        var pitch: Float
        var scale: Float
        var radius: Float
        var gaze: V3?
    }
    private var skinKey: SkinKey? = nil
    private var skinPos: [[V3]] = []
    private var skinNrm: [[V3]] = []
    /// scratch for one mesh's projected vertices, kept between draws rather than allocated each time
    private var vtxScratch: [Vtx] = []
    /// the winding of each mesh's triangles against its vertex normals: +1 for the usual, -1 for a mirrored mesh
    private var windings: [Float] = []

    /// Across its body, or the species' usual size when the option is not a number or not positive.
    private var modelSize: Float { size.isFinite && size > 0 ? size : max(Self.species.size, 0.01) }

    /// The model's own metres to world metres: `size` over the species' usual size, so 1.0 at the default size.
    /// Asset files are authored at real size in metres (the tiger is 1.90 m nose to rump in the file, its head a part
    /// of its own), so the file's metres are used as they are and a smaller stage size scales the whole animal. The
    /// feet of a `walk` clip advance `clip.speed` model-metres a second, so in the world they advance
    /// `clip.speed * modelScale`.
    public var modelScale: Float {
        let usual = Self.species.size
        return modelSize / (usual.isFinite && usual > 1e-5 ? usual : 1)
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
        lastRoom = room
        let yaw = dice.range(-0.35, 0.35) + (dice.uni() < 0.5 ? 0 : .pi)
        faceDir = V3(sin(yaw), 0, cos(yaw))
        goal = room.somewhereOnGround(&dice)
        activity = .idle
        modeLeft = dice.range(0.6, 2.2)
        nextLookIn = dice.range(2.5, 7)
        currentClip = resolveClip("idle")
        fade = 1
        clipTime = 0
        setupVariantAndProps()
    }

    /// A model creature drawn from `model` with no scene around it, for tools and checks: it stands at the origin
    /// facing +Z at its species' usual size, plays its `idle` clip from the start and has dice of its own seed.
    public init(compiled model: CompiledModel) {
        compiled = model
        let usual = Self.species.size
        let s = usual.isFinite && usual > 0 ? usual : 1
        size = s
        id = 0
        dice = RNG(0)
        pos = V3(0, 0.22 * s, 0)
        faceDir = V3(0, 0, 1)
        currentClip = resolveClip("idle")
        setupVariantAndProps()
    }

    /// Finds the asset's prop meshes and applies the asset's default colour variant. Called once by each init.
    private func setupVariantAndProps() {
        propKeyByMesh.removeAll(keepingCapacity: true)
        propNames.removeAll(keepingCapacity: true)
        shownProps.removeAll(keepingCapacity: true)
        for (mi, mesh) in compiled.asset.meshes.enumerated() where mesh.name.hasPrefix("prop.") {
            let key = String(mesh.name.dropFirst(5))
            if key.isEmpty { continue }
            propKeyByMesh[mi] = key
            propNames.insert(key)
        }
        applyVariant(defaultVariantName)
    }

    /// The variant the asset starts in: `galley.variant` when the asset names one it has, else its first variant.
    private var defaultVariantName: String? {
        let a = compiled.asset
        if let d = a.defaultColourVariant, a.colourVariants.contains(where: { $0.name == d }) { return d }
        return a.colourVariants.first?.name
    }

    /// Selects a colour variant for this creature: its base-colour texture, its 32x32 low copy and its thread
    /// colours, all live. nil (or a name the asset does not have) restores the asset's default colours.
    private func applyVariant(_ name: String?) {
        let a = compiled.asset
        if let n = name, let v = a.colourVariants.first(where: { $0.name == n }) {
            colourVariant = v.name
            if let bc = v.baseColor {
                currentBase = bc
                currentBaseLow = compiled.variantBaseLow[v.name] ?? ModelCreature.downsampled(bc, size: 32)
            } else {
                currentBase = a.baseColor
                currentBaseLow = compiled.baseLow
            }
            var merged = a.threadColors
            for (m, c) in v.threadColors { merged[m] = c }
            setThreadColours(merged)
        } else {
            colourVariant = ""
            currentBase = a.baseColor
            currentBaseLow = compiled.baseLow
            setThreadColours(a.threadColors)
        }
    }

    /// Builds the current variant's thread palette from material index to flat colour, in sorted material order so a
    /// cell's negative parameter code selects the same colour every time.
    private func setThreadColours(_ colours: [Int: V3]) {
        let keys = colours.keys.sorted()
        var palette: [V3] = []
        palette.reserveCapacity(keys.count)
        var index: [Int: Int] = [:]
        for (i, m) in keys.enumerated() {
            if let c = colours[m], c.x.isFinite, c.y.isFinite, c.z.isFinite {
                index[m] = palette.count
                palette.append(c)
            }
        }
        threadIndex = index
        threadPalette = palette
    }

    open func set(_ knob: String, to value: Float) {
        if knob == "speed" {
            speedKnob = value.isFinite ? clampf(value, 0.05, 3) : 1
        }
    }

    /// A choice knob: when `word` is one of the asset's colour variants (`colourVariants()`), the animal switches
    /// to it live (base colour, low copy and thread colour); any other word is ignored.
    open func set(_ knob: String, to word: String) {
        guard compiled.asset.colourVariants.contains(where: { $0.name == word }) else { return }
        if word != colourVariant { applyVariant(word) }
    }

    /// Shows or hides the prop `name` among the asset's `prop.<name>` meshes (`prop.cone` is shown by `"cone"` or
    /// `"prop.cone"`). Props start hidden. A name the asset has no prop for is ignored.
    public func showProp(_ name: String, _ on: Bool) {
        var key = name
        if key.hasPrefix("prop.") { key = String(key.dropFirst(5)) }
        guard !key.isEmpty, propNames.contains(key) else { return }
        if on {
            shownProps.insert(key)
        } else {
            shownProps.remove(key)
        }
    }

    /// Whether the prop `name` is shown now.
    public func isPropShown(_ name: String) -> Bool {
        var key = name
        if key.hasPrefix("prop.") { key = String(key.dropFirst(5)) }
        return !key.isEmpty && shownProps.contains(key)
    }

    open func wake(world: World) {
        let room = world.room
        lastRoom = room
        let r = radius
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) {
            let at = room.stand(room.eye)
            pos = V3(at.x, groundHeight(room, at.x, at.z) + r - sink, at.z)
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
        lastRoom = world.room
        let h = dt.isFinite && dt > 0 ? min(dt, 0.1) : 0
        stepBase(h, world: world)
    }

    // MARK: movement for subclasses

    /// Turns the body towards `dir` at the usual turning pace (2.4 radians a second), keeping its heading level.
    /// `dt` is the time step in seconds; a non-positive or non-number value does nothing. While a root-motion
    /// clip is carrying the body (`rootMotionActive`) this does nothing: the clip turns the body itself, and
    /// turning here as well would slide its planted feet.
    open func turnToward(_ dir: V3, dt: Float) {
        let h = dt.isFinite && dt > 0 ? dt : 0
        guard h > 0, dir.x.isFinite, dir.z.isFinite, !rootMotionActive else { return }
        let flat = V3(dir.x, 0, dir.z)
        guard simd_length_squared(flat) > 1e-12 else { return }
        let want = norm(flat, facing)
        _ = faceToward(want, h: h, rate: 2.4)
    }

    /// Walks towards `target` at `speed` world metres a second, turning towards it at up to `turnRate` radians a
    /// second, and eases to a stop as it arrives. The room keeps the body in view and on the ground (minus `sink`),
    /// and `clipRate` matches the walk clip's feet to the ground speed. `vel` and `facing` are updated. Bad numbers
    /// stop it rather than crashing. While a root-motion clip is carrying the body (`rootMotionActive`) this does
    /// nothing: the clip moves the body itself, and moving here as well would slide its planted feet.
    open func moveToward(_ target: V3, speed: Float, dt: Float, turnRate: Float) {
        let h = dt.isFinite && dt > 0 ? dt : 0
        guard !rootMotionActive else { return }
        guard h > 0, target.x.isFinite, target.y.isFinite, target.z.isFinite else {
            if !(target.x.isFinite && target.z.isFinite) { stopMoving() }
            return
        }
        let sp = speed.isFinite && speed > 0 ? min(speed, 100) : 0
        let rate = turnRate.isFinite ? max(turnRate, 0) : 2.4
        var to = target - pos
        to.y = 0
        let dist = simd_length(to)
        guard dist.isFinite else { stopMoving(); return }
        if dist <= max(radius * 0.25, 0.01) {
            stopMoving()
            return
        }
        let want = norm(to, facing)
        let align = faceToward(want, h: h, rate: rate)
        let slow = max(radius * 0.75, 0.05)
        let arrive = dist < slow ? clampf(dist / slow, 0, 1) : 1
        let going = sp * align * arrive
        groundSpeed = going
        let f = facing
        vel = f * groundSpeed
        var next = pos + V3(f.x, 0, f.z) * (groundSpeed * h)
        if !(next.x.isFinite && next.z.isFinite) { stopMoving(); return }
        if let room = lastRoom {
            next = room.fit(next, radius: radius, sink: sink)
            next.y = groundHeight(room, next.x, next.z) + radius - sink
        }
        guard next.x.isFinite && next.y.isFinite && next.z.isFinite else { stopMoving(); return }
        pos = next
    }

    /// Stops walking: velocity and clip gait go to zero, leaving the heading and position as they are.
    open func stopMoving() {
        vel = .zero
        groundSpeed = 0
    }

    /// Turns `facing` towards the level direction `want` by at most `rate * h` radians and returns how well it is
    /// lined up with it now, cos(angle to want), never below 0.
    @discardableResult
    private func faceToward(_ want: V3, h: Float, rate: Float) -> Float {
        let cur = facing
        let curYaw = atan2(cur.x, cur.z)
        let tgtYaw = atan2(want.x, want.z)
        let d = wrapAngle(tgtYaw - curYaw)
        let maxTurn = max(rate, 0) * h
        let turn = clampf(d, -maxTurn, maxTurn)
        let y = curYaw + turn
        let nf = V3(sin(y), 0, cos(y))
        if nf.x.isFinite && nf.z.isFinite { facing = nf }
        return max(0, cos(d))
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

    /// Switches to a clip, cross-fading over `duration` seconds from what is on screen: the clip playing, with what is
    /// left of the fades it interrupts still running out under it. The same clip again is a no-op. With a duration of
    /// zero the switch is immediate: the clip takes the place of the one playing, in a fade that is still running too.
    public func play(_ name: String, fade duration: Float = 0.22) {
        switchClip(name, fade: duration)
    }

    /// Switches to a clip that carries the body: its root motion counts in full from the first frame, not by its weight
    /// in the fade. `planted`: its pose does too. A stance that faded out under a turn would go round with the body and
    /// drag the paws; so the clips that were on screen run on in `fadingPose`, to ease what is above the legs out of.
    func playCarrying(_ name: String, fade duration: Float, planted alone: Bool) {
        guard switchClip(name, fade: duration) else { return }
        cutIn = true
        planted = alone
    }

    @discardableResult
    private func switchClip(_ name: String, fade duration: Float) -> Bool {
        let resolved = resolveClip(name)
        if resolved == currentClip { return false }
        let d = duration.isFinite ? max(duration, 0) : 0
        cutIn = d == 0
        if d > 0, !currentClip.isEmpty {
            // a clip that has not begun to show leaves nothing behind
            if fade > 0 || outgoing.isEmpty {
                outgoing.append(Outgoing(clip: currentClip, time: clipTime, rate: currentRate, fade: planted ? 1 : fade,
                                         fadeTime: fadeTime))
                if outgoing.count > ModelCreature.mostOutgoing,
                   let faint = outgoing.indices.dropFirst().min(by: { outgoing[$0].fade < outgoing[$1].fade }) {
                    outgoing.remove(at: faint)
                }
            }
            fade = 0
            fadeTime = d
        }
        planted = false
        currentClip = resolved
        clipTime = 0
        return true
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

    /// How long the cross-fade into `clip` lasts: when the clip playing now is a one-shot that has reached its end,
    /// that clip's `fadeOut`; in every other switch the new clip's `fadeIn`.
    open func transitionFade(to clip: String) -> Float {
        ModelCreature.crossFade(to: resolveClip(clip), from: currentClip, at: clipTime, clips: compiled.asset.clips)
    }

    /// The seconds of cross-fade of a switch into `clip` from the clip `current` playing at `time`, from `clips`:
    /// a one-shot clip that has reached its end fades out over its own `fadeOut`, any other switch fades in over the
    /// new clip's `fadeIn`. A fade that is not a finite number of seconds falls back to `ModelClip.defaultFade`, and
    /// a negative one to zero; a clip the asset does not have gives `ModelClip.defaultFade`.
    public static func crossFade(to clip: String, from current: String, at time: Float,
                                 clips: [String: ModelClip]) -> Float {
        let t = time.isFinite ? time : 0
        if let cur = clips[current], !cur.loop, cur.duration.isFinite, cur.duration >= 0,
           t >= cur.duration - 0.05 {
            return fadeSeconds(cur.fadeOut)
        }
        guard let target = clips[clip] else { return ModelClip.defaultFade }
        return fadeSeconds(target.fadeIn)
    }

    /// A clip's fade in seconds, with a bad value replaced: not a number or infinite gives the default fade, a
    /// negative one gives zero (no fade).
    private static func fadeSeconds(_ v: Float) -> Float {
        guard v.isFinite else { return ModelClip.defaultFade }
        return max(v, 0)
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

    /// The blend weight of a fade: eased at both ends, so that no joint starts or stops with a jerk.
    private static func eased(_ fade: Float) -> Float { fade.isFinite ? smooth(0, 1, fade) : 1 }

    /// The clock of `clip` moved on from `time` by `dt` clip seconds: wrapped when it loops, else held at its end.
    private static func clock(_ time: Float, by dt: Float, in clip: ModelClip) -> Float {
        var t = time + dt
        if !t.isFinite { t = 0 }
        guard clip.duration.isFinite, clip.duration > 0 else { return t }
        guard clip.loop else { return clampf(t, 0, clip.duration) }
        t -= (t / clip.duration).rounded(.down) * clip.duration
        return t < 0 || t >= clip.duration ? 0 : t
    }

    /// Advances the current and outgoing clip clocks by `dt` seconds and the cross-fade weight. When a
    /// root-motion clip is playing (or fading out), this also applies that clip's movement to the body over
    /// the step: the change of its `root` joint's X/Z translation and yaw between the clip times before and
    /// after the advance (each clip's own playback rate and looping or clamping honoured by sampling), weighted
    /// by the clip's blend weight over the step, the translation rotated by the body's yaw before the step and
    /// scaled by `modelScale`. The body is kept on the ground as `moveToward` keeps it (the room last seen,
    /// `sink` honoured), and `vel`, `facing` and `groundSpeed` are set from what was applied. Two root-motion
    /// clips cross-fading sum their weighted deltas. A clip without root motion changes nothing here, so the
    /// clocks and the body behave exactly as before.
    public func advanceClips(_ dt: Float) {
        let h = dt.isFinite && dt > 0 ? dt : 0
        let clips = compiled.asset.clips
        var dYaw: Float = 0
        var dModel = V3.zero
        var anyWeight = false
        // one clip's movement over the step, by its blend weight
        func carry(_ clip: ModelClip?, from t0: Float, to t1: Float, weight: Float) {
            guard h > 0, weight > 0, let clip, clip.rootMotion, let skel = compiled.asset.skeleton,
                  let rootJoint = skel.index(of: "root"),
                  let start = rootTransform(of: clip, at: 0, skeleton: skel, joint: rootJoint),
                  let d = rootDelta(of: clip, from: t0, to: t1, skeleton: skel, joint: rootJoint, start: start) else { return }
            dYaw += d.dYaw * weight
            dModel += d.dXZ * weight
            anyWeight = true
        }
        let curBefore = clipTime
        currentRate = clipRate(currentClip)
        if let clip = clips[currentClip] {
            clipTime = ModelCreature.clock(clipTime, by: h * currentRate, in: clip)
        } else {
            clipTime += h
        }
        // the blend weight over this step is the mean of its ends, so a clip fading in or out contributes the
        // middle of its travel for the step rather than all or nothing
        func fadeOn(_ fade: inout Float, over seconds: Float) -> Float {
            let before = ModelCreature.eased(fade)
            fade = seconds > 0 && fade.isFinite ? clamp01(fade + h / seconds) : 1
            return (before + ModelCreature.eased(fade)) * 0.5
        }
        var shown: Float = fade < 1 ? fadeOn(&fade, over: fadeTime) : 1
        if cutIn { shown = 1 }
        carry(clips[currentClip], from: curBefore, to: clipTime, weight: shown)
        // down through the clips fading out: each shows through what the ones above it leave
        var left = 1 - shown
        for i in outgoing.indices.reversed() {
            let before = outgoing[i].time
            let clip = clips[outgoing[i].clip]
            outgoing[i].time = clip.map { ModelCreature.clock(before, by: h * outgoing[i].rate, in: $0) } ?? before + h
            shown = i > 0 && outgoing[i].fade < 1 ? fadeOn(&outgoing[i].fade, over: outgoing[i].fadeTime) : 1
            carry(clip, from: before, to: outgoing[i].time, weight: left * shown)
            left *= 1 - shown
        }
        // a fade that is done covers all that is below it
        if fade >= 1 {
            outgoing.removeAll(keepingCapacity: true)
        } else if let top = outgoing.lastIndex(where: { $0.fade >= 1 }), top > 0 {
            outgoing.removeFirst(top)
        }
        guard anyWeight, dYaw.isFinite, dModel.x.isFinite, dModel.z.isFinite else { return }
        applyRootMotion(dYaw: dYaw, dModel: dModel, h: h)
    }

    /// Applies one step's weighted root-motion delta to the body: the model's X/Z travel rotated by the body's
    /// yaw before this step, times `modelScale`; the yaw added to the body's heading. `vel` and `groundSpeed`
    /// report the travel over `h` seconds. With no room seen yet the height is left as it is.
    private func applyRootMotion(dYaw: Float, dModel: V3, h: Float) {
        let f0 = norm(V3(faceDir.x.isFinite ? faceDir.x : 0, 0, faceDir.z.isFinite ? faceDir.z : 1), V3(0, 0, 1))
        let yawBefore = atan2(f0.x, f0.z)
        let cy = cos(yawBefore), sy = sin(yawBefore)
        // yaw about +Y by the body's yaw: x' = x*cos + z*sin, z' = -x*sin + z*cos
        let wx = dModel.x * cy + dModel.z * sy
        let wz = -dModel.x * sy + dModel.z * cy
        let sc = modelScale.isFinite && modelScale > 0 ? modelScale : 1
        let step = V3(wx * sc, 0, wz * sc)
        guard step.x.isFinite, step.z.isFinite, dYaw.isFinite else { return }
        let yawAfter = yawBefore + dYaw
        let nf = V3(sin(yawAfter), 0, cos(yawAfter))
        if nf.x.isFinite && nf.z.isFinite { facing = nf }
        var next = pos + step
        if !(next.x.isFinite && next.y.isFinite && next.z.isFinite) { vel = .zero; return }
        if let room = lastRoom {
            next = room.fit(next, radius: radius, sink: sink)
            next.y = groundHeight(room, next.x, next.z) + radius - sink
        }
        guard next.x.isFinite && next.y.isFinite && next.z.isFinite else { vel = .zero; return }
        pos = next
        if h > 0 {
            vel = step / h
            let sp = simd_length(step) / h
            groundSpeed = sp.isFinite && sp >= 0 ? sp : 0
        }
    }

    // MARK: pose

    /// The pose the clips give at the current state, cross-faded. No aim is applied. A root-motion clip's pose
    /// is drawn with its root's X/Z translation and yaw removed (held at the clip's start values, keeping root
    /// Y, pitch and roll): `advanceClips` has applied that movement to the body instead, so the planted feet
    /// stay put. Clips without root motion pose exactly as sampled.
    public func currentPose() -> Pose {
        let pose = clipPose(currentClip, at: clipTime)
        guard !planted, let under = fadingPose() else { return pose }
        return Pose.blend(under, pose, weight: ModelCreature.eased(fade))
    }

    /// The mix of the clips that are fading out, as if the current one were not there; nil when none are.
    func fadingPose() -> Pose? {
        guard fade < 1, let first = outgoing.first else { return nil }
        return outgoing.dropFirst().reduce(clipPose(first.clip, at: first.time)) {
            Pose.blend($0, clipPose($1.clip, at: $1.time), weight: ModelCreature.eased($1.fade))
        }
    }

    private func clipPose(_ name: String, at time: Float) -> Pose {
        strippedForRootMotion(Pose.sample(clip: compiled.asset.clips[name], at: time,
                                          rest: compiled.asset.skeleton ?? ModelSkeleton()), clipName: name)
    }

    /// `pose` with its root held at `clipName`'s start values, for a root-motion clip; the pose unchanged for
    /// any other clip (or when the skeleton has no `root` joint).
    private func strippedForRootMotion(_ pose: Pose, clipName: String) -> Pose {
        guard let clip = compiled.asset.clips[clipName], clip.rootMotion,
              let skel = compiled.asset.skeleton, let rootJoint = skel.index(of: "root"),
              let start = rootTransform(of: clip, at: 0, skeleton: skel, joint: rootJoint) else { return pose }
        var out = pose
        out.stripRootMotion(joint: rootJoint, startTranslation: start.translation, startRotation: start.rotation)
        return out
    }

    /// The pose drawn now: the clips' pose with the head turned to the look `followLook` has reached. A creature that
    /// has not been stepped since it was given a `lookTarget` is aimed straight at it, at `lookWeight`.
    public func posedForDraw() -> Pose {
        var pose = currentPose()
        if let skel = compiled.asset.skeleton, let g = gaze {
            pose.turnHead(yaw: g.x, pitch: g.y, weight: g.z, limit: aimLimit, skeleton: skel)
        } else if let skel = compiled.asset.skeleton, let target = lookTarget {
            let short = 1 - (lookWeight.isFinite ? clamp01(lookWeight) : 0)
            let w = 1 - short * short
            if w > 0.001 {
                pose.aimHead(at: modelPoint(fromWorld: target), weight: w, limit: aimLimit, skeleton: skel)
            }
        }
        return pose
    }

    /// Moves the look one step towards `lookTarget` at `lookWeight`, or back to the clips' own head when there is none,
    /// never faster than `lookPace`, whatever the target does. Call it once a step, after the body has moved.
    func followLook(_ dt: Float) {
        guard dt.isFinite, dt > 0, let skel = compiled.asset.skeleton, lookPace.speed > 0, lookPace.push > 0 else { return }
        let heading = atan2(faceDir.x, faceDir.z)
        var goal = V3(gaze?.x ?? 0, gaze?.y ?? 0, 0)
        if let target = lookTarget, target.x.isFinite, target.y.isFinite, target.z.isFinite,
           let head = skel.index(of: "head"), head < skel.restTranslation.count,
           let from = posedForDraw().worldPosition(ofJoint: "head", skeleton: skel) {
            let to = modelPoint(fromWorld: target) - from
            goal = Pose.lookAngles(toward: to, reach: lookReach)
            // The neck goes `lookWeight` of the way and the head as much of what is left. There is
            // nothing to turn to in what is already at its nose.
            let short = 1 - (lookWeight.isFinite ? clamp01(lookWeight) : 0)
            let neck = max(simd_length(skel.restTranslation[head]), 1e-3)
            goal.z *= (1 - short * short) * smooth(0.4, 1.1, simd_length(to) / neck)
        }
        guard var g = gaze else {
            if lookTarget != nil {
                gaze = V3(goal.x, goal.y, 0)
                gazeRate = .zero
                gazeHeading = heading
            }
            return
        }
        // The eyes stay on their point while the body turns under them. A body that whips round
        // carries the head with it, so the head's own turn waits for it.
        let most = lookPace.speed * dt
        let turned = clampf(wrapAngle(heading - gazeHeading), -most, most)
        g.x = clampf(g.x - turned, -lookReach.x, lookReach.x)
        gazeHeading = heading
        let speed = lookPace.speed * (1 - 0.85 * abs(turned) / most)
        let way = goal - g
        let far = simd_length(way)
        let want = far > 1e-6 ? way * min(lookPace.push / lookPace.speed, speed / far) : .zero
        let change = want - gazeRate
        let hard = simd_length(change)
        gazeRate += hard > lookPace.push * dt ? change * (lookPace.push * dt / hard) : change
        g += gazeRate * dt
        g.z = clamp01(g.z)
        let done = lookTarget == nil && g.z < 0.001
        gaze = done || !(g.x.isFinite && g.y.isFinite && g.z.isFinite) ? nil : g
    }

    /// A world point in the model's own space, where `Pose.aimHead` wants its target: the inverse of the drawing
    /// transform (the body's position, yaw, `bodyPitch` and `modelScale`). A point that is not a number gives zero.
    public func modelPoint(fromWorld w: V3) -> V3 {
        guard w.x.isFinite && w.y.isFinite && w.z.isFinite else { return .zero }
        let f = norm(V3(faceDir.x, 0, faceDir.z), V3(0, 0, 1))
        let yaw = atan2(f.x, f.z)
        let pitch = bodyPitch.isFinite ? bodyPitch : 0
        let rad = radius.isFinite ? radius : 0
        let ox = pos.x.isFinite ? pos.x : 0
        let oy = (pos.y.isFinite ? pos.y : rad) - rad
        let oz = pos.z.isFinite ? pos.z : 0
        let dx = w.x - ox, dy = w.y - oy, dz = w.z - oz
        // the inverse of the drawing rotation (yaw about +Y, then -pitch about +X): -yaw first, then +pitch
        let cy = cos(yaw), sy = sin(yaw)
        let x1 = dx * cy - dz * sy
        let z1 = dx * sy + dz * cy
        let cp = cos(pitch), sp = sin(pitch)
        let y2 = dy * cp - z1 * sp
        let z2 = dy * sp + z1 * cp
        let sc = modelScale.isFinite && modelScale > 1e-3 ? modelScale : 1e-3
        let out = V3(x1, y2, z2) / sc
        return out.x.isFinite && out.y.isFinite && out.z.isFinite ? out : .zero
    }

    /// The WORLD position of every joint of this animal, by joint name, for the pose drawn now: the clips'
    /// pose (with the aim at `lookTarget`, as `posedForDraw` gives it) carried through the body transform of
    /// `draw` — `pos`, the yaw of `facing`, `bodyPitch`, `modelScale` and the `sink` already held in `pos` —
    /// so this is exactly where the drawn mesh puts each joint. Computed only when asked, from the current
    /// state; it changes nothing about rendering, determinism or the draw path.
    public func worldJointPositions() -> [String: V3] {
        guard let skel = compiled.asset.skeleton, skel.jointCount > 0 else { return [:] }
        let pose = posedForDraw()
        let worlds = pose.worldMatrices(skel)
        let f = norm(V3(faceDir.x, 0, faceDir.z), V3(0, 0, 1))
        let yaw = atan2(f.x, f.z)
        let pitch = bodyPitch.isFinite ? bodyPitch : 0
        let rot = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
            * simd_quatf(angle: -pitch, axis: V3(1, 0, 0))
        let rc = simd_float3x3(rot).columns
        let s = modelScale.isFinite && modelScale > 0 ? modelScale : 1
        let rad = radius.isFinite ? radius : 0
        let origin = V3(pos.x.isFinite ? pos.x : 0, (pos.y.isFinite ? pos.y : rad) - rad, pos.z.isFinite ? pos.z : 0)
        var out: [String: V3] = [:]
        out.reserveCapacity(min(skel.names.count, pose.joints.count))
        for j in 0..<min(skel.names.count, pose.joints.count) {
            let p = j < skel.parents.count ? skel.parents[j] : -1
            let parent = (p >= 0 && p < worlds.count && p != j) ? worlds[p] : matrix_identity_float4x4
            let local = Pose.point(parent, pose.joints[j].translation)
            let wp = rc.0 * (local.x * s) + rc.1 * (local.y * s) + rc.2 * (local.z * s) + origin
            if wp.x.isFinite && wp.y.isFinite && wp.z.isFinite { out[skel.names[j]] = wp }
        }
        return out
    }

    /// The WORLD position of one named joint for the pose drawn now, or nil when there is no such joint.
    public func worldJointPosition(_ name: String) -> V3? {
        worldJointPositions()[name]
    }

    /// The paw (end) joint of each leg chain of a skeleton: joints named `leg.<group>.<n>` are grouped by
    /// `<group>`, and each group's deepest joint (the longest ancestor chain; ties broken by the lowest rest
    /// height, then the highest index) is its paw. Names come back in skeleton order. A skeleton with no
    /// `leg.` joints gives an empty array.
    public static func pawJointNames(in skeleton: ModelSkeleton) -> [String] {
        var groups: [String: [Int]] = [:]
        for (i, name) in skeleton.names.enumerated() {
            let parts = name.split(separator: ".", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 3, parts[0] == "leg" else { continue }
            groups[parts[1], default: []].append(i)
        }
        guard !groups.isEmpty else { return [] }
        let restWorld = Pose(rest: skeleton).worldMatrices(skeleton)
        func depth(_ j: Int) -> Int {
            var d = 0, cur = j, guardSteps = 0
            while cur >= 0, cur < skeleton.parents.count, guardSteps <= skeleton.jointCount {
                let p = skeleton.parents[cur]
                if p < 0 || p >= skeleton.jointCount || p == cur { break }
                d += 1
                cur = p
                guardSteps += 1
            }
            return d
        }
        func restY(_ j: Int) -> Float {
            guard j >= 0, j < restWorld.count else { return .greatestFiniteMagnitude }
            let y = restWorld[j].columns.3.y
            return y.isFinite ? y : .greatestFiniteMagnitude
        }
        var chosen: [Int] = []
        for members in groups.values {
            guard let best = members.max(by: { a, b in
                let da = depth(a), db = depth(b)
                if da != db { return da < db }
                let ya = restY(a), yb = restY(b)
                if ya != yb { return ya > yb }
                return a < b
            }) else { continue }
            chosen.append(best)
        }
        return chosen.sorted().map { skeleton.names[$0] }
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
    /// looks away again. The weight eases in and out. `lookTarget` is a world point, as everywhere else.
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
        let q = room.fit(p, radius: r, sink: sink)
        return V3(q.x, groundHeight(room, q.x, q.z) + r - sink, q.z)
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

    // While a root-motion clip is carrying the body, the walking below does not also move it (`moveToward`
    // checks `rootMotionActive`); `advanceClips` at the end of the step applies the clip's own movement.
    private func stepBase(_ h: Float, world: World) {
        let room = world.room
        lastRoom = room
        let s = modelSize
        let r = radius
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) || (pos.x.isFinite && abs(pos.x) > 100) {
            let at = room.stand(room.eye)
            pos = V3(at.x, groundHeight(room, at.x, at.z) + r - sink, at.z)
            stopMoving()
        }
        if !(faceDir.x.isFinite && faceDir.z.isFinite) { faceDir = V3(0, 0, 1) }

        modeLeft -= h
        switch activity {
        case .walk:
            let to = goal - pos
            let gx = to.x.isFinite ? to.x : 0, gz = to.z.isFinite ? to.z : 0
            let dist = (gx * gx + gz * gz).squareRoot()
            if dist < 0.22 * s || modeLeft <= 0 {
                activity = .idle
                modeLeft = dice.range(1.2, 4.0)
                stopMoving()
            } else {
                var want = norm(V3(gx, 0, gz), facing)
                if let o = world.nearest(to: pos, not: id), o.size > s, simd_length(o.pos - pos) < 2 * o.size {
                    var away = pos - o.pos
                    away.y = 0
                    if away.x.isFinite && away.z.isFinite {
                        want = norm(want + norm(away, V3(1, 0, 0)) * 2, want)
                    }
                }
                let w = walkSpeed * (speedKnob.isFinite ? speedKnob : 1)
                let arrive = dist < 0.7 * s ? clampf(dist / (0.7 * s), 0, 1) : 1
                let target = pos + want * max(dist, 1)
                moveToward(target, speed: w * arrive, dt: h, turnRate: 2.4)
            }
        case .idle:
            stopMoving()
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
            stopMoving()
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
            stopMoving()
            pos = keepOnGround(pos, room, r)
            if modeLeft <= 0 {
                activity = .idle
                modeLeft = dice.range(0.8, 2.2)
            }
        }

        let want = chooseClip(world: world)
        if resolveClip(want) != currentClip {
            play(want, fade: transitionFade(to: want))
        }
        advanceClips(h)
        updateLook(dt: h, world: world)
        followLook(h)
    }

    // MARK: drawing

    /// The light of a world point with normal `wn` at projected depth `z`: `Shade.lum`'s recipe with the look's
    /// weights (passed in, so the look is not read through the open property for every vertex), given the depth the
    /// vertex was already projected to so the point is not projected twice.
    @inline(__always)
    private func shadeLum(_ wn: V3, at wp: V3, z: Float, cam: Camera, light: V3, amb: Float, sun: Float, face: Float)
        -> Float {
        let d = cam.pos - wp
        let l2 = simd_length_squared(d)
        let dn = simd_dot(wn, d)
        let f2: Float = l2 > 1e-12 && dn > 0 ? dn * dn / l2 : 0
        let lit = amb + sun * max(0, simd_dot(wn, light)) + face * f2
        let v = min(lit, 1) * (0.45 + 0.55 * cam.fog(z))
        return v.isFinite ? clamp01(v) : 0
    }

    /// A world point and its light for one skinned vertex, given the body rotation as a 3x3 matrix.
    @inline(__always)
    private func worldVertex(_ p: V3, _ n: V3, rot m: simd_float3x3, scale s: Float, origin: V3, cam: Camera,
                             light: V3, amb: Float, sun: Float, face: Float) -> (s: V3, lum: Float) {
        let c = m.columns
        let wp = c.0 * (p.x * s) + c.1 * (p.y * s) + c.2 * (p.z * s) + origin
        let wn = norm(c.0 * n.x + c.1 * n.y + c.2 * n.z, V3(0, 1, 0))
        let proj = cam.project(wp)
        return (proj, shadeLum(wn, at: wp, z: proj.z, cam: cam, light: light, amb: amb, sun: sun, face: face))
    }

    /// The winding of each triangle of `mesh` against its vertex normals: +1 for a mesh whose front faces are wound
    /// the usual glTF way, -1 for a mirrored one. Read once from the rest geometry, so that back faces can be culled
    /// whichever way the exporter wound them.
    private static func windingSign(_ mesh: ModelMesh) -> Float {
        let n = mesh.positions.count
        guard n > 2, mesh.normals.count >= n, mesh.indices.count >= 3 else { return 1 }
        var pos = 0, neg = 0
        var k = 0
        var seen = 0
        while k + 2 < mesh.indices.count && seen < 400 {
            let i0 = Int(mesh.indices[k]), i1 = Int(mesh.indices[k + 1]), i2 = Int(mesh.indices[k + 2])
            k += 3
            seen += 1
            guard i0 >= 0, i0 < n, i1 >= 0, i1 < n, i2 >= 0, i2 < n else { continue }
            let face = simd_cross(mesh.positions[i1] - mesh.positions[i0], mesh.positions[i2] - mesh.positions[i0])
            let avg = mesh.normals[i0] + mesh.normals[i1] + mesh.normals[i2]
            let d = simd_dot(face, avg)
            if d > 0 { pos += 1 } else if d < 0 { neg += 1 }
        }
        return neg > pos ? -1 : 1
    }

    /// Skins every mesh for the pose drawn now, or hands back the last skinning when the clips, their clocks, the
    /// fade and the aim have not changed since: the shadow pass and the picture see the same pose in one frame.
    private func skinnedGeometry() -> ([[V3]], [[V3]]) {
        let target = lookTarget ?? .zero
        // the body transform only matters for the pose while the aim is applied; without it the key ignores it
        let aiming = lookTarget != nil && lookWeight.isFinite && lookWeight > 0.001
        let key = SkinKey(clip: currentClip, time: clipTime, outgoing: outgoing, fade: fade,
                          target: target, weight: lookWeight, limit: aimLimit,
                          pos: aiming ? pos : .zero, facing: aiming ? faceDir : V3(0, 0, 1),
                          pitch: aiming ? bodyPitch : 0, scale: aiming ? modelScale : 1,
                          radius: aiming ? radius : 0, gaze: gaze)
        if skinKey == key, skinPos.count == compiled.asset.meshes.count { return (skinPos, skinNrm) }
        let asset = compiled.asset
        let pose = posedForDraw()
        var mats: [simd_float4x4] = []
        if let skel = asset.skeleton, skel.jointCount > 0 {
            mats = Skinning.matrices(pose: pose, skeleton: skel)
        }
        skinPos.removeAll(keepingCapacity: true)
        skinNrm.removeAll(keepingCapacity: true)
        for mesh in asset.meshes {
            var sp: [V3] = []
            var sn: [V3] = []
            ModelCreature.skinMesh(mesh, matrices: mats, positions: &sp, normals: &sn)
            skinPos.append(sp)
            skinNrm.append(sn)
        }
        skinKey = key
        return (skinPos, skinNrm)
    }

    /// The same linear-blend skinning as `Skinning.apply`, unrolled for the draw loop: four weights per vertex,
    /// clamped to positive and normalised, the bind pose kept where they name no joint, normals normalised.
    private static func skinMesh(_ mesh: ModelMesh, matrices: [simd_float4x4], positions: inout [V3],
                                 normals: inout [V3]) {
        let n = mesh.positions.count
        positions.removeAll(keepingCapacity: true)
        normals.removeAll(keepingCapacity: true)
        positions.reserveCapacity(n)
        normals.reserveCapacity(n)
        guard let joints = mesh.joints, let weights = mesh.weights, !matrices.isEmpty,
              joints.count >= n, weights.count >= n else {
            positions.append(contentsOf: mesh.positions)
            normals.append(contentsOf: mesh.normals)
            if normals.count < n { normals.append(contentsOf: [V3](repeating: V3(0, 1, 0), count: n - normals.count)) }
            return
        }
        if n == 0 { return }
        let jc = matrices.count
        let hasNormals = mesh.normals.count >= n
        let srcPos = mesh.positions
        let srcNrm = mesh.normals
        // room for the result, then written through raw pointers: no bounds or uniqueness check per vertex
        positions.append(contentsOf: [V3](repeating: .zero, count: n))
        normals.append(contentsOf: [V3](repeating: .zero, count: n))
        srcPos.withUnsafeBufferPointer { spb in
            srcNrm.withUnsafeBufferPointer { snb in
                joints.withUnsafeBufferPointer { jb in
                    weights.withUnsafeBufferPointer { wb in
                        matrices.withUnsafeBufferPointer { mb in
                            positions.withUnsafeMutableBufferPointer { posb in
                                normals.withUnsafeMutableBufferPointer { nrmb in
                                    guard let sp = spb.baseAddress, let po = posb.baseAddress,
                                          let no = nrmb.baseAddress, let jp = jb.baseAddress,
                                          let wp = wb.baseAddress, let mp = mb.baseAddress else { return }
                                    let sn = snb.baseAddress
                                    for i in 0..<n {
                                        let p = sp[i]
                                        let jj = jp[i]
                                        let ww = wp[i]
                                        let w0 = ww.x.isFinite && ww.x > 0 ? ww.x : 0
                                        let w1 = ww.y.isFinite && ww.y > 0 ? ww.y : 0
                                        let w2 = ww.z.isFinite && ww.z > 0 ? ww.z : 0
                                        let w3 = ww.w.isFinite && ww.w > 0 ? ww.w : 0
                                        let sum = w0 + w1 + w2 + w3
                                        if !(sum > 1e-8) {
                                            po[i] = p
                                            no[i] = hasNormals ? (sn?[i] ?? V3(0, 1, 0)) : V3(0, 1, 0)
                                            continue
                                        }
                                        let k = 1 / sum
                                        let n0 = hasNormals ? (sn?[i] ?? V3(0, 1, 0)) : V3(0, 1, 0)
                                        var pos = V3.zero
                                        var nrm = V3.zero
                                        let j0 = Int(jj.x), j1 = Int(jj.y), j2 = Int(jj.z), j3 = Int(jj.w)
                                        if w0 > 0 && j0 >= 0 && j0 < jc {
                                            let c = mp[j0].columns
                                            let w = w0 * k
                                            pos += V3(c.0.x * p.x + c.1.x * p.y + c.2.x * p.z + c.3.x,
                                                      c.0.y * p.x + c.1.y * p.y + c.2.y * p.z + c.3.y,
                                                      c.0.z * p.x + c.1.z * p.y + c.2.z * p.z + c.3.z) * w
                                            nrm += V3(c.0.x * n0.x + c.1.x * n0.y + c.2.x * n0.z,
                                                      c.0.y * n0.x + c.1.y * n0.y + c.2.y * n0.z,
                                                      c.0.z * n0.x + c.1.z * n0.y + c.2.z * n0.z) * w
                                        }
                                        if w1 > 0 && j1 >= 0 && j1 < jc {
                                            let c = mp[j1].columns
                                            let w = w1 * k
                                            pos += V3(c.0.x * p.x + c.1.x * p.y + c.2.x * p.z + c.3.x,
                                                      c.0.y * p.x + c.1.y * p.y + c.2.y * p.z + c.3.y,
                                                      c.0.z * p.x + c.1.z * p.y + c.2.z * p.z + c.3.z) * w
                                            nrm += V3(c.0.x * n0.x + c.1.x * n0.y + c.2.x * n0.z,
                                                      c.0.y * n0.x + c.1.y * n0.y + c.2.y * n0.z,
                                                      c.0.z * n0.x + c.1.z * n0.y + c.2.z * n0.z) * w
                                        }
                                        if w2 > 0 && j2 >= 0 && j2 < jc {
                                            let c = mp[j2].columns
                                            let w = w2 * k
                                            pos += V3(c.0.x * p.x + c.1.x * p.y + c.2.x * p.z + c.3.x,
                                                      c.0.y * p.x + c.1.y * p.y + c.2.y * p.z + c.3.y,
                                                      c.0.z * p.x + c.1.z * p.y + c.2.z * p.z + c.3.z) * w
                                            nrm += V3(c.0.x * n0.x + c.1.x * n0.y + c.2.x * n0.z,
                                                      c.0.y * n0.x + c.1.y * n0.y + c.2.y * n0.z,
                                                      c.0.z * n0.x + c.1.z * n0.y + c.2.z * n0.z) * w
                                        }
                                        if w3 > 0 && j3 >= 0 && j3 < jc {
                                            let c = mp[j3].columns
                                            let w = w3 * k
                                            pos += V3(c.0.x * p.x + c.1.x * p.y + c.2.x * p.z + c.3.x,
                                                      c.0.y * p.x + c.1.y * p.y + c.2.y * p.z + c.3.y,
                                                      c.0.z * p.x + c.1.z * p.y + c.2.z * p.z + c.3.z) * w
                                            nrm += V3(c.0.x * n0.x + c.1.x * n0.y + c.2.x * n0.z,
                                                      c.0.y * n0.x + c.1.y * n0.y + c.2.y * n0.z,
                                                      c.0.z * n0.x + c.1.z * n0.y + c.2.z * n0.z) * w
                                        }
                                        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) { pos = p }
                                        let nn = norm(nrm, V3(0, 1, 0))
                                        po[i] = pos
                                        no[i] = nn.x.isFinite && nn.y.isFinite && nn.z.isFinite ? nn : V3(0, 1, 0)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    open func draw(_ pen: Pen, world: World) {
        draw(pen, light: world.light)
    }

    /// Draws the animal into `pen` for a light from `light` (a unit vector towards it), without needing a World.
    public func draw(_ pen: Pen, light: V3) {
        let asset = compiled.asset
        let s = modelScale
        let cam = pen.cam
        let f = norm(V3(faceDir.x, 0, faceDir.z), V3(0, 0, 1))
        let yaw = atan2(f.x, f.z)
        // the body's pitch about its side axis (+X, positive lifting +Z to +Y), around the model origin before yaw
        let pitch = bodyPitch.isFinite ? bodyPitch : 0
        let rot = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
            * simd_quatf(angle: -pitch, axis: V3(1, 0, 0))
        // the same rotation as a 3x3 matrix: a vertex is a single matrix-vector product plus the body's origin
        let rotM = simd_float3x3(rot)
        let rc = rotM.columns
        let sc0 = rc.0 * s, sc1 = rc.1 * s, sc2 = rc.2 * s
        @inline(__always) func scaledRotate(_ p: V3) -> V3 {
            sc0 * p.x + sc1 * p.y + sc2 * p.z
        }
        @inline(__always) func rotate(_ n: V3) -> V3 { rc.0 * n.x + rc.1 * n.y + rc.2 * n.z }
        let rad = radius.isFinite ? radius : 0
        let origin = V3(pos.x.isFinite ? pos.x : 0, (pos.y.isFinite ? pos.y : rad) - rad, pos.z.isFinite ? pos.z : 0)
        let (allPos, allNrm) = skinnedGeometry()
        if windings.count != asset.meshes.count {
            windings = asset.meshes.map { ModelCreature.windingSign($0) }
        }
        let lookNow = look
        let amb = lookNow.lumAmbient, sun = lookNow.lumSun, face = lookNow.lumFacing
        // a map of the light keeps the far side of what casts it: draw its back faces there, and the side facing
        // the picture in a picture
        let forShadowMap = pen.isShadowMap
        let camFwd = cam.fwd, camRight = cam.right, camUp = cam.up
        let originRel = origin - cam.pos
        let camFocal = cam.focal, camAspect = cam.aspect, camCx = cam.cx, camCy = cam.cy
        // the camera axes and the light brought into the model's own space: dot(M p, a) = dot(p, M^T a)
        let rightInModel = V3(simd_dot(rc.0, camRight), simd_dot(rc.1, camRight), simd_dot(rc.2, camRight))
        let upInModel = V3(simd_dot(rc.0, camUp), simd_dot(rc.1, camUp), simd_dot(rc.2, camUp))
        let fwdInModel = V3(simd_dot(rc.0, camFwd), simd_dot(rc.1, camFwd), simd_dot(rc.2, camFwd))
        let lightInModel = V3(simd_dot(rc.0, light), simd_dot(rc.1, light), simd_dot(rc.2, light))
        let originInModel = V3(simd_dot(rc.0, originRel), simd_dot(rc.1, originRel), simd_dot(rc.2, originRel))
        let cRight = simd_dot(originRel, camRight)
        let cUp = simd_dot(originRel, camUp)
        let cFwd = simd_dot(originRel, camFwd)
        for (mi, mesh) in asset.meshes.enumerated() {
            let n = mesh.positions.count
            guard n > 0, mi < allPos.count, mi < allNrm.count else { continue }
            // a prop mesh (`prop.<name>`) is hidden until `showProp` shows it
            if let prop = propKeyByMesh[mi], !shownProps.contains(prop) { continue }
            let sp = allPos[mi]
            let sn = allNrm[mi]
            guard sp.count >= n, sn.count >= n else { continue }
            let part = max(mesh.part, 0)
            if mesh.isLines {
                // a thread material with a flat colour (baseColorFactor or a colour variant) carries its palette
                // index in par.z as a negative code, so `cell` resolves the colour from the live variant
                let threadCode: Float
                if let ti = threadIndex[mesh.material] { threadCode = -Float(ti + 1) } else { threadCode = 0 }
                var k = 0
                while k + 1 < mesh.indices.count {
                    let ia = Int(mesh.indices[k]), ib = Int(mesh.indices[k + 1])
                    k += 2
                    guard ia >= 0, ia < n, ib >= 0, ib < n else { continue }
                    let a = worldVertex(sp[ia], sn[ia], rot: rotM, scale: s, origin: origin, cam: cam, light: light,
                                        amb: amb, sun: sun, face: face)
                    let b = worldVertex(sp[ib], sn[ib], rot: rotM, scale: s, origin: origin, cam: cam, light: light,
                                        amb: amb, sun: sun, face: face)
                    let ua = ia < mesh.uvs.count ? mesh.uvs[ia] : SIMD2<Float>(0, 0)
                    let ub = ib < mesh.uvs.count ? mesh.uvs[ib] : SIMD2<Float>(0, 0)
                    let u = (ua.x.isFinite ? ua.x : 0) * 0.5 + (ub.x.isFinite ? ub.x : 0) * 0.5
                    let v = (ua.y.isFinite ? ua.y : 0) * 0.5 + (ub.y.isFinite ? ub.y : 0) * 0.5
                    // Flat threads have no texture lookup. Carry their projected
                    // tangent so a whisker can follow the curve through the grid.
                    let par = threadCode < 0 ? V3(b.s.x - a.s.x, b.s.y - a.s.y, threadCode) : V3(u, v, 0)
                    pen.thread(a.s, b.s, lumA: a.lum, lumB: b.lum, par: par, part: part)
                }
            } else {
                if vtxScratch.count < n {
                    vtxScratch.append(contentsOf: [Vtx](repeating: Vtx(s: .zero, lum: 0, p: .zero),
                                                        count: n - vtxScratch.count))
                }
                let uvs = mesh.uvs
                let hasUV = uvs.count >= n
                if forShadowMap {
                    // a map of the light reads only the projected points: skip the shading and parameter work
                    sp.withUnsafeBufferPointer { spb in
                        vtxScratch.withUnsafeMutableBufferPointer { vpb in
                            guard let sp = spb.baseAddress, let vp = vpb.baseAddress else { return }
                            for i in 0..<n {
                                let p = sp[i]
                                let dr = simd_dot(p, rightInModel) * s + cRight
                                let du = simd_dot(p, upInModel) * s + cUp
                                let df = simd_dot(p, fwdInModel) * s + cFwd
                                let z = max(df, 0.05)
                                let k = camFocal / z
                                let proj = V3(camCx + dr * k * camAspect, camCy - du * k, z)
                                vp[i] = Vtx(s: proj, lum: 0, p: .zero)
                            }
                        }
                    }
                } else {
                    sp.withUnsafeBufferPointer { spb in
                        sn.withUnsafeBufferPointer { snb in
                            uvs.withUnsafeBufferPointer { uvb in
                                vtxScratch.withUnsafeMutableBufferPointer { vpb in
                                    guard let sp = spb.baseAddress, let sn = snb.baseAddress,
                                          let vp = vpb.baseAddress else { return }
                                    let uvBase = uvb.baseAddress
                                    for i in 0..<n {
                                        let p = sp[i]
                                        let dr = simd_dot(p, rightInModel) * s + cRight
                                        let du = simd_dot(p, upInModel) * s + cUp
                                        let df = simd_dot(p, fwdInModel) * s + cFwd
                                        let z = max(df, 0.05)
                                        let k = camFocal / z
                                        let proj = V3(camCx + dr * k * camAspect, camCy - du * k, z)
                                        // skinned normals come out unit length, so the rotation keeps them unit; dot
                                        // products with world vectors are taken in model space
                                        let nr = sn[i]
                                        let l2 = dr * dr + du * du + df * df
                                        let dn = s * simd_dot(nr, p) + simd_dot(nr, originInModel)
                                        let f2: Float = l2 > 1e-12 && dn > 0 ? dn * dn / l2 : 0
                                        let lit = amb + sun * max(0, simd_dot(nr, lightInModel)) + face * f2
                                        let v = min(lit, 1) * (0.45 + 0.55 * cam.fog(z))
                                        let lum = v.isFinite ? clamp01(v) : 0
                                        let u: Float, vv: Float
                                        if hasUV, let uvBase = uvBase {
                                            let uv = uvBase[i]
                                            u = uv.x.isFinite ? uv.x : 0
                                            vv = uv.y.isFinite ? uv.y : 0
                                        } else {
                                            u = 0
                                            vv = 0
                                        }
                                        vp[i] = Vtx(s: proj, lum: lum, p: V3(u, vv, 0))
                                    }
                                }
                            }
                        }
                    }
                }
                let wind = mi < windings.count ? windings[mi] : 1
                let wantFront: Float = forShadowMap ? -1 : 1
                let indices = mesh.indices
                indices.withUnsafeBufferPointer { ipb in
                    vtxScratch.withUnsafeBufferPointer { vpb in
                        guard let ip = ipb.baseAddress, let vp = vpb.baseAddress else { return }
                        let count = indices.count
                        var k = 0
                        while k + 2 < count {
                            let i0 = Int(ip[k]), i1 = Int(ip[k + 1]), i2 = Int(ip[k + 2])
                            k += 3
                            guard i0 >= 0, i0 < n, i1 >= 0, i1 < n, i2 >= 0, i2 < n else { continue }
                            // triangles that face away from the eye never show in a picture; a shadow map keeps
                            // the far side of the animal, so there it is the faces towards the eye that never show
                            let a = vp[i0].s, b = vp[i1].s, c = vp[i2].s
                            let cross = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
                            if !(cross * wind * wantFront < -1e-6) { continue }
                            pen.surface(vp[i0], vp[i1], vp[i2], part: part)
                        }
                    }
                }
            }
            // the feature dots of this mesh: one single cell each, at its mask region's centre
            for feat in compiled.features where feat.mesh == mi {
                let kind = featureKind(blue: feat.blue)
                guard kind != 0 else { continue }
                let c = feat.corners
                guard c.0 >= 0, c.0 < sp.count, c.1 >= 0, c.1 < sp.count, c.2 >= 0, c.2 < sp.count else { continue }
                let b = feat.bary
                let px = sp[c.0] * b.x + sp[c.1] * b.y
                let lp = px + sp[c.2] * b.z
                let nx = sn[c.0] * b.x + sn[c.1] * b.y
                let ln = norm(nx + sn[c.2] * b.z, V3(0, 1, 0))
                let wp = scaledRotate(lp) + origin
                let wn = norm(rotate(ln), V3(0, 1, 0))
                let proj = cam.project(wp)
                let lum = shadeLum(wn, at: wp, z: proj.z, cam: cam, light: light, amb: amb, sun: sun, face: face)
                let u = feat.uv.x.isFinite ? feat.uv.x : 0
                let v = feat.uv.y.isFinite ? feat.uv.y : 0
                var dot = proj
                // Include grazing angles within one row of the silhouette. A
                // profile eye can lie just behind its brow at the cell centre.
                let rowHeight = proj.z / max(camFocal, 1)
                if featureRelief > 0, !pen.isShadowMap, simd_dot(wn, cam.pos - wp) >= -rowHeight {
                    dot.z -= min(featureRelief * s, rowHeight)
                }
                pen.dot(dot, lum: lum, par: V3(u, v, Float(kind)), part: part)
            }
        }
    }

    /// For checks and tools: draws the animal into `buf` from `cam` and a light from `light`, as `draw` does for a
    /// frame, with `ids` as the object ids of its parts. Nothing is stepped and no World is needed.
    public func draw(into buf: CellBuffer, cam: Camera, light: V3, ids: Pen.Ids) {
        draw(Pen(buf, cam, ids: ids), light: light)
    }

    // MARK: cells

    /// Bilinear sample of `tex` at `uv`, wrapping, returning the stored channels as 0...1. The same result as
    /// `ModelTexture.sample` for the red, green and blue channels, written for the per-cell path: no modulo in the
    /// four texel lookups, no alpha read. A not-a-number or short texture gives zero.
    @inline(__always)
    private static func sampleRGB(_ tex: ModelTexture, _ uv: SIMD2<Float>) -> V3 {
        let w = tex.width, h = tex.height
        guard w > 0, h > 0, tex.pixels.count >= 4 else { return .zero }
        let u = uv.x.isFinite ? uv.x - uv.x.rounded(.down) : 0
        let v = uv.y.isFinite ? uv.y - uv.y.rounded(.down) : 0
        let fx = u * Float(w) - 0.5, fy = v * Float(h) - 0.5
        let x0f = fx.rounded(.down), y0f = fy.rounded(.down)
        let tx = fx - x0f, ty = fy - y0f
        var x0 = Int(x0f), y0 = Int(y0f)
        if x0 < 0 { x0 += w } else if x0 >= w { x0 -= w }
        if y0 < 0 { y0 += h } else if y0 >= h { y0 -= h }
        let x1 = x0 + 1 >= w ? 0 : x0 + 1
        let y1 = y0 + 1 >= h ? 0 : y0 + 1
        let px = tex.pixels
        let i00 = (y0 * w + x0) * 4, i10 = (y0 * w + x1) * 4
        let i01 = (y1 * w + x0) * 4, i11 = (y1 * w + x1) * 4
        let n = px.count
        guard i00 >= 0, i00 + 2 < n, i10 + 2 < n, i01 + 2 < n, i11 + 2 < n else { return .zero }
        let ax = 1 - tx, ay = 1 - ty
        let w00 = ax * ay, w10 = tx * ay, w01 = ax * ty, w11 = tx * ty
        let inv: Float = 1 / 255
        let r = (Float(px[i00]) * w00 + Float(px[i10]) * w10 + Float(px[i01]) * w01 + Float(px[i11]) * w11) * inv
        let g = (Float(px[i00 + 1]) * w00 + Float(px[i10 + 1]) * w10 + Float(px[i01 + 1]) * w01 + Float(px[i11 + 1]) * w11) * inv
        let b = (Float(px[i00 + 2]) * w00 + Float(px[i10 + 2]) * w10 + Float(px[i01 + 2]) * w01 + Float(px[i11 + 2]) * w11) * inv
        return V3(r.isFinite ? clamp01(r) : 0, g.isFinite ? clamp01(g) : 0, b.isFinite ? clamp01(b) : 0)
    }

    /// The texture colour a cell's palette tints with: the 32x32 box-downsampled copy made at load (of the current
    /// colour variant), so fur streaks never muddy a cell and a cell samples a tiny texture. Falls back to the full
    /// texture, then the default colour.
    private func baseColor(at uv: SIMD2<Float>) -> V3 {
        guard let tex = currentBaseLow ?? currentBase ?? compiled.baseLow ?? compiled.asset.baseColor,
              tex.width > 0, tex.height > 0, tex.pixels.count >= 4 else {
            return ModelCreature.defaultBase
        }
        return ModelCreature.sampleRGB(tex, uv)
    }

    final func maskColor(at uv: SIMD2<Float>) -> V3 {
        guard let tex = compiled.asset.mask, tex.width > 0, tex.height > 0, tex.pixels.count >= 4 else { return .zero }
        return ModelCreature.sampleRGB(tex, uv)
    }

    /// The glyph a stripe mark runs in, from the way the mask's red changes between neighbouring cells of the same
    /// part: the stroke along the stripe, which runs square to the red gradient. Falls back to `look.stripeFallback`.
    private func stripeGlyph(_ patch: Patch, fallback: UInt8) -> UInt8 {
        guard let tex = compiled.asset.mask, tex.width > 0, tex.height > 0 else { return fallback }
        @inline(__always) func redAt(_ dc: Int, _ dr: Int) -> Float {
            let q = patch.near(dc, dr)
            return ModelCreature.sampleRGB(tex, SIMD2<Float>(q.x.isFinite ? q.x : 0, q.y.isFinite ? q.y : 0)).x
        }
        let gx = redAt(1, 0) - redAt(-1, 0)
        let gy = redAt(0, 1) - redAt(0, -1)
        if abs(gx) + abs(gy) > 1e-3 {
            let g = strokeGlyph(-gy, gx)
            if g != 0 { return g }
        }
        return fallback
    }

    /// The rim glyph of a cell, following `Shade.rim`'s light condition: on the silhouette against the background or
    /// another animal where the form turns away from the light (`lum < rimBelow`), and between parts of the same
    /// animal only where this part stands in front of the neighbour by a real depth gap (`look.partGap` of the
    /// animal's size), never along a seam where parts meet. `Shade.rim` itself still shows a rim at every part seam,
    /// which is what the hand-drawn animals want.
    final func modelRim(_ patch: Patch, lum l: Float, gap: Float, below: Float) -> UInt8? {
        let e = patch.rim()
        guard e.edge else { return nil }
        var inFront = false
        var outside = false
        if let g = patch.partFrontGap(-1, 0) {
            if g.isFinite && g > gap { inFront = true }
        } else if patch.sideIsOutside(-1, 0) { outside = true }
        if let g = patch.partFrontGap(1, 0) {
            if g.isFinite && g > gap { inFront = true }
        } else if patch.sideIsOutside(1, 0) { outside = true }
        if let g = patch.partFrontGap(0, -1) {
            if g.isFinite && g > gap { inFront = true }
        } else if patch.sideIsOutside(0, -1) { outside = true }
        if let g = patch.partFrontGap(0, 1) {
            if g.isFinite && g > gap { inFront = true }
        } else if patch.sideIsOutside(0, 1) { outside = true }
        if inFront { return rimGlyph(e.gx, e.gy, round: true) }
        guard outside, l < below else { return nil }
        return rimGlyph(e.gx, e.gy, round: true)
    }

    /// Whether its cells give the glow extra light; a species with eyeshine overrides this and `glow`.
    open var glows: Bool { false }
    /// The extra glow light behind a cell, given the glyph and colour `cell` chose; zero for none.
    open func glow(glyph: UInt8, color: V3) -> V3 { .zero }

    open func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        let L = look
        let p = patch.par
        let uv = SIMD2<Float>(p.x.isFinite ? p.x : 0, p.y.isFinite ? p.y : 0)
        let base = baseColor(at: uv)
        let l = patch.lum.isFinite ? clamp01(patch.lum) : 0

        // a feature dot that draw projected: par.z says which (1 eye, 2 nose, 3 mouth)
        let fz = p.z
        if fz.isFinite && fz >= 0.5 && fz <= 3.5 {
            let kind = Int(fz.rounded())
            var dotLook = L
            dotLook.dotsFromMask = true
            let blue: Float
            switch kind {
            case 1: blue = L.eyeMin.isFinite ? L.eyeMin : 1
            case 2: blue = (L.noseRange.lowerBound + L.noseRange.upperBound) * 0.5
            default: blue = (L.mouthRange.lowerBound + L.mouthRange.upperBound) * 0.5
            }
            return dotLook.cell(lum: l, base: base, mask: V3(0, 0, blue), rim: nil)
        }

        // a flat-colour thread: par.z is a negative code (-1, -2, ...) into the current variant's thread palette
        if fz.isFinite && fz <= -0.5 {
            let idx = Int((-fz - 1).rounded())
            if idx >= 0, idx < threadPalette.count {
                let szT = size.isFinite && size > 0 ? size : max(Self.species.size, 0.01)
                let shareT = L.partGap.isFinite ? max(L.partGap, 0) : 0
                let rimT = modelRim(patch, lum: l, gap: shareT * szT, below: L.rimBelow)
                var cellLookT = L
                cellLookT.dotsFromMask = false
                return cellLookT.cell(lum: l, base: threadPalette[idx], mask: .zero, rim: rimT)
            }
        }

        // everything else: red and green from the mask; blue only as the iris of a look with `eyeCells` (the
        // feature dots, and with `eyeCells` the pupil, come from draw)
        let mask = maskColor(at: uv)
        var stroke: UInt8 = 0
        if mask.x > L.stripeThreshold {
            stroke = stripeGlyph(patch, fallback: L.stripeFallback)
        }
        let sz = size.isFinite && size > 0 ? size : max(Self.species.size, 0.01)
        let share = L.partGap.isFinite ? max(L.partGap, 0) : 0
        let rim = modelRim(patch, lum: l, gap: share * sz, below: L.rimBelow)
        var cellLook = L
        cellLook.dotsFromMask = false
        return cellLook.cell(lum: l, base: base, mask: mask, rim: rim, stroke: stroke)
    }
}

// MARK: foot-slide measurement (tools only: nothing here moves or draws an animal)

/// What the body was doing while a foot was planted, classified from public state alone (`pos`, `facing`,
/// `sink` and the walk clip's declared speed). The order is the precedence: wading first (a distinct
/// medium), then turning, standing, stopping, straight walk, and anything else.
public enum FootSlideClass: String, CaseIterable {
    case straightWalk = "straight walk"
    case turning
    case stopping
    case standing
    case wading
    case other

    /// Table order for reports.
    public var order: Int {
        switch self {
        case .straightWalk: return 0
        case .turning: return 1
        case .stopping: return 2
        case .standing: return 3
        case .wading: return 4
        case .other: return 5
        }
    }
}

/// One bucket of planted-foot samples: a class of body motion under one clip (or every clip for a class
/// total). `slides` holds the horizontal slide speeds in world metres a second.
public struct FootSlideBucket {
    public let classification: FootSlideClass
    public let clip: String
    public private(set) var slides: [Float] = []
    public private(set) var bodySpeedSum: Float = 0

    public init(classification: FootSlideClass, clip: String) {
        self.classification = classification
        self.clip = clip
    }

    public var samples: Int { slides.count }
    public var meanSlide: Float {
        guard !slides.isEmpty else { return 0 }
        return slides.reduce(0, +) / Float(slides.count)
    }
    /// The 90th percentile, nearest-rank: the smallest value at least 90% of the samples are at or below.
    public var p90Slide: Float {
        guard !slides.isEmpty else { return 0 }
        let s = slides.sorted()
        let idx = max(0, min(s.count - 1, Int((0.9 * Float(s.count)).rounded(.up)) - 1))
        return s[idx]
    }
    public var meanBodySpeed: Float {
        guard !slides.isEmpty else { return 0 }
        return bodySpeedSum / Float(slides.count)
    }
    /// Mean slide as a share of the mean body speed in this bucket; nil when the body barely moved.
    public var shareOfBodySpeed: Float? {
        let b = meanBodySpeed
        guard b.isFinite, b > 1e-6 else { return nil }
        return meanSlide / b
    }

    mutating func add(slide: Float, bodySpeed: Float) {
        slides.append(slide)
        bodySpeedSum += bodySpeed
    }
    mutating func merge(_ other: FootSlideBucket) {
        slides.append(contentsOf: other.slides)
        bodySpeedSum += other.bodySpeedSum
    }
}

/// The result of a `FootSlideSampler` run: the paw joints it measured, the contact rule it used, the
/// per-class-and-clip buckets, the per-class totals, and the walk clip's stride speed.
public struct FootSlideReport {
    /// the paw joint names measured, one per leg chain (empty when the rig has no `leg.` joints)
    public let pawJoints: [String]
    /// the contact height used, world metres above `room.ground`
    public let contactHeight: Float
    /// the walk clip's declared speed in the world: its `speed` times `modelScale`
    public let declaredWalkSpeed: Float
    /// one bucket per (class, clip) pair that had planted samples, in table order
    public let buckets: [FootSlideBucket]
    /// one merged bucket per class that had planted samples, clip "(all)"
    public let classTotals: [FootSlideBucket]
    /// one bucket per (class, clip) pair for the contacts-based measure (`contactsBuckets`), in table order
    public let contactsBuckets: [FootSlideBucket]
    /// one merged contacts-based bucket per class that had planted samples, clip "(all)"
    public let contactsClassTotals: [FootSlideBucket]
    /// planted samples counted for the stride speed (straight walk under the `walk` clip)
    public let strideSamples: Int
    /// mean speed of planted feet relative to the body there, world metres a second; nil when none
    public let strideMeanSpeed: Float?
    /// mean body speed over those same samples; nil when none
    public let strideBodyMeanSpeed: Float?
    /// the lowest any measured foot came above the room's ground, over every observed step; nil when
    /// no foot was ever observed. Tells a perched species (feet never near the ground) from a contact
    /// rule the paw joint always sits above.
    public let minFootHeight: Float?

    public var totalContactSamples: Int { buckets.reduce(0) { $0 + $1.samples } }

    public func samples(in classification: FootSlideClass) -> Int {
        classTotals.first { $0.classification == classification }?.samples ?? 0
    }
    public func total(in classification: FootSlideClass) -> FootSlideBucket? {
        classTotals.first { $0.classification == classification }
    }
    public var allFinite: Bool {
        buckets.allSatisfy { $0.slides.allSatisfy { $0.isFinite } }
            && contactsBuckets.allSatisfy { $0.slides.allSatisfy { $0.isFinite } }
            && (strideMeanSpeed?.isFinite ?? true) && (strideBodyMeanSpeed?.isFinite ?? true)
            && declaredWalkSpeed.isFinite && contactHeight.isFinite
    }
}

/// Measures how much one imported animal's feet slide while they should be planted. Feed it one
/// `observe(dt:)` after each fixed step the animal took, and read `report()` at the end. A foot counts
/// as planted on a step when its world position is within `contactHeight` above the room's ground there
/// and its vertical speed is under 0.15 m/s; a slide sample needs the foot planted on two steps in a
/// row. Alongside that height rule it also buckets a contacts-based measure: a step counts when it lies
/// wholly inside one of the current clip's declared `contacts` ranges for that foot (the foot name is the
/// paw joint's `leg.<foot>` prefix) with the first and last 20% of the range left out, so roll-off at the
/// ends of a contact is not counted as slide. It never moves the animal, plays a clip or touches a cell buffer.
public final class FootSlideSampler {
    /// vertical speed under which a low foot counts as planted, world metres a second
    public static let maxPlantedVerticalSpeed: Float = 0.15

    public let pawJoints: [String]
    /// 0.03 m plus 2% of the animal's size, in world metres
    public let contactHeight: Float
    public let declaredWalkSpeed: Float

    private let creature: ModelCreature
    private let room: Room
    private var prevFeet: [String: V3] = [:]
    private var prevPlanted: [String: Bool] = [:]
    private var prevPos: V3?
    private var prevYaw: Float?
    private var prevBodySpeed: Float = 0
    private var buckets: [FootSlideKey: FootSlideBucket] = [:]
    private var contactsBuckets: [FootSlideKey: FootSlideBucket] = [:]
    private var prevClip: String?
    private var prevClipTime: Float = 0
    private var strideSum: Float = 0
    private var strideBodySum: Float = 0
    private var strideSamples = 0
    private var minFootHeight: Float?

    private struct FootSlideKey: Hashable {
        var classification: FootSlideClass
        var clip: String
    }

    public init(creature: ModelCreature, room: Room) {
        self.creature = creature
        self.room = room
        if let skel = creature.compiled.asset.skeleton {
            pawJoints = ModelCreature.pawJointNames(in: skel)
        } else {
            pawJoints = []
        }
        let sz = creature.size.isFinite && creature.size > 0 ? creature.size : 1
        contactHeight = 0.03 + 0.02 * sz
        let w = creature.walkSpeed
        declaredWalkSpeed = w.isFinite && w > 0 ? w : 0
    }

    /// The class of one step from the body's public state: `speed` and `prevSpeed` are the horizontal
    /// world speeds now and last step, `yawRate` the turn rate in radians a second, `walkSpeed` the
    /// walk clip's declared speed in the world.
    public static func classify(speed: Float, prevSpeed: Float, yawRate: Float, sink: Float,
                                walkSpeed: Float) -> FootSlideClass {
        let ws = walkSpeed.isFinite && walkSpeed > 0 ? walkSpeed : 0
        if sink.isFinite && sink > 0.02 { return .wading }
        if abs(yawRate) >= 0.15 { return .turning }
        if speed <= 0.02 && abs(yawRate) < 0.05 { return .standing }
        if speed > 0.02 && ws > 0 && speed < 0.5 * ws && speed < prevSpeed { return .stopping }
        if ws > 0 && speed > 0.3 * ws && abs(yawRate) < 0.15 { return .straightWalk }
        return .other
    }

    /// One step of the animal, `dt` seconds after the last observed one. A bad `dt` or a missing joint
    /// leaves the previous state untouched for that foot.
    public func observe(dt: Float) {
        guard pawJoints.isEmpty == false, dt.isFinite, dt > 0 else { return }
        let c = creature
        let pos = c.pos
        guard pos.x.isFinite && pos.y.isFinite && pos.z.isFinite else { return }
        let joints = c.worldJointPositions()
        let bodyDeltaH: V3
        let bodySpeed: Float
        if let pp = prevPos {
            var d = pos - pp
            d.y = 0
            let dOK = d.x.isFinite && d.z.isFinite
            bodyDeltaH = dOK ? d : .zero
            bodySpeed = dOK ? simd_length(d) / dt : 0
        } else {
            bodyDeltaH = .zero
            let v = c.vel
            var hv = v
            hv.y = 0
            bodySpeed = hv.x.isFinite && hv.z.isFinite ? simd_length(hv) : 0
        }
        let facing = c.facing
        let yaw = atan2(facing.x.isFinite ? facing.x : 0, facing.z.isFinite ? facing.z : 1)
        let yawRate: Float = prevYaw.map { wrapAngle(yaw - $0) / dt } ?? 0
        let speedForClass = bodySpeed.isFinite && bodySpeed >= 0 ? bodySpeed : 0
        let prevSpeed = prevPos != nil ? prevBodySpeed : speedForClass
        let classification = FootSlideSampler.classify(
            speed: speedForClass, prevSpeed: prevSpeed,
            yawRate: yawRate.isFinite ? yawRate : 0, sink: c.sink, walkSpeed: declaredWalkSpeed)
        let clip = c.currentClip.isEmpty ? "(none)" : c.currentClip
        for name in pawJoints {
            guard let cur = joints[name], cur.x.isFinite, cur.y.isFinite, cur.z.isFinite else { continue }
            let gRaw = room.ground(cur.x, cur.z)
            let g = gRaw.isFinite ? gRaw : 0
            let height = cur.y - g
            if height.isFinite { minFootHeight = min(minFootHeight ?? height, height) }
            var planted = false
            if let prev = prevFeet[name] {
                let vy = (cur.y - prev.y) / dt
                planted = (cur.y - g) < contactHeight
                    && vy.isFinite && abs(vy) < FootSlideSampler.maxPlantedVerticalSpeed
                // contacts-based measure: this step wholly inside a trimmed contact range of the same clip
                if let prevClipName = prevClip, prevClipName == clip,
                   let ranges = c.compiled.asset.clips[clip]?.contacts[FootSlideSampler.footName(ofPaw: name)],
                   c.clipTime.isFinite, prevClipTime.isFinite, c.clipTime >= prevClipTime,
                   ranges.contains(where: { r in
                       let len = r.y - r.x
                       return prevClipTime >= r.x + 0.2 * len - 1e-9 && c.clipTime <= r.y - 0.2 * len + 1e-9
                   }) {
                    var dh = cur - prev
                    dh.y = 0
                    let slide = (dh.x.isFinite && dh.z.isFinite) ? simd_length(dh) / dt : 0
                    if slide.isFinite && slide >= 0 {
                        let key = FootSlideKey(classification: classification, clip: clip)
                        var bucket = contactsBuckets[key] ?? FootSlideBucket(classification: classification, clip: clip)
                        bucket.add(slide: slide, bodySpeed: speedForClass)
                        contactsBuckets[key] = bucket
                    }
                }
                if prevPlanted[name] == true && planted {
                    var dh = cur - prev
                    dh.y = 0
                    let slide = (dh.x.isFinite && dh.z.isFinite) ? simd_length(dh) / dt : 0
                    if slide.isFinite && slide >= 0 {
                        let key = FootSlideKey(classification: classification, clip: clip)
                        var bucket = buckets[key] ?? FootSlideBucket(classification: classification, clip: clip)
                        bucket.add(slide: slide, bodySpeed: speedForClass)
                        buckets[key] = bucket
                        if classification == .straightWalk && clip == "walk" && prevPos != nil {
                            let rel = dh - bodyDeltaH
                            let stride = rel.x.isFinite && rel.z.isFinite ? simd_length(rel) / dt : 0
                            if stride.isFinite && stride >= 0 {
                                strideSum += stride
                                strideBodySum += speedForClass
                                strideSamples += 1
                            }
                        }
                    }
                }
            }
            prevFeet[name] = cur
            prevPlanted[name] = planted
        }
        prevPos = pos
        prevYaw = yaw
        prevBodySpeed = speedForClass
        prevClip = clip
        prevClipTime = c.clipTime
    }

    /// The `leg.<foot>` name a paw joint's contacts are keyed by (`leg.FL.3` -> `leg.FL`).
    static func footName(ofPaw name: String) -> String {
        name.split(separator: ".", omittingEmptySubsequences: true).prefix(2).joined(separator: ".")
    }

    /// The buckets gathered so far, with the class totals merged and the walk stride speed.
    public func report() -> FootSlideReport {
        let sorted = buckets.values.sorted { a, b in
            if a.classification.order != b.classification.order {
                return a.classification.order < b.classification.order
            }
            return a.clip < b.clip
        }
        var totals: [FootSlideBucket] = []
        for cls in FootSlideClass.allCases.sorted(by: { $0.order < $1.order }) {
            var merged = FootSlideBucket(classification: cls, clip: "(all)")
            for b in sorted where b.classification == cls { merged.merge(b) }
            if merged.samples > 0 { totals.append(merged) }
        }
        let sortedContacts = contactsBuckets.values.sorted { a, b in
            if a.classification.order != b.classification.order {
                return a.classification.order < b.classification.order
            }
            return a.clip < b.clip
        }
        var contactsTotals: [FootSlideBucket] = []
        for cls in FootSlideClass.allCases.sorted(by: { $0.order < $1.order }) {
            var merged = FootSlideBucket(classification: cls, clip: "(all)")
            for b in sortedContacts where b.classification == cls { merged.merge(b) }
            if merged.samples > 0 { contactsTotals.append(merged) }
        }
        return FootSlideReport(
            pawJoints: pawJoints, contactHeight: contactHeight, declaredWalkSpeed: declaredWalkSpeed,
            buckets: sorted, classTotals: totals,
            contactsBuckets: sortedContacts, contactsClassTotals: contactsTotals,
            strideSamples: strideSamples,
            strideMeanSpeed: strideSamples > 0 ? strideSum / Float(strideSamples) : nil,
            strideBodyMeanSpeed: strideSamples > 0 ? strideBodySum / Float(strideSamples) : nil,
            minFootHeight: minFootHeight)
    }
}
