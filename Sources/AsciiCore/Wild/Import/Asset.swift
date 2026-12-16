// Galley V2 import types: the in-memory model the glTF loader fills, and the model creature, model place and frame
// converter read. The contract for the files these come from is docs/ASSETS.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// One mesh of an imported model: a triangle surface, or loose edges drawn as threads.
public struct ModelMesh {
    public var name: String
    /// the body part it belongs to, in the order of `ModelAsset.parts`; for scenery, 0
    public var part: Int
    public var positions: [V3]
    public var normals: [V3]
    public var uvs: [SIMD2<Float>]
    /// up to four joint indices a vertex follows, when the mesh is skinned
    public var joints: [SIMD4<UInt16>]?
    /// the weight of each of those joints
    public var weights: [SIMD4<Float>]?
    /// triangle indices (three a triangle), or line pairs when `isLines` is set
    public var indices: [UInt32]
    /// loose edges, as pairs of indices: drawn as threads
    public var isLines: Bool
    /// the material index into the glTF material list
    public var material: Int

    public init(name: String, part: Int = 0, positions: [V3] = [], normals: [V3] = [],
                uvs: [SIMD2<Float>] = [], joints: [SIMD4<UInt16>]? = nil, weights: [SIMD4<Float>]? = nil,
                indices: [UInt32] = [], isLines: Bool = false, material: Int = 0) {
        self.name = name
        self.part = part
        self.positions = positions
        self.normals = normals
        self.uvs = uvs
        self.joints = joints
        self.weights = weights
        self.indices = indices
        self.isLines = isLines
        self.material = material
    }
}

/// An image texture: RGBA8 pixels, row 0 at the top, sampled bilinearly with wrap.
public struct ModelTexture {
    public var width: Int
    public var height: Int
    /// `width * height * 4` bytes: red, green, blue, alpha
    public var pixels: [UInt8]
    /// true for base colour (sRGB), false for data such as the mask texture
    public var isSRGB: Bool

    public init(width: Int, height: Int, pixels: [UInt8] = [], isSRGB: Bool = false) {
        self.width = width
        self.height = height
        self.pixels = pixels
        self.isSRGB = isSRGB
    }

    /// Bilinear sample at `uv`, wrapping at the edges. Returns the stored values as 0...1 (sRGB encoded when
    /// `isSRGB`, linear otherwise): turning base colour into linear light is the caller's job. An empty texture, a
    /// short buffer or a coordinate that is not a number gives zero (or the wrapped start), never a crash.
    public func sample(uv: SIMD2<Float>) -> SIMD4<Float> {
        guard width > 0, height > 0, pixels.count >= 4 else { return .zero }
        let u = uv.x.isFinite ? uv.x - uv.x.rounded(.down) : 0
        let v = uv.y.isFinite ? uv.y - uv.y.rounded(.down) : 0
        let fx = u * Float(width) - 0.5
        let fy = v * Float(height) - 0.5
        let x0f = fx.rounded(.down), y0f = fy.rounded(.down)
        let tx = fx - x0f, ty = fy - y0f
        let x0 = Int(x0f), y0 = Int(y0f)
        let a = texel(x0, y0), b = texel(x0 + 1, y0)
        let c = texel(x0, y0 + 1), d = texel(x0 + 1, y0 + 1)
        let top = a * (1 - tx) + b * tx
        let low = c * (1 - tx) + d * tx
        return top * (1 - ty) + low * ty
    }

    /// One texel, wrapped, as 0...1; zero where the pixel buffer is too short.
    private func texel(_ x: Int, _ y: Int) -> SIMD4<Float> {
        let ix = ((x % width) + width) % width
        let iy = ((y % height) + height) % height
        let i = (iy * width + ix) * 4
        guard i >= 0, i + 3 < pixels.count else { return .zero }
        return SIMD4<Float>(Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2]), Float(pixels[i + 3])) / 255
    }
}

/// The armature of an animal: joints from the root down, their rest pose and their inverse bind matrices.
public struct ModelSkeleton {
    /// joint names, in index order
    public var names: [String]
    /// parent joint of each joint; -1 for the root
    public var parents: [Int]
    /// the matrix that takes a vertex from mesh space into each joint's space at bind time
    public var inverseBind: [simd_float4x4]
    /// rest local pose of each joint: translation
    public var restTranslation: [V3]
    /// rest local pose of each joint: rotation
    public var restRotation: [simd_quatf]
    /// rest local pose of each joint: scale
    public var restScale: [V3]

    public init(names: [String] = [], parents: [Int] = [], inverseBind: [simd_float4x4] = [],
                restTranslation: [V3] = [], restRotation: [simd_quatf] = [], restScale: [V3] = []) {
        self.names = names
        self.parents = parents
        self.inverseBind = inverseBind
        self.restTranslation = restTranslation
        self.restRotation = restRotation
        self.restScale = restScale
    }

    public var jointCount: Int { names.count }

    /// The index of the joint with this name, or nil when there is none.
    public func index(of name: String) -> Int? {
        names.firstIndex(of: name)
    }
}

/// One animation of an animal. In place, the root stays still and the engine moves the body; a clip marked
/// `rootMotion` instead carries the body's own movement on the `root` joint (see `docs/ASSETS.md`, "Clips that
/// move the body (root motion)"), and the engine moves and turns the body by what the root does.
public struct ModelClip {
    public enum Path: String {
        case translation, rotation, scale
    }

    public enum Interpolation: String {
        case linear, step
    }

    /// One joint's track: its key times and values. Values are `(x, y, z, 0)` for translation and scale, and the
    /// quaternion `(x, y, z, w)` for rotation.
    public typealias Channel = (joint: Int, path: Path, interpolation: Interpolation, times: [Float],
                               values: [SIMD4<Float>])

    public var name: String
    /// seconds, the end of the longest channel
    public var duration: Float
    public var loop: Bool
    /// metres a second for a looping gait, 0 when the clip does not walk
    public var speed: Float
    /// seconds of cross-fade into this clip, from `extras.galley.fadeIn` (default 0.25)
    public var fadeIn: Float
    /// seconds of cross-fade out of this clip, from `extras.galley.fadeOut` (default 0.25)
    public var fadeOut: Float
    /// true when the clip carries the body's own movement on the `root` joint, from `extras.galley.rootMotion`
    /// (default false): the engine applies the root's change of X/Z translation and yaw to the body each step and
    /// draws the pose with the root held at the clip's start values in X/Z and yaw (root Y, pitch and roll stay)
    public var rootMotion: Bool
    /// planted-foot contact ranges in seconds, per foot part (for example `"leg.FL": [[0.0, 0.35], ...]`), from
    /// `extras.galley.contacts`: each range is `(start, end)` with `0 <= start <= end`; malformed entries are
    /// dropped by the loader. Empty when the clip gives none. The engine stores them; nothing locks feet to them yet.
    public var contacts: [String: [SIMD2<Float>]]
    public var channels: [Channel]

    /// The default cross-fade, in seconds, for a clip whose extras do not give one.
    public static let defaultFade: Float = 0.25

    public init(name: String, duration: Float = 0, loop: Bool = false, speed: Float = 0,
                fadeIn: Float = ModelClip.defaultFade, fadeOut: Float = ModelClip.defaultFade,
                rootMotion: Bool = false, contacts: [String: [SIMD2<Float>]] = [:],
                channels: [Channel] = []) {
        self.name = name
        self.duration = duration
        self.loop = loop
        self.speed = speed
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.rootMotion = rootMotion
        self.contacts = contacts
        self.channels = channels
    }
}

/// One colour variant of an imported animal, from the materials' extras: its base-colour texture override (nil to
/// keep the asset's default texture) and the flat colour of each thread material in this variant. Thread colours
/// are sRGB-encoded 0...1, the same space as the base-colour texture, converted from the glTF linear values.
public struct ModelColourVariant {
    /// the variant's name, the word of the species' choice knob (for example `white` or `rufous`)
    public var name: String
    /// this variant's base-colour texture; nil keeps `ModelAsset.baseColor`
    public var baseColor: ModelTexture?
    /// flat colour per glTF material index of a thread material: sRGB-encoded 0...1
    public var threadColors: [Int: V3]

    public init(name: String, baseColor: ModelTexture? = nil, threadColors: [Int: V3] = [:]) {
        self.name = name
        self.baseColor = baseColor
        self.threadColors = threadColors
    }
}

/// One imported animal: its parts, meshes, armature, clips and textures.
public struct ModelAsset {
    /// the animal's key, the file's name without its extension (for example `tiger`)
    public var key: String
    /// part names in part-number order, from root extras `galley.parts`, else the mesh names in order. Prop meshes
    /// (`prop.<name>`) are not parts: they get their own part numbers after these, in the order they appear.
    public var parts: [String]
    public var meshes: [ModelMesh]
    public var skeleton: ModelSkeleton?
    /// clips by name (`idle`, `walk`, `turn.L`, ...)
    public var clips: [String: ModelClip]
    /// the real colours, sRGB: the default colour variant's base-colour texture when the asset has variants
    public var baseColor: ModelTexture?
    /// red: dark markings, green: pale areas, blue: features
    public var mask: ModelTexture?
    /// the axis-aligned box of the rest pose, in metres
    public var bounds: (min: V3, max: V3)
    /// Flat colour of each thread material (by glTF material index), sRGB-encoded 0...1, from its explicit
    /// `baseColorFactor`. Used where a colour variant does not override it.
    public var threadColors: [Int: V3]
    /// the colour variants from the materials' extras, in knob order: the default variant first, then the rest by
    /// name. Empty when the asset has no variants.
    public var colourVariants: [ModelColourVariant]
    /// the default variant's name from `galley.variant`, nil when the asset has no variants
    public var defaultColourVariant: String?

    public init(key: String, parts: [String] = [], meshes: [ModelMesh] = [], skeleton: ModelSkeleton? = nil,
                clips: [String: ModelClip] = [:], baseColor: ModelTexture? = nil, mask: ModelTexture? = nil,
                bounds: (min: V3, max: V3) = (.zero, .zero), threadColors: [Int: V3] = [:],
                colourVariants: [ModelColourVariant] = [], defaultColourVariant: String? = nil) {
        self.key = key
        self.parts = parts
        self.meshes = meshes
        self.skeleton = skeleton
        self.clips = clips
        self.baseColor = baseColor
        self.mask = mask
        self.bounds = bounds
        self.threadColors = threadColors
        self.colourVariants = colourVariants
        self.defaultColourVariant = defaultColourVariant
    }

    /// The part number of a part by name, or nil when the animal has no such part.
    public func part(_ name: String) -> Int? {
        parts.firstIndex(of: name)
    }

    /// The colour variant named `name`, or nil when the asset has none of that name.
    public func colourVariant(_ name: String) -> ModelColourVariant? {
        colourVariants.first { $0.name == name }
    }
}

/// One landmark of a place layout, from an empty named `lm.<kind>.<n>`.
public struct LayoutLandmark {
    public var kind: Landmark.Kind
    /// the number in the empty's name
    public var index: Int
    /// the empty's position
    public var at: V3
    /// the other end of a trunk or a perch segment, from its child empty `b`
    public var b: V3?
    /// half the width and depth of a pool, or the reach of anything else, from the empty's scale
    public var halfExtent: V3
    /// the radius in metres of a trunk or a perch, from `extras.galley.radius`; nil where the empty does not give one
    public var radius: Float?

    public init(kind: Landmark.Kind, index: Int = 0, at: V3 = .zero, b: V3? = nil, halfExtent: V3 = .zero,
                radius: Float? = nil) {
        self.kind = kind
        self.index = index
        self.at = at
        self.b = b
        self.halfExtent = halfExtent
        self.radius = radius
    }
}

/// One imported place: its ground, scenery, landmarks, the hero camera and the midday sun.
public struct PlaceLayout {
    /// the place's key, the file's name without its extension (for example `jungle`)
    public var key: String
    /// the ground mesh
    public var terrain: ModelMesh?
    /// scenery meshes, each with its material (`Mat.ground`, `Mat.rock`, `Mat.water`, `Mat.trunk`, `Mat.foliage`,
    /// `Mat.grass`, `Mat.prop`) and its variant read from the mesh name `<material>.<variant>.<n>` ("" when the name
    /// has no variant). The variant `far` is distant skyline.
    public var scenery: [(material: UInt8, variant: String, mesh: ModelMesh)]
    public var landmarks: [LayoutLandmark]
    /// the camera the scene is framed from: position, rotation, vertical field of view in radians
    public var camera: (position: V3, rotation: simd_quatf, yfov: Float)?
    /// the direction towards the sun at midday
    public var sun: V3?

    public init(key: String, terrain: ModelMesh? = nil, scenery: [(material: UInt8, variant: String, mesh: ModelMesh)] = [],
                landmarks: [LayoutLandmark] = [],
                camera: (position: V3, rotation: simd_quatf, yfov: Float)? = nil, sun: V3? = nil) {
        self.key = key
        self.terrain = terrain
        self.scenery = scenery
        self.landmarks = landmarks
        self.camera = camera
        self.sun = sun
    }
}

/// Why an asset could not be read or used. Every case carries a message for the person reading the log.
public enum AssetError: Error, LocalizedError, CustomStringConvertible {
    /// the file could not be read
    case file(String)
    /// the bytes are not a valid glTF 2.0 binary, or a field is the wrong shape
    case format(String)
    /// a glTF feature the engine does not support (compressed meshes, another encoding, a missing extension)
    case unsupported(String)
    /// something the asset needs is absent: a required node, a buffer, a view, a texture
    case missing(String)

    public var message: String {
        switch self {
        case .file(let m), .format(let m), .unsupported(let m), .missing(let m): return m
        }
    }

    public var errorDescription: String? { message }
    public var description: String { message }
}

