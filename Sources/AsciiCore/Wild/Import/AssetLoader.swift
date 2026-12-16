// Galley V2 import: reads glTF 2.0 binary assets into the engine's model and place layout types.
// The contract for the files is docs/ASSETS.md. Malformed input throws AssetError; nothing traps.
import Foundation
import simd
import ImageIO
import CoreGraphics
import CoreFoundation

/// Reads an animal or a place layout from a `.glb` file.
public enum AssetLoader {
    // MARK: animal

    public static func animal(_ url: URL) throws -> ModelAsset {
        let key = url.deletingPathExtension().lastPathComponent
        let (json, binData) = try GLB.load(url)
        let g = try GLTF(json: json, bin: [UInt8](binData), url: url)
        let tree = try g.nodeTree()
        let order = tree.order

        // Part names and their order: root extras `galley.parts`, else the mesh names in order.
        var parts: [String] = []
        if let fromExtras = try g.partNamesFromExtras(order: order) {
            parts = fromExtras
        } else {
            for ni in order {
                guard g.nodes[ni]["mesh"] != nil else { continue }
                var name = g.nodeName(ni)
                if name.isEmpty, let mi = asInt(g.nodes[ni]["mesh"]), mi >= 0, mi < g.meshes.count {
                    name = (g.meshes[mi]["name"] as? String) ?? ""
                }
                if name.hasSuffix(".thread") { name = String(name.dropLast(7)) }
                // prop meshes are not body parts: they get their own part numbers after the body parts
                if name.hasPrefix("prop.") { continue }
                if !name.isEmpty && !parts.contains(name) { parts.append(name) }
            }
        }

        // Prop meshes (`prop.<name>`) are hidden by default and never count as body parts: each prop gets its own
        // part number after the body parts, in traversal order.
        var propParts: [String: Int] = [:]
        for ni in order {
            guard g.nodes[ni]["mesh"] != nil else { continue }
            let mi = try g.meshIndex(ofNode: ni)
            var name = g.nodeName(ni)
            if name.isEmpty { name = (g.meshes[mi]["name"] as? String) ?? "mesh\(mi)" }
            guard name.hasPrefix("prop."), name.count > 5 else { continue }
            if propParts[name] == nil { propParts[name] = parts.count + propParts.count }
        }

        let skeleton = try g.buildSkeleton(tree: tree)
        let jointMap = g.jointNodeMap()

        var meshes: [ModelMesh] = []
        var meshOrder: [(part: Int, lines: Int, seq: Int)] = []
        for ni in order {
            let node = g.nodes[ni]
            guard node["mesh"] != nil else { continue }
            let mi = try g.meshIndex(ofNode: ni)
            var name = g.nodeName(ni)
            if name.isEmpty { name = (g.meshes[mi]["name"] as? String) ?? "mesh\(mi)" }
            let part: Int
            if name.hasPrefix("prop.") {
                part = propParts[name] ?? parts.count
            } else {
                part = g.partIndex(for: name, parts: parts)
            }
            let skinned: Bool
            if let skinVal = node["skin"] {
                let si = asInt(skinVal) ?? -1
                guard si >= 0, si < g.skins.count else {
                    throw AssetError.format("node '\(name)' references skin \(skinVal) out of range (file has \(g.skins.count) skins)")
                }
                skinned = true
            } else {
                skinned = false
            }
            let built = try g.buildPrimitives(nodeName: name, meshIndex: mi, world: tree.world[ni],
                                              bake: !skinned, part: part)
            for m in built {
                meshOrder.append((part: m.part, lines: m.isLines ? 1 : 0, seq: meshes.count))
                meshes.append(m)
            }
        }
        // Part-number order; a part's loose edges follow its triangles.
        let sorted = meshOrder.enumerated().sorted { a, b in
            if a.element.part != b.element.part { return a.element.part < b.element.part }
            if a.element.lines != b.element.lines { return a.element.lines < b.element.lines }
            return a.element.seq < b.element.seq
        }
        let orderedMeshes = sorted.map { meshes[$0.offset] }

        if let skel = skeleton {
            let jointCount = skel.jointCount
            for m in orderedMeshes {
                guard let joints = m.joints else { continue }
                for jv in joints {
                    for c in 0..<4 where Int(jv[c]) >= jointCount {
                        throw AssetError.format("mesh '\(m.name)' references joint \(jv[c]) out of range (skeleton has \(jointCount) joints)")
                    }
                }
            }
        }

        let baseSel = try g.baseColorSelection()
        let variantInfo = try g.colourVariants(baseTexture: baseSel?.texture, baseImage: baseSel?.imageIndex)
        let baseColor = variantInfo.baseColor
        let mask = try g.maskTexture(key: key)
        let clips = try g.buildClips(jointMap: jointMap)

        var lo = V3(repeating: .greatestFiniteMagnitude)
        var hi = V3(repeating: -.greatestFiniteMagnitude)
        var anyVertex = false
        for m in orderedMeshes {
            for p in m.positions {
                anyVertex = true
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
        }
        let bounds: (min: V3, max: V3) = anyVertex ? (lo, hi) : (.zero, .zero)

        return ModelAsset(key: key, parts: parts, meshes: orderedMeshes, skeleton: skeleton, clips: clips,
                          baseColor: baseColor, mask: mask, bounds: bounds,
                          threadColors: variantInfo.threadColors, colourVariants: variantInfo.variants,
                          defaultColourVariant: variantInfo.defaultName)
    }

    // MARK: place

    public static func place(_ url: URL) throws -> PlaceLayout {
        let key = url.deletingPathExtension().lastPathComponent
        let (json, binData) = try GLB.load(url)
        let g = try GLTF(json: json, bin: [UInt8](binData), url: url)
        let tree = try g.nodeTree()
        let order = tree.order

        var terrain: ModelMesh? = nil
        var terrainPrims: [ModelMesh] = []
        var scenery: [(material: UInt8, variant: String, mesh: ModelMesh)] = []
        var landmarks: [LayoutLandmark] = []
        var camera: (position: V3, rotation: simd_quatf, yfov: Float)? = nil
        var sun: V3? = nil

        for ni in order {
            let node = g.nodes[ni]
            let name = g.nodeName(ni)
            if node["mesh"] != nil {
                let mi = try g.meshIndex(ofNode: ni)
                let meshName = name.isEmpty ? ((g.meshes[mi]["name"] as? String) ?? "mesh\(mi)") : name
                let built = try g.buildPrimitives(nodeName: meshName, meshIndex: mi, world: tree.world[ni],
                                                  bake: true, part: 0)
                if meshName == "terrain" {
                    terrainPrims.append(contentsOf: built)
                } else if let mat = placeMaterial(meshName) {
                    let variant = placeVariant(meshName)
                    for m in built { scenery.append((material: mat, variant: variant, mesh: m)) }
                } else {
                    let base = meshName.split(separator: ".", maxSplits: 1).first.map(String.init) ?? meshName
                    throw AssetError.format("place mesh '\(meshName)' names unknown scenery material '\(base)' (expected ground, rock, water, trunk, foliage, grass or prop)")
                }
            }
            if name.hasPrefix("lm.") {
                landmarks.append(try g.landmark(node: ni, name: name, tree: tree))
            }
            if name == "camera.hero" {
                guard let ci = asInt(node["camera"]), ci >= 0, ci < g.cameras.count else {
                    throw AssetError.format("node 'camera.hero' references camera \(node["camera"] ?? "nothing") out of range (file has \(g.cameras.count) cameras)")
                }
                let cam = g.cameras[ci]
                let type = (cam["type"] as? String) ?? "perspective"
                guard type == "perspective" else {
                    throw AssetError.unsupported("camera.hero is '\(type)', not a perspective camera")
                }
                guard let persp = cam["perspective"] as? [String: Any],
                      let yfov = asDouble(persp["yfov"]), yfov.isFinite, yfov > 0 else {
                    throw AssetError.format("camera.hero has no valid perspective yfov")
                }
                let world = tree.world[ni]
                let pos = V3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
                camera = (pos, rotation(from: world), Float(yfov))
            }
            if name == "sun" {
                let nodeExt = node["extensions"] as? [String: Any]
                let lp = nodeExt?["KHR_lights_punctual"] as? [String: Any]
                guard let li = asInt(lp?["light"]), li >= 0, li < g.lights.count else {
                    throw AssetError.missing("node 'sun' has no KHR_lights_punctual light")
                }
                let light = g.lights[li]
                let type = (light["type"] as? String) ?? ""
                guard type == "directional" else {
                    throw AssetError.unsupported("sun light is '\(type)', not a directional light")
                }
                let rot = rotation(from: tree.world[ni])
                let dir = simd_act(rot, SIMD3<Float>(0, 0, 1))
                let len = simd_length(dir)
                guard len.isFinite, len > 1e-6 else {
                    throw AssetError.format("sun light has no valid direction")
                }
                sun = dir / len
            }
        }

        if terrainPrims.count == 1 {
            terrain = terrainPrims[0]
        } else if terrainPrims.count > 1 {
            terrain = try mergeMeshes(terrainPrims, name: "terrain")
        }

        return PlaceLayout(key: key, terrain: terrain, scenery: scenery, landmarks: landmarks,
                           camera: camera, sun: sun)
    }

    // MARK: helpers

    private static func placeMaterial(_ meshName: String) -> UInt8? {
        if meshName == "terrain" { return Mat.ground }
        let base = meshName.split(separator: ".", maxSplits: 1).first.map(String.init) ?? meshName
        switch base {
        case "ground": return Mat.ground
        case "rock": return Mat.rock
        case "water": return Mat.water
        case "trunk": return Mat.trunk
        case "foliage": return Mat.foliage
        case "grass": return Mat.grass
        case "prop": return Mat.prop
        default: return nil
        }
    }

    /// The variant of a scenery mesh name: `<material>.<variant>.<n>` has the variant as its second token, while
    /// `<material>.<n>` has none (""). It is read from the mesh name, never from the glTF material name.
    private static func placeVariant(_ meshName: String) -> String {
        let tokens = meshName.split(separator: ".", omittingEmptySubsequences: false)
        guard tokens.count >= 3 else { return "" }
        return String(tokens[1])
    }

    private static func mergeMeshes(_ parts: [ModelMesh], name: String) throws -> ModelMesh {
        let isLines = parts[0].isLines
        for p in parts.dropFirst() where p.isLines != isLines {
            throw AssetError.format("'\(name)' mixes triangles and lines in its primitives")
        }
        var out = ModelMesh(name: name, part: 0, isLines: isLines, material: parts[0].material)
        for p in parts {
            let base = UInt32(out.positions.count)
            out.positions.append(contentsOf: p.positions)
            if !out.normals.isEmpty || !p.normals.isEmpty {
                if out.normals.count < out.positions.count - p.positions.count {
                    out.normals.append(contentsOf: [V3](repeating: .zero, count: out.positions.count - p.positions.count - out.normals.count))
                }
                if p.normals.isEmpty {
                    out.normals.append(contentsOf: [V3](repeating: .zero, count: p.positions.count))
                } else {
                    out.normals.append(contentsOf: p.normals)
                }
            }
            if !out.uvs.isEmpty || !p.uvs.isEmpty {
                if out.uvs.count < out.positions.count - p.positions.count {
                    out.uvs.append(contentsOf: [SIMD2<Float>](repeating: .zero, count: out.positions.count - p.positions.count - out.uvs.count))
                }
                if p.uvs.isEmpty {
                    out.uvs.append(contentsOf: [SIMD2<Float>](repeating: .zero, count: p.positions.count))
                } else {
                    out.uvs.append(contentsOf: p.uvs)
                }
            }
            out.indices.append(contentsOf: p.indices.map { $0 &+ base })
        }
        return out
    }
}

// MARK: - JSON helpers

private func isJSONBool(_ n: NSNumber) -> Bool {
    return CFGetTypeID(n) == CFBooleanGetTypeID()
}

private func asBool(_ value: Any?) -> Bool? {
    guard let n = value as? NSNumber, isJSONBool(n) else { return nil }
    return n.boolValue
}

private func asDouble(_ value: Any?) -> Double? {
    guard let value = value else { return nil }
    if let n = value as? NSNumber {
        if isJSONBool(n) { return nil }
        return n.doubleValue
    }
    return nil
}

private func asInt(_ value: Any?) -> Int? {
    guard let value = value else { return nil }
    if let n = value as? NSNumber {
        if isJSONBool(n) { return nil }
        let d = n.doubleValue
        guard d.isFinite, d == d.rounded(), abs(d) < 9e15 else { return nil }
        return Int(d)
    }
    return nil
}

/// A glTF linear colour channel (0...1) encoded to sRGB 0...1, the space the engine's base-colour textures and
/// palettes are in. A value outside 0...1 is clamped; a value that is not a number gives 0.
private func srgbFromLinear(_ c: Float) -> Float {
    let v = clamp01(c)
    return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
}

private func vec3(_ value: Any?, what: String) throws -> V3 {
    guard let arr = value as? [Any], arr.count == 3 else {
        throw AssetError.format("\(what) is not three numbers")
    }
    guard let x = asDouble(arr[0]), let y = asDouble(arr[1]), let z = asDouble(arr[2]),
          x.isFinite, y.isFinite, z.isFinite else {
        throw AssetError.format("\(what) contains a value that is not a finite number")
    }
    let v = V3(Float(x), Float(y), Float(z))
    guard v.x.isFinite, v.y.isFinite, v.z.isFinite else {
        throw AssetError.format("\(what) is out of range for Float")
    }
    return v
}

private func vec4(_ value: Any?, what: String) throws -> SIMD4<Float> {
    guard let arr = value as? [Any], arr.count == 4 else {
        throw AssetError.format("\(what) is not four numbers")
    }
    var out = SIMD4<Float>()
    for c in 0..<4 {
        guard let d = asDouble(arr[c]), d.isFinite else {
            throw AssetError.format("\(what) contains a value that is not a finite number")
        }
        let f = Float(d)
        guard f.isFinite else { throw AssetError.format("\(what) is out of range for Float") }
        out[c] = f
    }
    return out
}

private func mat4(_ value: Any?, what: String) throws -> simd_float4x4 {
    guard let arr = value as? [Any], arr.count == 16 else {
        throw AssetError.format("\(what) is not 16 numbers")
    }
    var f = [Float](repeating: 0, count: 16)
    for i in 0..<16 {
        guard let d = asDouble(arr[i]), d.isFinite else {
            throw AssetError.format("\(what) contains a value that is not a finite number")
        }
        let v = Float(d)
        guard v.isFinite else { throw AssetError.format("\(what) is out of range for Float") }
        f[i] = v
    }
    let c0 = SIMD4<Float>(f[0], f[1], f[2], f[3])
    let c1 = SIMD4<Float>(f[4], f[5], f[6], f[7])
    let c2 = SIMD4<Float>(f[8], f[9], f[10], f[11])
    let c3 = SIMD4<Float>(f[12], f[13], f[14], f[15])
    return simd_float4x4(columns: (c0, c1, c2, c3))
}

private func makeTranslation(_ t: V3) -> simd_float4x4 {
    var m = matrix_identity_float4x4
    m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
    return m
}

private func makeScale(_ s: V3) -> simd_float4x4 {
    simd_float4x4(diagonal: SIMD4<Float>(s.x, s.y, s.z, 1))
}

private func rotation(from m: simd_float4x4) -> simd_quatf {
    let c0 = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let c1 = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let c2 = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let l0 = simd_length(c0), l1 = simd_length(c1), l2 = simd_length(c2)
    let r0 = (l0.isFinite && l0 > 1e-9) ? c0 / l0 : SIMD3<Float>(1, 0, 0)
    let r1 = (l1.isFinite && l1 > 1e-9) ? c1 / l1 : SIMD3<Float>(0, 1, 0)
    let r2 = (l2.isFinite && l2 > 1e-9) ? c2 / l2 : SIMD3<Float>(0, 0, 1)
    let r = simd_float3x3(columns: (r0, r1, r2))
    let q = simd_quatf(r)
    let imag = simd_length(q.imag)
    let mag = imag * imag + q.real * q.real
    guard imag.isFinite, q.real.isFinite, mag.isFinite, mag > 1e-12 else { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
    return q
}

private func decompose(_ m: simd_float4x4) -> (translation: V3, rotation: simd_quatf, scale: V3) {
    let t = V3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    let c0 = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let c1 = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let c2 = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    var sx = simd_length(c0), sy = simd_length(c1), sz = simd_length(c2)
    if !(sx.isFinite && sx > 1e-9) { sx = 1 }
    if !(sy.isFinite && sy > 1e-9) { sy = 1 }
    if !(sz.isFinite && sz > 1e-9) { sz = 1 }
    let r = simd_float3x3(columns: (c0 / sx, c1 / sy, c2 / sz))
    let q = simd_quatf(r)
    let mag = simd_length(q.imag) * simd_length(q.imag) + q.real * q.real
    let rot = (mag.isFinite && q.real.isFinite && mag > 1e-12) ? q.normalized : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    return (t, rot, V3(sx, sy, sz))
}

private func transformPoint(_ m: simd_float4x4, _ p: V3) -> V3 {
    let v = m * SIMD4<Float>(p.x, p.y, p.z, 1)
    return V3(v.x, v.y, v.z)
}

private func normalMatrix(_ m: simd_float4x4) -> simd_float3x3 {
    let a = simd_float3x3(columns: (
        SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z),
        SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z),
        SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    ))
    let det = simd_determinant(a)
    if det.isFinite && abs(det) > 1e-12 {
        return simd_inverse(a).transpose
    }
    return a
}

// MARK: - glTF document

private struct AccessorLayout {
    let componentType: Int
    let components: Int
    let count: Int
    let normalized: Bool
    let stride: Int
    let elementSize: Int
    let base: Int
    let type: String
}

private struct NodeTree {
    let parent: [Int]
    let children: [[Int]]
    let local: [simd_float4x4]
    let translation: [V3]
    let rotation: [simd_quatf]
    let scale: [V3]
    let world: [simd_float4x4]
    let order: [Int]
}

private struct GLTF {
    let json: [String: Any]
    let bin: [UInt8]
    let url: URL
    let accessors: [[String: Any]]
    let bufferViews: [[String: Any]]
    let nodes: [[String: Any]]
    let meshes: [[String: Any]]
    let materials: [[String: Any]]
    let textures: [[String: Any]]
    let images: [[String: Any]]
    let skins: [[String: Any]]
    let animations: [[String: Any]]
    let cameras: [[String: Any]]
    let scenes: [[String: Any]]
    let lights: [[String: Any]]

    init(json: [String: Any], bin: [UInt8], url: URL) throws {
        self.json = json
        self.bin = bin
        self.url = url
        self.accessors = try GLTF.objects(json, "accessors")
        self.bufferViews = try GLTF.objects(json, "bufferViews")
        self.nodes = try GLTF.objects(json, "nodes")
        self.meshes = try GLTF.objects(json, "meshes")
        self.materials = try GLTF.objects(json, "materials")
        self.textures = try GLTF.objects(json, "textures")
        self.images = try GLTF.objects(json, "images")
        self.skins = try GLTF.objects(json, "skins")
        self.animations = try GLTF.objects(json, "animations")
        self.cameras = try GLTF.objects(json, "cameras")
        self.scenes = try GLTF.objects(json, "scenes")
        if let ext = json["extensions"] as? [String: Any],
           let lp = ext["KHR_lights_punctual"] as? [String: Any],
           let lightArr = lp["lights"] {
            guard let arr = lightArr as? [Any] else {
                throw AssetError.format("glTF extensions.KHR_lights_punctual.lights is not an array")
            }
            var out: [[String: Any]] = []
            for (i, item) in arr.enumerated() {
                guard let d = item as? [String: Any] else {
                    throw AssetError.format("glTF KHR_lights_punctual.lights[\(i)] is not an object")
                }
                out.append(d)
            }
            self.lights = out
        } else {
            self.lights = []
        }
    }

    static func objects(_ json: [String: Any], _ key: String) throws -> [[String: Any]] {
        guard let value = json[key], !(value is NSNull) else { return [] }
        guard let arr = value as? [Any] else {
            throw AssetError.format("glTF '\(key)' is not an array")
        }
        var out: [[String: Any]] = []
        out.reserveCapacity(arr.count)
        for (i, item) in arr.enumerated() {
            guard let d = item as? [String: Any] else {
                throw AssetError.format("glTF \(key)[\(i)] is not an object")
            }
            out.append(d)
        }
        return out
    }

    // MARK: nodes

    func nodeName(_ i: Int) -> String {
        guard i >= 0, i < nodes.count else { return "" }
        return (nodes[i]["name"] as? String) ?? ""
    }

    func meshIndex(ofNode i: Int) throws -> Int {
        guard i >= 0, i < nodes.count else { throw AssetError.format("node \(i) out of range") }
        guard let v = nodes[i]["mesh"] else { throw AssetError.format("node \(i) has no mesh") }
        guard let mi = asInt(v), mi >= 0, mi < meshes.count else {
            throw AssetError.format("node '\(nodeName(i))' references mesh \(v) out of range (file has \(meshes.count) meshes)")
        }
        return mi
    }

    func nodeTree() throws -> NodeTree {
        let n = nodes.count
        var parent = [Int](repeating: -1, count: n)
        var children = [[Int]](repeating: [], count: n)
        for i in 0..<n {
            guard let chVal = nodes[i]["children"], !(chVal is NSNull) else { continue }
            guard let arr = chVal as? [Any] else {
                throw AssetError.format("node \(i) '\(nodeName(i))' children is not an array")
            }
            children[i].reserveCapacity(arr.count)
            for (k, c) in arr.enumerated() {
                guard let ci = asInt(c), ci >= 0, ci < n else {
                    throw AssetError.format("node \(i) '\(nodeName(i))' child \(k) index \(c) is out of range")
                }
                if parent[ci] != -1 {
                    throw AssetError.format("node \(ci) '\(nodeName(ci))' has more than one parent")
                }
                parent[ci] = i
                children[i].append(ci)
            }
        }

        var local = [simd_float4x4](repeating: matrix_identity_float4x4, count: n)
        var translations = [V3](repeating: .zero, count: n)
        var rotations = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: n)
        var scales = [V3](repeating: V3(1, 1, 1), count: n)
        for i in 0..<n {
            let node = nodes[i]
            let name = nodeName(i)
            if let matrixVal = node["matrix"], !(matrixVal is NSNull) {
                let m = try mat4(matrixVal, what: "node \(i) '\(name)' matrix")
                let d = decompose(m)
                local[i] = m
                translations[i] = d.translation
                rotations[i] = d.rotation
                scales[i] = d.scale
            } else {
                var t = V3.zero
                if let tv = node["translation"], !(tv is NSNull) {
                    t = try vec3(tv, what: "node \(i) '\(name)' translation")
                }
                var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                if let rv = node["rotation"], !(rv is NSNull) {
                    let v = try vec4(rv, what: "node \(i) '\(name)' rotation")
                    let raw = simd_quatf(ix: v.x, iy: v.y, iz: v.z, r: v.w)
                    let len = simd_length(raw.imag)
                    if len.isFinite && raw.real.isFinite && (len * len + raw.real * raw.real) > 1e-12 {
                        q = raw.normalized
                    }
                }
                var s = V3(1, 1, 1)
                if let sv = node["scale"], !(sv is NSNull) {
                    s = try vec3(sv, what: "node \(i) '\(name)' scale")
                }
                translations[i] = t
                rotations[i] = q
                scales[i] = s
                local[i] = makeTranslation(t) * simd_float4x4(q) * makeScale(s)
            }
            let cols = local[i].columns
            let flat = [cols.0.x, cols.0.y, cols.0.z, cols.0.w, cols.1.x, cols.1.y, cols.1.z, cols.1.w,
                        cols.2.x, cols.2.y, cols.2.z, cols.2.w, cols.3.x, cols.3.y, cols.3.z, cols.3.w]
            for f in flat where !f.isFinite {
                throw AssetError.format("node \(i) '\(name)' transform has a non-finite value")
            }
        }

        var world = [simd_float4x4?](repeating: nil, count: n)
        var state = [UInt8](repeating: 0, count: n)
        func compute(_ i: Int, _ depth: Int) throws -> simd_float4x4 {
            if depth > 512 {
                throw AssetError.format("node hierarchy is too deep at node \(i) '\(nodeName(i))'")
            }
            if state[i] == 2, let w = world[i] { return w }
            if state[i] == 1 {
                throw AssetError.format("node hierarchy has a cycle at node \(i) '\(nodeName(i))'")
            }
            state[i] = 1
            let w: simd_float4x4
            if parent[i] >= 0 {
                w = try compute(parent[i], depth + 1) * local[i]
            } else {
                w = local[i]
            }
            world[i] = w
            state[i] = 2
            return w
        }
        var worldOut = [simd_float4x4](repeating: matrix_identity_float4x4, count: n)
        for i in 0..<n { worldOut[i] = try compute(i, 0) }

        // Traversal order: the scene's roots, in order, then their children.
        var roots: [Int] = []
        if let scene = scenes.first, let rootVal = scene["nodes"], !(rootVal is NSNull) {
            guard let arr = rootVal as? [Any] else {
                throw AssetError.format("scene nodes is not an array")
            }
            for (k, r) in arr.enumerated() {
                guard let ri = asInt(r), ri >= 0, ri < n else {
                    throw AssetError.format("scene root \(k) index \(r) is out of range")
                }
                roots.append(ri)
            }
        } else {
            for i in 0..<n where parent[i] < 0 { roots.append(i) }
        }
        var order: [Int] = []
        var seen = [Bool](repeating: false, count: n)
        var stack = Array(roots.reversed())
        while let i = stack.popLast() {
            if i < 0 || i >= n || seen[i] { continue }
            seen[i] = true
            order.append(i)
            for c in children[i].reversed() { stack.append(c) }
        }
        if order.isEmpty {
            for i in 0..<n { order.append(i) }
        }

        return NodeTree(parent: parent, children: children, local: local, translation: translations,
                        rotation: rotations, scale: scales, world: worldOut, order: order)
    }

    func partNamesFromExtras(order: [Int]) throws -> [String]? {
        for ni in order {
            guard let extras = nodes[ni]["extras"] as? [String: Any],
                  let galley = extras["galley"] as? [String: Any],
                  let partsVal = galley["parts"], !(partsVal is NSNull) else { continue }
            guard let arr = partsVal as? [Any] else {
                throw AssetError.format("node '\(nodeName(ni))' extras galley.parts is not an array")
            }
            var out: [String] = []
            for (k, item) in arr.enumerated() {
                guard let s = item as? String else {
                    throw AssetError.format("node '\(nodeName(ni))' extras galley.parts[\(k)] is not a string")
                }
                out.append(s)
            }
            return out
        }
        return nil
    }

    func partIndex(for nodeName: String, parts: [String]) -> Int {
        if let p = parts.firstIndex(of: nodeName) { return p }
        if nodeName.hasSuffix(".thread") {
            let base = String(nodeName.dropLast(7))
            if let p = parts.firstIndex(of: base) { return p }
        }
        return 0
    }

    // MARK: accessors

    func accessorLayout(_ index: Int, what: String) throws -> AccessorLayout {
        guard index >= 0, index < accessors.count else {
            throw AssetError.format("\(what): accessor \(index) out of range (file has \(accessors.count) accessors)")
        }
        let a = accessors[index]
        if let sp = a["sparse"], !(sp is NSNull) {
            throw AssetError.unsupported("\(what): accessor \(index) uses sparse storage, which is not supported")
        }
        let ct = asInt(a["componentType"]) ?? -1
        let compSize: Int
        switch ct {
        case 5126: compSize = 4
        case 5121: compSize = 1
        case 5123: compSize = 2
        case 5125: compSize = 4
        default:
            throw AssetError.unsupported("\(what): accessor \(index) has unsupported componentType \(a["componentType"] ?? "missing")")
        }
        let typeName = (a["type"] as? String) ?? ""
        let comps: Int
        switch typeName {
        case "SCALAR": comps = 1
        case "VEC2": comps = 2
        case "VEC3": comps = 3
        case "VEC4": comps = 4
        case "MAT2": comps = 4
        case "MAT3": comps = 9
        case "MAT4": comps = 16
        default:
            throw AssetError.format("\(what): accessor \(index) has unknown type '\(typeName)'")
        }
        guard let count = asInt(a["count"]), count >= 0 else {
            throw AssetError.format("\(what): accessor \(index) has a missing or invalid count")
        }
        let normalized = asBool(a["normalized"]) ?? false
        let elementSize = comps * compSize
        let empty = AccessorLayout(componentType: ct, components: comps, count: 0, normalized: normalized,
                                   stride: elementSize, elementSize: elementSize, base: -1, type: typeName)
        guard count > 0 else { return empty }
        guard let bvVal = a["bufferView"], !(bvVal is NSNull) else {
            // Accessor with no bufferView reads as zeros.
            return AccessorLayout(componentType: ct, components: comps, count: count, normalized: normalized,
                                  stride: elementSize, elementSize: elementSize, base: -1, type: typeName)
        }
        guard let bvi = asInt(bvVal), bvi >= 0, bvi < bufferViews.count else {
            throw AssetError.format("\(what): accessor \(index) references bufferView \(bvVal) out of range (file has \(bufferViews.count) bufferViews)")
        }
        let bv = bufferViews[bvi]
        if let biVal = bv["buffer"], let bi = asInt(biVal), bi != 0 {
            throw AssetError.unsupported("\(what): bufferView \(bvi) uses buffer \(bi); only the embedded buffer 0 is supported")
        }
        guard let bvLen = asInt(bv["byteLength"]), bvLen >= 0 else {
            throw AssetError.format("\(what): bufferView \(bvi) has a missing or invalid byteLength")
        }
        let bvOff = asInt(bv["byteOffset"]) ?? 0
        guard bvOff >= 0, bvOff <= bin.count, bvLen <= bin.count - bvOff else {
            throw AssetError.format("\(what): bufferView \(bvi) (offset \(bvOff), length \(bvLen)) is out of range of the binary chunk (\(bin.count) bytes)")
        }
        let accOff = asInt(a["byteOffset"]) ?? 0
        guard accOff >= 0 else {
            throw AssetError.format("\(what): accessor \(index) has a negative byteOffset")
        }
        let stride = asInt(bv["byteStride"]) ?? elementSize
        guard stride >= elementSize else {
            throw AssetError.format("\(what): bufferView \(bvi) byteStride \(stride) is smaller than the element size \(elementSize)")
        }
        // Bound count before multiplying to keep the range arithmetic safe.
        guard count <= (bin.count / max(elementSize, 1)) + 1 else {
            throw AssetError.format("\(what): accessor \(index) count \(count) is out of range of the buffer")
        }
        let last = accOff + (count - 1) * stride + elementSize
        guard last <= bvLen else {
            throw AssetError.format("\(what): accessor \(index) (count \(count), stride \(stride)) reads past the end of bufferView \(bvi) (\(last) > \(bvLen) bytes)")
        }
        let base = bvOff + accOff
        guard base >= 0, base + (count - 1) * stride + elementSize <= bin.count else {
            throw AssetError.format("\(what): accessor \(index) reads past the end of the buffer")
        }
        return AccessorLayout(componentType: ct, components: comps, count: count, normalized: normalized,
                              stride: stride, elementSize: elementSize, base: base, type: typeName)
    }

    private func u32(_ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bin.count else { return 0 }
        return UInt32(bin[offset]) | UInt32(bin[offset + 1]) << 8
            | UInt32(bin[offset + 2]) << 16 | UInt32(bin[offset + 3]) << 24
    }

    private func u16(_ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= bin.count else { return 0 }
        return UInt16(bin[offset]) | UInt16(bin[offset + 1]) << 8
    }

    func readFloats(_ index: Int, what: String, expectedType: String? = nil) throws -> [Float] {
        let lay = try accessorLayout(index, what: what)
        if let expected = expectedType, lay.type != expected {
            throw AssetError.format("\(what): accessor \(index) is \(lay.type), expected \(expected)")
        }
        if lay.base < 0 {
            return [Float](repeating: 0, count: lay.count * lay.components)
        }
        let compSize: Int
        switch lay.componentType {
        case 5126: compSize = 4
        case 5121: compSize = 1
        case 5123: compSize = 2
        default: compSize = 4
        }
        var out = [Float]()
        out.reserveCapacity(lay.count * lay.components)
        for k in 0..<lay.count {
            let base = lay.base + k * lay.stride
            for c in 0..<lay.components {
                let o = base + c * compSize
                switch lay.componentType {
                case 5126:
                    out.append(Float(bitPattern: u32(o)))
                case 5121:
                    let v = Float(bin[o])
                    out.append(lay.normalized ? v / 255 : v)
                case 5123:
                    let v = Float(u16(o))
                    out.append(lay.normalized ? v / 65535 : v)
                case 5125:
                    let v = Float(u32(o))
                    out.append(lay.normalized ? v / 4294967296.0 : v)
                default:
                    out.append(0)
                }
            }
        }
        return out
    }

    func readUInts(_ index: Int, what: String, expectedType: String? = nil) throws -> [UInt32] {
        let lay = try accessorLayout(index, what: what)
        if let expected = expectedType, lay.type != expected {
            throw AssetError.format("\(what): accessor \(index) is \(lay.type), expected \(expected)")
        }
        guard lay.componentType == 5121 || lay.componentType == 5123 || lay.componentType == 5125 else {
            throw AssetError.format("\(what): accessor \(index) must hold unsigned integers, not componentType \(lay.componentType)")
        }
        if lay.base < 0 {
            return [UInt32](repeating: 0, count: lay.count * lay.components)
        }
        let compSize: Int = lay.componentType == 5121 ? 1 : (lay.componentType == 5123 ? 2 : 4)
        var out = [UInt32]()
        out.reserveCapacity(lay.count * lay.components)
        for k in 0..<lay.count {
            let base = lay.base + k * lay.stride
            for c in 0..<lay.components {
                let o = base + c * compSize
                switch lay.componentType {
                case 5121: out.append(UInt32(bin[o]))
                case 5123: out.append(UInt32(u16(o)))
                default: out.append(u32(o))
                }
            }
        }
        return out
    }

    func readMatrices(_ index: Int, what: String) throws -> [simd_float4x4] {
        let lay = try accessorLayout(index, what: what)
        guard lay.type == "MAT4" else {
            throw AssetError.format("\(what): accessor \(index) is \(lay.type), expected MAT4")
        }
        guard lay.componentType == 5126 else {
            throw AssetError.format("\(what): accessor \(index) matrices must be float, not componentType \(lay.componentType)")
        }
        let f = try readFloats(index, what: what, expectedType: "MAT4")
        var out: [simd_float4x4] = []
        out.reserveCapacity(f.count / 16)
        var k = 0
        while k + 16 <= f.count {
            for j in 0..<16 where !f[k + j].isFinite {
                throw AssetError.format("\(what): matrix \(k / 16) contains a non-finite value")
            }
            let c0 = SIMD4<Float>(f[k], f[k + 1], f[k + 2], f[k + 3])
            let c1 = SIMD4<Float>(f[k + 4], f[k + 5], f[k + 6], f[k + 7])
            let c2 = SIMD4<Float>(f[k + 8], f[k + 9], f[k + 10], f[k + 11])
            let c3 = SIMD4<Float>(f[k + 12], f[k + 13], f[k + 14], f[k + 15])
            out.append(simd_float4x4(columns: (c0, c1, c2, c3)))
            k += 16
        }
        return out
    }

    // MARK: meshes

    func buildPrimitives(nodeName: String, meshIndex mi: Int, world: simd_float4x4, bake: Bool,
                         part: Int) throws -> [ModelMesh] {
        guard mi >= 0, mi < meshes.count else {
            throw AssetError.format("mesh \(mi) out of range")
        }
        let mesh = meshes[mi]
        let primVal = mesh["primitives"] ?? []
        guard let primArr = primVal as? [Any] else {
            throw AssetError.format("mesh '\(nodeName)' primitives is not an array")
        }
        var out: [ModelMesh] = []
        for (pi, pAny) in primArr.enumerated() {
            guard let prim = pAny as? [String: Any] else {
                throw AssetError.format("mesh '\(nodeName)' primitive \(pi) is not an object")
            }
            let what = "mesh '\(nodeName)' primitive \(pi)"
            let mode = asInt(prim["mode"]) ?? 4
            let isLines: Bool
            switch mode {
            case 4: isLines = false
            case 1: isLines = true
            default:
                let modeName: String
                switch mode {
                case 0: modeName = "POINTS"
                case 2: modeName = "LINE_LOOP"
                case 3: modeName = "LINE_STRIP"
                case 5: modeName = "TRIANGLE_STRIP"
                case 6: modeName = "TRIANGLE_FAN"
                default: modeName = "unknown"
                }
                throw AssetError.unsupported("\(what) uses primitive mode \(mode) (\(modeName)); only triangles (4) and lines (1) are supported")
            }
            var material = 0
            if let mv = prim["material"], !(mv is NSNull) {
                guard let m = asInt(mv), m >= 0, m < materials.count else {
                    throw AssetError.format("\(what) references material \(mv) out of range (file has \(materials.count) materials)")
                }
                material = m
            }
            guard let attrs = prim["attributes"] as? [String: Any] else {
                throw AssetError.format("\(what) has no attributes")
            }
            guard let posIndex = asInt(attrs["POSITION"]) else {
                throw AssetError.format("\(what) has no POSITION attribute")
            }
            let posFlat = try readFloats(posIndex, what: "\(what) POSITION", expectedType: "VEC3")
            var positions = [V3]()
            positions.reserveCapacity(posFlat.count / 3)
            for v in 0..<(posFlat.count / 3) {
                let p = V3(posFlat[v * 3], posFlat[v * 3 + 1], posFlat[v * 3 + 2])
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else {
                    throw AssetError.format("\(what) has a non-finite position (NaN or infinity) at vertex \(v)")
                }
                positions.append(p)
            }
            let vertexCount = positions.count

            var normals: [V3] = []
            if let nv = attrs["NORMAL"] {
                guard let ni = asInt(nv) else {
                    throw AssetError.format("\(what) NORMAL attribute is not an accessor index")
                }
                let flat = try readFloats(ni, what: "\(what) NORMAL", expectedType: "VEC3")
                guard flat.count / 3 == vertexCount else {
                    throw AssetError.format("\(what) has \(flat.count / 3) normals for \(vertexCount) vertices")
                }
                normals.reserveCapacity(vertexCount)
                for v in 0..<vertexCount {
                    let n = V3(flat[v * 3], flat[v * 3 + 1], flat[v * 3 + 2])
                    guard n.x.isFinite, n.y.isFinite, n.z.isFinite else {
                        throw AssetError.format("\(what) has a non-finite normal at vertex \(v)")
                    }
                    normals.append(n)
                }
            }

            var uvs: [SIMD2<Float>] = []
            if let uvVal = attrs["TEXCOORD_0"] {
                guard let ui = asInt(uvVal) else {
                    throw AssetError.format("\(what) TEXCOORD_0 attribute is not an accessor index")
                }
                let flat = try readFloats(ui, what: "\(what) TEXCOORD_0", expectedType: "VEC2")
                guard flat.count / 2 == vertexCount else {
                    throw AssetError.format("\(what) has \(flat.count / 2) UVs for \(vertexCount) vertices")
                }
                uvs.reserveCapacity(vertexCount)
                for v in 0..<vertexCount {
                    let u = flat[v * 2], w = flat[v * 2 + 1]
                    guard u.isFinite, w.isFinite else {
                        throw AssetError.format("\(what) has a non-finite UV at vertex \(v)")
                    }
                    uvs.append(SIMD2<Float>(u, w))
                }
            }

            if attrs["JOINTS_1"] != nil {
                throw AssetError.unsupported("\(what) has JOINTS_1: at most 4 joint influences per vertex are supported")
            }
            var joints: [SIMD4<UInt16>]? = nil
            var weights: [SIMD4<Float>]? = nil
            if attrs["JOINTS_0"] != nil || attrs["WEIGHTS_0"] != nil {
                guard let jVal = attrs["JOINTS_0"], let wVal = attrs["WEIGHTS_0"] else {
                    throw AssetError.format("\(what) needs both JOINTS_0 and WEIGHTS_0")
                }
                guard let ji = asInt(jVal), let wi = asInt(wVal) else {
                    throw AssetError.format("\(what) JOINTS_0 or WEIGHTS_0 is not an accessor index")
                }
                let jf = try readUInts(ji, what: "\(what) JOINTS_0", expectedType: "VEC4")
                guard jf.count / 4 == vertexCount else {
                    throw AssetError.format("\(what) has \(jf.count / 4) joint sets for \(vertexCount) vertices")
                }
                var jv: [SIMD4<UInt16>] = []
                jv.reserveCapacity(vertexCount)
                for v in 0..<vertexCount {
                    jv.append(SIMD4<UInt16>(UInt16(clamping: jf[v * 4]), UInt16(clamping: jf[v * 4 + 1]),
                                            UInt16(clamping: jf[v * 4 + 2]), UInt16(clamping: jf[v * 4 + 3])))
                }
                let wf = try readFloats(wi, what: "\(what) WEIGHTS_0", expectedType: "VEC4")
                guard wf.count / 4 == vertexCount else {
                    throw AssetError.format("\(what) has \(wf.count / 4) weight sets for \(vertexCount) vertices")
                }
                var wv: [SIMD4<Float>] = []
                wv.reserveCapacity(vertexCount)
                for v in 0..<vertexCount {
                    let w = SIMD4<Float>(wf[v * 4], wf[v * 4 + 1], wf[v * 4 + 2], wf[v * 4 + 3])
                    guard w.x.isFinite, w.y.isFinite, w.z.isFinite, w.w.isFinite else {
                        throw AssetError.format("\(what) has a non-finite weight at vertex \(v)")
                    }
                    wv.append(w)
                }
                joints = jv
                weights = wv
            }

            var indices: [UInt32] = []
            if let iVal = prim["indices"], !(iVal is NSNull) {
                guard let ii = asInt(iVal) else {
                    throw AssetError.format("\(what) indices is not an accessor index")
                }
                indices = try readUInts(ii, what: "\(what) indices", expectedType: "SCALAR")
                for idx in indices where idx >= UInt32(vertexCount) {
                    throw AssetError.format("\(what) has index \(idx) out of range (vertex count \(vertexCount))")
                }
            } else {
                indices = (0..<vertexCount).map { UInt32($0) }
            }
            let perPrim: Int = isLines ? 2 : 3
            if indices.count % perPrim != 0 {
                throw AssetError.format("\(what) has \(indices.count) indices, not a multiple of \(perPrim) for \(isLines ? "lines" : "triangles")")
            }

            if bake {
                let nm = normalMatrix(world)
                var baked = [V3]()
                baked.reserveCapacity(vertexCount)
                for p in positions {
                    let q = transformPoint(world, p)
                    guard q.x.isFinite, q.y.isFinite, q.z.isFinite else {
                        throw AssetError.format("\(what) has a position out of range after its node transform")
                    }
                    baked.append(q)
                }
                positions = baked
                if !normals.isEmpty {
                    var outN = [V3]()
                    outN.reserveCapacity(vertexCount)
                    for n in normals {
                        let t = nm * n
                        let len = simd_length(t)
                        if len.isFinite && len > 1e-8 {
                            outN.append(t / len)
                        } else {
                            outN.append(V3(0, 1, 0))
                        }
                    }
                    normals = outN
                }
            }

            if normals.isEmpty && !isLines {
                normals = computeNormals(positions: positions, indices: indices)
            }

            out.append(ModelMesh(name: nodeName, part: part, positions: positions, normals: normals, uvs: uvs,
                                 joints: joints, weights: weights, indices: indices, isLines: isLines,
                                 material: material))
        }
        return out
    }

    private func computeNormals(positions: [V3], indices: [UInt32]) -> [V3] {
        var normals = [V3](repeating: .zero, count: positions.count)
        var t = 0
        while t + 2 < indices.count {
            let ia = Int(indices[t]), ib = Int(indices[t + 1]), ic = Int(indices[t + 2])
            if ia < positions.count && ib < positions.count && ic < positions.count {
                let face = simd_cross(positions[ib] - positions[ia], positions[ic] - positions[ia])
                if face.x.isFinite && face.y.isFinite && face.z.isFinite {
                    normals[ia] += face
                    normals[ib] += face
                    normals[ic] += face
                }
            }
            t += 3
        }
        for i in normals.indices {
            let len = simd_length(normals[i])
            if len.isFinite && len > 1e-12 {
                normals[i] = normals[i] / len
            } else {
                normals[i] = V3(0, 1, 0)
            }
        }
        return normals
    }

    // MARK: skeleton

    func jointNodeMap() -> [Int: Int] {
        guard let skin = skins.first else { return [:] }
        guard let arr = skin["joints"] as? [Any] else { return [:] }
        var map: [Int: Int] = [:]
        for (k, v) in arr.enumerated() {
            if let ni = asInt(v), ni >= 0, ni < nodes.count, map[ni] == nil { map[ni] = k }
        }
        return map
    }

    func buildSkeleton(tree: NodeTree) throws -> ModelSkeleton? {
        guard let skin = skins.first else { return nil }
        guard let jointArr = skin["joints"] as? [Any], !jointArr.isEmpty else {
            throw AssetError.format("skin has no joints")
        }
        var jointNodes: [Int] = []
        jointNodes.reserveCapacity(jointArr.count)
        for (k, v) in jointArr.enumerated() {
            guard let ni = asInt(v), ni >= 0, ni < nodes.count else {
                throw AssetError.format("skin joint \(k) references node \(v) out of range (file has \(nodes.count) nodes)")
            }
            jointNodes.append(ni)
        }
        var map: [Int: Int] = [:]
        for (k, ni) in jointNodes.enumerated() {
            if map[ni] != nil {
                throw AssetError.format("skin lists node \(ni) '\(nodeName(ni))' as a joint twice")
            }
            map[ni] = k
        }
        var names: [String] = []
        var parents: [Int] = []
        var restT: [V3] = []
        var restR: [simd_quatf] = []
        var restS: [V3] = []
        for ni in jointNodes {
            names.append(nodeName(ni))
            let p = tree.parent[ni]
            parents.append(p >= 0 ? (map[p] ?? -1) : -1)
            restT.append(tree.translation[ni])
            restR.append(tree.rotation[ni])
            restS.append(tree.scale[ni])
        }
        var inverseBind: [simd_float4x4] = []
        if let ibmVal = skin["inverseBindMatrices"], !(ibmVal is NSNull) {
            guard let ibmi = asInt(ibmVal) else {
                throw AssetError.format("skin inverseBindMatrices is not an accessor index")
            }
            let mats = try readMatrices(ibmi, what: "skin inverseBindMatrices")
            guard mats.count == jointNodes.count else {
                throw AssetError.format("skin has \(jointNodes.count) joints but \(mats.count) inverse bind matrices")
            }
            inverseBind = mats
        } else {
            inverseBind = [simd_float4x4](repeating: matrix_identity_float4x4, count: jointNodes.count)
        }
        return ModelSkeleton(names: names, parents: parents, inverseBind: inverseBind,
                             restTranslation: restT, restRotation: restR, restScale: restS)
    }

    // MARK: animations

    func buildClips(jointMap: [Int: Int]) throws -> [String: ModelClip] {
        var out: [String: ModelClip] = [:]
        for (ai, anim) in animations.enumerated() {
            var name = (anim["name"] as? String) ?? "clip\(ai)"
            if name.isEmpty { name = "clip\(ai)" }
            var samplers: [[String: Any]] = []
            if let sv = anim["samplers"], !(sv is NSNull) {
                guard let arr = sv as? [Any] else {
                    throw AssetError.format("animation '\(name)' samplers is not an array")
                }
                for (k, item) in arr.enumerated() {
                    guard let d = item as? [String: Any] else {
                        throw AssetError.format("animation '\(name)' sampler \(k) is not an object")
                    }
                    samplers.append(d)
                }
            }
            var channels: [ModelClip.Channel] = []
            var duration: Float = 0
            if let cv = anim["channels"], !(cv is NSNull) {
                guard let arr = cv as? [Any] else {
                    throw AssetError.format("animation '\(name)' channels is not an array")
                }
                for (ci, item) in arr.enumerated() {
                    guard let ch = item as? [String: Any] else {
                        throw AssetError.format("animation '\(name)' channel \(ci) is not an object")
                    }
                    guard let target = ch["target"] as? [String: Any] else {
                        throw AssetError.format("animation '\(name)' channel \(ci) has no target")
                    }
                    let pathName = (target["path"] as? String) ?? ""
                    let path: ModelClip.Path
                    switch pathName {
                    case "translation": path = .translation
                    case "rotation": path = .rotation
                    case "scale": path = .scale
                    default:
                        throw AssetError.unsupported("animation '\(name)' channel \(ci) has unsupported target path '\(pathName)'")
                    }
                    guard let nodeIdx = asInt(target["node"]), nodeIdx >= 0, nodeIdx < nodes.count else {
                        throw AssetError.format("animation '\(name)' channel \(ci) targets node \(target["node"] ?? "nothing") out of range (file has \(nodes.count) nodes)")
                    }
                    guard let si = asInt(ch["sampler"]), si >= 0, si < samplers.count else {
                        throw AssetError.format("animation '\(name)' channel \(ci) references sampler \(ch["sampler"] ?? "nothing") out of range (file has \(samplers.count) samplers)")
                    }
                    let samp = samplers[si]
                    guard let inIdx = asInt(samp["input"]) else {
                        throw AssetError.format("animation '\(name)' sampler \(si) has no input accessor")
                    }
                    guard let outIdx = asInt(samp["output"]) else {
                        throw AssetError.format("animation '\(name)' sampler \(si) has no output accessor")
                    }
                    let interpName = (samp["interpolation"] as? String) ?? "LINEAR"
                    let interp: ModelClip.Interpolation
                    var cubic = false
                    switch interpName {
                    case "LINEAR": interp = .linear
                    case "STEP": interp = .step
                    case "CUBICSPLINE": interp = .linear; cubic = true
                    default:
                        throw AssetError.unsupported("animation '\(name)' sampler \(si) uses unsupported interpolation '\(interpName)'")
                    }
                    let times = try readFloats(inIdx, what: "animation '\(name)' input", expectedType: "SCALAR")
                    for t in times where !t.isFinite {
                        throw AssetError.format("animation '\(name)' has a non-finite key time")
                    }
                    if times.count > 1 {
                        for k in 1..<times.count where times[k] < times[k - 1] - 1e-6 {
                            throw AssetError.format("animation '\(name)' key times go backwards at key \(k)")
                        }
                    }
                    let comps = path == .rotation ? 4 : 3
                    let flat = try readFloats(outIdx, what: "animation '\(name)' output",
                                              expectedType: comps == 4 ? "VEC4" : "VEC3")
                    let keys = times.count
                    let valuesPerKey = cubic ? 3 : 1
                    guard flat.count / comps == keys * valuesPerKey else {
                        throw AssetError.format("animation '\(name)' output has \(flat.count / comps) values for \(keys) input keys (expected \(keys * valuesPerKey))")
                    }
                    var values: [SIMD4<Float>] = []
                    values.reserveCapacity(keys)
                    for k in 0..<keys {
                        let base = (cubic ? (k * 3 + 1) : k) * comps
                        let x = flat[base], y = flat[base + 1], z = flat[base + 2]
                        if comps == 4 {
                            let w = flat[base + 3]
                            guard x.isFinite, y.isFinite, z.isFinite, w.isFinite else {
                                throw AssetError.format("animation '\(name)' has a non-finite key value at key \(k)")
                            }
                            let q = SIMD4<Float>(x, y, z, w)
                            let len = simd_length(q)
                            if len.isFinite && len > 1e-8 {
                                values.append(q / len)
                            } else {
                                values.append(SIMD4<Float>(0, 0, 0, 1))
                            }
                        } else {
                            guard x.isFinite, y.isFinite, z.isFinite else {
                                throw AssetError.format("animation '\(name)' has a non-finite key value at key \(k)")
                            }
                            values.append(SIMD4<Float>(x, y, z, 0))
                        }
                    }
                    if let joint = jointMap[nodeIdx] {
                        channels.append((joint: joint, path: path, interpolation: interp, times: times, values: values))
                        if let last = times.last { duration = max(duration, last) }
                    }
                }
            }
            var loop = false
            var speed: Float = 0
            var fadeIn = ModelClip.defaultFade
            var fadeOut = ModelClip.defaultFade
            var rootMotion = false
            var contacts: [String: [SIMD2<Float>]] = [:]
            if let extras = anim["extras"] as? [String: Any],
               let galley = extras["galley"] as? [String: Any] {
                if let lv = asBool(galley["loop"]) { loop = lv }
                if let sd = asDouble(galley["speed"]), sd.isFinite, sd >= 0, Float(sd).isFinite {
                    speed = Float(sd)
                }
                if let fd = asDouble(galley["fadeIn"]), fd.isFinite, fd >= 0, Float(fd).isFinite {
                    fadeIn = Float(fd)
                }
                if let fd = asDouble(galley["fadeOut"]), fd.isFinite, fd >= 0, Float(fd).isFinite {
                    fadeOut = Float(fd)
                }
                if let rm = asBool(galley["rootMotion"]) { rootMotion = rm }
                // Foot contacts, `{"leg.FL": [[t0, t1], ...]}` in seconds. Malformed entries (not a pair of
                // finite numbers, end before start, an empty foot name) are ignored rather than failing the
                // whole asset; a negative start clamps to 0. Ranges come back sorted by start.
                if let byFoot = galley["contacts"] as? [String: Any] {
                    for (foot, rangesAny) in byFoot where !foot.isEmpty {
                        guard let ranges = rangesAny as? [Any] else { continue }
                        var parsed: [SIMD2<Float>] = []
                        for item in ranges {
                            guard let pair = item as? [Any], pair.count == 2,
                                  let s0 = asDouble(pair[0]), let e0 = asDouble(pair[1]),
                                  s0.isFinite, e0.isFinite, Float(s0).isFinite, Float(e0).isFinite else { continue }
                            let start = Float(max(s0, 0))
                            let end = Float(e0)
                            guard end.isFinite, end >= start else { continue }
                            parsed.append(SIMD2<Float>(start, end))
                        }
                        if !parsed.isEmpty {
                            contacts[foot] = parsed.sorted { $0.x < $1.x }
                        }
                    }
                }
            }
            out[name] = ModelClip(name: name, duration: duration, loop: loop, speed: speed, fadeIn: fadeIn,
                                  fadeOut: fadeOut, rootMotion: rootMotion, contacts: contacts,
                                  channels: channels)
        }
        return out
    }

    // MARK: textures

    func imageData(_ index: Int, what: String) throws -> Data {
        guard index >= 0, index < images.count else {
            throw AssetError.missing("\(what): image \(index) out of range (file has \(images.count) images)")
        }
        let img = images[index]
        if let bvVal = img["bufferView"], !(bvVal is NSNull) {
            guard let bvi = asInt(bvVal), bvi >= 0, bvi < bufferViews.count else {
                throw AssetError.format("\(what): image \(index) references bufferView \(bvVal) out of range")
            }
            let bv = bufferViews[bvi]
            guard let len = asInt(bv["byteLength"]), len >= 0 else {
                throw AssetError.format("\(what): image \(index) bufferView \(bvi) has no valid byteLength")
            }
            let off = asInt(bv["byteOffset"]) ?? 0
            guard off >= 0, off <= bin.count, len <= bin.count - off else {
                throw AssetError.format("\(what): image \(index) bufferView \(bvi) is out of range of the binary chunk")
            }
            return Data(bin[off..<(off + len)])
        }
        if let uri = img["uri"] as? String {
            if uri.hasPrefix("data:") {
                guard let comma = uri.firstIndex(of: ","),
                      let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else {
                    throw AssetError.format("\(what): image \(index) data URI could not be decoded")
                }
                return data
            }
            let decodedURI = uri.removingPercentEncoding ?? uri
            let fileURL = URL(fileURLWithPath: decodedURI, relativeTo: url.deletingLastPathComponent()).absoluteURL.standardizedFileURL
            guard let data = try? Data(contentsOf: fileURL) else {
                throw AssetError.missing("\(what): image \(index) file '\(decodedURI)' could not be read next to the asset")
            }
            return data
        }
        throw AssetError.missing("\(what): image \(index) has neither a bufferView nor a uri")
    }

    func decodeImage(_ data: Data, name: String, isSRGB: Bool) throws -> ModelTexture {
        guard !data.isEmpty else {
            throw AssetError.format("image '\(name)' is empty")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw AssetError.format("image '\(name)' is not a readable PNG or JPEG")
        }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, w <= 16384, h <= 16384 else {
            throw AssetError.format("image '\(name)' has unsupported size \(w)x\(h)")
        }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .none
            ctx.setBlendMode(.copy)
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else {
            throw AssetError.format("image '\(name)' could not be drawn into an RGBA8 buffer")
        }
        return ModelTexture(width: w, height: h, pixels: pixels, isSRGB: isSRGB)
    }

    /// The base colour of the first material with a baseColorTexture: the decoded sRGB texture and the image
    /// index it came from.
    func baseColorSelection() throws -> (texture: ModelTexture, imageIndex: Int)? {
        var chosen: [String: Any]? = nil
        for m in materials {
            if let pbr = m["pbrMetallicRoughness"] as? [String: Any],
               let bct = pbr["baseColorTexture"] as? [String: Any], !bct.isEmpty {
                chosen = m
                break
            }
        }
        guard let mat = chosen,
              let pbr = mat["pbrMetallicRoughness"] as? [String: Any],
              let bct = pbr["baseColorTexture"] as? [String: Any] else { return nil }
        let matName = (mat["name"] as? String) ?? "material"
        if let ext = bct["extensions"] as? [String: Any], !ext.isEmpty {
            throw AssetError.unsupported("material '\(matName)' baseColorTexture uses an unsupported extension (\(ext.keys.sorted().joined(separator: ", ")))")
        }
        guard let ti = asInt(bct["index"]), ti >= 0, ti < textures.count else {
            throw AssetError.format("material '\(matName)' baseColorTexture index \(bct["index"] ?? "nothing") out of range (file has \(textures.count) textures)")
        }
        let tex = textures[ti]
        if let ext = tex["extensions"] as? [String: Any], let basis = ext["KHR_texture_basisu"] {
            _ = basis
            throw AssetError.unsupported("material '\(matName)' uses a KTX2 compressed texture (KHR_texture_basisu), which is not supported")
        }
        guard let si = asInt(tex["source"]), si >= 0, si < images.count else {
            throw AssetError.missing("material '\(matName)' baseColorTexture has no valid image source")
        }
        let data = try imageData(si, what: "baseColor texture for material '\(matName)'")
        let name = (images[si]["name"] as? String) ?? "image \(si)"
        return (try decodeImage(data, name: name, isSRGB: true), si)
    }

    /// One colour from a glTF linear RGB(A) value (three or four numbers), converted to the sRGB-encoded 0...1
    /// the engine's palette and textures use. Malformed values throw.
    private func linearColour(_ value: Any, what: String) throws -> V3 {
        guard let arr = value as? [Any], arr.count == 3 || arr.count == 4 else {
            throw AssetError.format("\(what) is not three or four numbers")
        }
        var c: [Float] = [0, 0, 0]
        var seen = 0
        for item in arr {
            guard let d = asDouble(item), d.isFinite else {
                throw AssetError.format("\(what) contains a value that is not a finite number")
            }
            let f = Float(d)
            guard f.isFinite else { throw AssetError.format("\(what) is out of range for Float") }
            if seen < 3 { c[seen] = srgbFromLinear(f) }
            seen += 1
        }
        return V3(c[0], c[1], c[2])
    }

    /// Colour variants and thread colours from the materials' extras: `galley.variant` (the default name),
    /// `galley.variants` = `{name: {baseColor: imageIndex}}` and a thread material's
    /// `galley.variants.<name>.color`. A material's explicit `baseColorFactor` is its flat thread colour where no
    /// variant overrides it. `baseTexture` and `baseImage` are the already decoded default base colour; the default
    /// variant's own base texture replaces it when it gives one. Variants come in knob order: default first, then
    /// the rest sorted by name.
    func colourVariants(baseTexture: ModelTexture?, baseImage: Int?) throws
        -> (baseColor: ModelTexture?, threadColors: [Int: V3], variants: [ModelColourVariant], defaultName: String?) {
        var defaultName: String? = nil
        var variantNames = Set<String>()
        var baseImageByVariant: [String: Int] = [:]
        var variantThreads: [String: [Int: V3]] = [:]
        var defaultThreads: [Int: V3] = [:]
        for (mi, mat) in materials.enumerated() {
            let matName = (mat["name"] as? String) ?? "material \(mi)"
            if let pbr = mat["pbrMetallicRoughness"] as? [String: Any],
               let raw = pbr["baseColorFactor"], !(raw is NSNull) {
                defaultThreads[mi] = try linearColour(raw, what: "material '\(matName)' baseColorFactor")
            }
            guard let extras = mat["extras"] as? [String: Any] else { continue }
            let galley = (extras["galley"] as? [String: Any]) ?? extras
            if let dv = galley["variant"], !(dv is NSNull) {
                guard let s = dv as? String else {
                    throw AssetError.format("material '\(matName)' extras galley.variant is not a string")
                }
                if !s.isEmpty && defaultName == nil { defaultName = s }
            }
            guard let vAny = galley["variants"], !(vAny is NSNull) else { continue }
            guard let dict = vAny as? [String: Any] else {
                throw AssetError.format("material '\(matName)' extras galley.variants is not an object")
            }
            for name in dict.keys.sorted() where !name.isEmpty {
                guard let entry = dict[name] as? [String: Any] else {
                    throw AssetError.format("material '\(matName)' variant '\(name)' is not an object")
                }
                variantNames.insert(name)
                if let bcVal = entry["baseColor"], !(bcVal is NSNull) {
                    guard let img = asInt(bcVal), img >= 0, img < images.count else {
                        throw AssetError.format("material '\(matName)' variant '\(name)' baseColor image \(bcVal) out of range (file has \(images.count) images)")
                    }
                    baseImageByVariant[name] = img
                }
                if let colVal = entry["color"], !(colVal is NSNull) {
                    let c = try linearColour(colVal, what: "material '\(matName)' variant '\(name)' color")
                    var byMat = variantThreads[name] ?? [:]
                    byMat[mi] = c
                    variantThreads[name] = byMat
                }
            }
        }
        var names = variantNames.sorted()
        var resolvedDefault: String? = nil
        if names.isEmpty {
            resolvedDefault = nil
        } else if let d = defaultName, names.contains(d) {
            names.removeAll { $0 == d }
            names.insert(d, at: 0)
            resolvedDefault = d
        } else {
            resolvedDefault = names.first
        }
        var cache: [Int: ModelTexture] = [:]
        if let bi = baseImage, let bt = baseTexture { cache[bi] = bt }
        var variants: [ModelColourVariant] = []
        for name in names {
            var tex: ModelTexture? = nil
            if let img = baseImageByVariant[name] {
                if let hit = cache[img] {
                    tex = hit
                } else {
                    let data = try imageData(img, what: "colour variant '\(name)' baseColor texture")
                    let imgName = (images[img]["name"] as? String) ?? "image \(img)"
                    let decoded = try decodeImage(data, name: imgName, isSRGB: true)
                    cache[img] = decoded
                    tex = decoded
                }
            }
            var tc = defaultThreads
            for (m, c) in variantThreads[name] ?? [:] { tc[m] = c }
            variants.append(ModelColourVariant(name: name, baseColor: tex, threadColors: tc))
        }
        var finalBase = baseTexture
        if let d = resolvedDefault, let v = variants.first(where: { $0.name == d }), let bc = v.baseColor {
            finalBase = bc
        }
        return (finalBase, defaultThreads, variants, resolvedDefault)
    }

    func maskTexture(key: String) throws -> ModelTexture? {
        let wanted = [key + "_mask", key + "_mask.png"]
        var imageIndex: Int? = nil
        for (i, img) in images.enumerated() {
            if let n = img["name"] as? String, wanted.contains(n) { imageIndex = i; break }
        }
        // A material extra can name the mask image, its index or a texture.
        if imageIndex == nil {
            for mat in materials {
                guard let extras = mat["extras"] as? [String: Any] else { continue }
                let galley = (extras["galley"] as? [String: Any]) ?? extras
                guard let maskVal = galley["mask"], !(maskVal is NSNull) else { continue }
                if let s = maskVal as? String {
                    if let i = images.firstIndex(where: {
                        let n = ($0["name"] as? String) ?? ""
                        return n == s || n == s + ".png" || n == s.replacingOccurrences(of: ".png", with: "")
                    }) {
                        imageIndex = i
                    }
                } else if let d = maskVal as? [String: Any] {
                    if let i = asInt(d["image"]), i >= 0, i < images.count {
                        imageIndex = i
                    } else if let ti = asInt(d["index"]), ti >= 0, ti < textures.count {
                        if let si = asInt(textures[ti]["source"]), si >= 0, si < images.count { imageIndex = si }
                    } else if let s = d["name"] as? String,
                              let i = images.firstIndex(where: { ($0["name"] as? String) == s }) {
                        imageIndex = i
                    }
                } else if let i = asInt(maskVal), i >= 0, i < images.count {
                    imageIndex = i
                }
                if imageIndex != nil { break }
            }
        }
        if let i = imageIndex {
            let data = try imageData(i, what: "mask texture")
            let name = (images[i]["name"] as? String) ?? "mask"
            return try decodeImage(data, name: name, isSRGB: false)
        }
        // Sibling file next to the .glb: <key>_mask.png
        let sibling = url.deletingLastPathComponent().appendingPathComponent(key + "_mask.png")
        if FileManager.default.fileExists(atPath: sibling.path) {
            let data: Data
            do {
                data = try Data(contentsOf: sibling)
            } catch {
                throw AssetError.file("cannot read mask texture '\(sibling.lastPathComponent)': \(error.localizedDescription)")
            }
            return try decodeImage(data, name: sibling.lastPathComponent, isSRGB: false)
        }
        return nil
    }

    // MARK: landmarks

    func landmark(node ni: Int, name: String, tree: NodeTree) throws -> LayoutLandmark {
        let tokens = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let kindName = tokens.count > 1 ? tokens[1] : ""
        var kind: Landmark.Kind
        var index = 0
        switch kindName {
        case "start":
            let realmName = tokens.count > 2 ? tokens[2] : ""
            let realm: Realm
            switch realmName {
            case "ground": realm = .ground
            case "trees": realm = .trees
            case "air": realm = .air
            default:
                throw AssetError.format("landmark '\(name)' has unknown realm '\(realmName)'")
            }
            kind = .start(realm)
        case "water":
            kind = .water
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        case "trunk":
            kind = .trunk
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        case "perch":
            kind = .perch
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        case "dig":
            kind = .dig
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        case "cache":
            kind = .cache
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        case "scratch":
            kind = .scratch
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        case "lookout":
            kind = .lookout
            if tokens.count > 2 { index = Int(tokens[2]) ?? 0 }
        default:
            throw AssetError.format("landmark '\(name)' has unknown kind '\(kindName)'")
        }
        let world = tree.world[ni]
        let at = V3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
        let sx = simd_length(SIMD3<Float>(world.columns.0.x, world.columns.0.y, world.columns.0.z))
        let sy = simd_length(SIMD3<Float>(world.columns.1.x, world.columns.1.y, world.columns.1.z))
        let sz = simd_length(SIMD3<Float>(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        let halfExtent = V3(sx.isFinite ? sx : 0, sy.isFinite ? sy : 0, sz.isFinite ? sz : 0)
        var b: V3? = nil
        if kind == .trunk || kind == .perch {
            if let child = findDescendant(named: "b", from: ni, children: tree.children) {
                let w = tree.world[child]
                b = V3(w.columns.3.x, w.columns.3.y, w.columns.3.z)
            }
        }
        // extras.galley.radius gives the radius in metres of a trunk or a perch; anything that is not a positive
        // number is taken as absent.
        var radius: Float? = nil
        if let extras = nodes[ni]["extras"] as? [String: Any],
           let galley = extras["galley"] as? [String: Any],
           let rd = asDouble(galley["radius"]), rd.isFinite, rd > 0 {
            let r = Float(rd)
            if r.isFinite { radius = r }
        }
        return LayoutLandmark(kind: kind, index: index, at: at, b: b, halfExtent: halfExtent, radius: radius)
    }

    private func findDescendant(named target: String, from root: Int, children: [[Int]]) -> Int? {
        var queue = Array(children[root].reversed())
        var visited = 0
        while let i = queue.popLast() {
            visited += 1
            if visited > 100_000 { return nil }
            if nodeName(i) == target { return i }
            for c in children[i].reversed() { queue.append(c) }
        }
        return nil
    }
}
