// Galley V2: a place built from a Blender-authored glTF layout. The contract for the file is docs/ASSETS.md.
// A scene subclasses ModelPlace and overrides any default it wants to tune (light, backdrop, colours, ramps, resolve).
import Foundation
#if canImport(simd)
import simd
#endif

/// The height of a terrain mesh, sampled once into a regular grid by casting a ray straight down at every node.
struct PlaceHeights {
    let xMin: Float
    let xMax: Float
    let zMin: Float
    let zMax: Float
    let x0: Float
    let z0: Float
    let dx: Float
    let dz: Float
    let nx: Int
    let nz: Int
    let table: [Float]

    /// The finest step of the grid, used as the step of depth the ground is drawn in.
    var step: Float { max(dx, dz) }

    /// Samples `mesh` into the height grid. Nil when the mesh has no usable triangle.
    init?(mesh: ModelMesh?) {
        guard let mesh = mesh else { return nil }
        let pos = mesh.positions
        let idx = mesh.indices
        guard pos.count >= 3, idx.count >= 3, !mesh.isLines else { return nil }

        var lo = V3(repeating: .greatestFiniteMagnitude)
        var hi = V3(repeating: -.greatestFiniteMagnitude)
        var any = false
        for p in pos where p.x.isFinite && p.z.isFinite {
            any = true
            lo.x = min(lo.x, p.x); lo.z = min(lo.z, p.z)
            hi.x = max(hi.x, p.x); hi.z = max(hi.z, p.z)
        }
        guard any, hi.x > lo.x + 1e-5, hi.z > lo.z + 1e-5 else { return nil }
        xMin = lo.x; xMax = hi.x; zMin = lo.z; zMax = hi.z

        let spanX = hi.x - lo.x, spanZ = hi.z - lo.z
        let span = max(spanX, spanZ)
        let want = max(span / 192, 0.04)
        let nX = min(max(Int((spanX / want).rounded(.up)) + 1, 2), 257)
        let nZ = min(max(Int((spanZ / want).rounded(.up)) + 1, 2), 257)
        nx = nX; nz = nZ
        x0 = lo.x; z0 = lo.z
        dx = spanX / Float(nX - 1)
        dz = spanZ / Float(nZ - 1)

        let none: Float = -.greatestFiniteMagnitude
        var h = [Float](repeating: none, count: nX * nZ)
        var t = 0
        while t + 2 < idx.count {
            let ia = Int(idx[t]), ib = Int(idx[t + 1]), ic = Int(idx[t + 2])
            t += 3
            guard ia >= 0, ib >= 0, ic >= 0, ia < pos.count, ib < pos.count, ic < pos.count else { continue }
            let a = pos[ia], b = pos[ib], c = pos[ic]
            guard a.x.isFinite, a.y.isFinite, a.z.isFinite,
                  b.x.isFinite, b.y.isFinite, b.z.isFinite,
                  c.x.isFinite, c.y.isFinite, c.z.isFinite else { continue }
            let area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
            guard abs(area) > 1e-9, area.isFinite else { continue }
            let inv = 1 / area
            let mnx = min(a.x, b.x, c.x), mxx = max(a.x, b.x, c.x)
            let mnz = min(a.z, b.z, c.z), mxz = max(a.z, b.z, c.z)
            let i0 = max(0, Int(((mnx - x0) / dx).rounded(.down)))
            let i1 = min(nX - 1, Int(((mxx - x0) / dx).rounded(.up)))
            let j0 = max(0, Int(((mnz - z0) / dz).rounded(.down)))
            let j1 = min(nZ - 1, Int(((mxz - z0) / dz).rounded(.up)))
            guard i0 <= i1, j0 <= j1 else { continue }
            let eps: Float = -1e-4
            for j in j0...j1 {
                let z = z0 + Float(j) * dz
                let row = j * nX
                for i in i0...i1 {
                    let x = x0 + Float(i) * dx
                    let w0 = ((b.x - x) * (c.z - z) - (c.x - x) * (b.z - z)) * inv
                    let w1 = ((c.x - x) * (a.z - z) - (a.x - x) * (c.z - z)) * inv
                    let w2 = 1 - w0 - w1
                    if w0 < eps || w1 < eps || w2 < eps { continue }
                    let y = w0 * a.y + w1 * b.y + w2 * c.y
                    if y.isFinite && y > h[row + i] { h[row + i] = y }
                }
            }
        }

        var anyHeight = false
        for v in h where v > none { anyHeight = true; break }
        guard anyHeight else { return nil }

        // Fill any hole outside the mesh hull from its neighbours, so the ground function is finite everywhere.
        var filled = h
        for _ in 0..<48 {
            var changed = false
            for j in 0..<nZ {
                for i in 0..<nX {
                    let k = j * nX + i
                    if h[k] > none { continue }
                    var sum: Float = 0, n = 0
                    if i > 0 && h[k - 1] > none { sum += h[k - 1]; n += 1 }
                    if i + 1 < nX && h[k + 1] > none { sum += h[k + 1]; n += 1 }
                    if j > 0 && h[k - nX] > none { sum += h[k - nX]; n += 1 }
                    if j + 1 < nZ && h[k + nX] > none { sum += h[k + nX]; n += 1 }
                    if n > 0 {
                        filled[k] = sum / Float(n)
                        changed = true
                    }
                }
            }
            h = filled
            if !changed { break }
        }
        for k in 0..<h.count where !(h[k] > none) { filled[k] = 0 }
        table = filled
    }

    /// The height of the field at a place, read off the grid between its samples. Never a number that is not one.
    @inline(__always) func height(_ x: Float, _ z: Float) -> Float {
        guard x.isFinite, z.isFinite, nx >= 2, nz >= 2 else { return 0 }
        let fx = clampf((x - x0) / dx, 0, Float(nx - 1))
        let fz = clampf((z - z0) / dz, 0, Float(nz - 1))
        let i = min(Int(fx), nx - 2)
        let j = min(Int(fz), nz - 2)
        let u = fx - Float(i), v = fz - Float(j)
        let k = j * nx + i
        let a = lerp(table[k], table[k + 1], u)
        let b = lerp(table[k + nx], table[k + nx + 1], u)
        let out = lerp(a, b, v)
        return out.isFinite ? out : 0
    }

    /// How steeply the ground rises to the right and towards the eye.
    func slope(_ x: Float, _ z: Float) -> (x: Float, z: Float) {
        let d = max(dx, 1e-3), e = max(dz, 1e-3)
        return ((height(x + d, z) - height(x - d, z)) / (2 * d),
                (height(x, z + e) - height(x, z - e)) / (2 * e))
    }
}

/// A habitat built from a place layout: the terrain and scenery meshes drawn as triangles and threads, the camera
/// from `camera.hero`, the light from `sun` and the clock, a room sampled from the terrain. A scene subclasses it
/// and overrides whichever default it wants to tune.
open class ModelPlace: Habitat, SceneryCaching {
    /// The default place; a subclass names its own.
    open class var place: Place {
        Place(key: "model", title: "Model place", about: "A place built from a glTF layout.", listed: false)
    }

    /// The layout's file name. By default `<key>.glb`, looked for first in `assets/export/places/` and then in
    /// `Tests/Fixtures/`; a place whose test fixture has another name overrides this.
    open class var layoutFile: String { place.key + ".glb" }

    public let grid: Grid
    public let seed: UInt64
    /// the parsed layout read at start-up (or the built-in placeholder when the file is missing)
    public let layout: PlaceLayout
    let heights: PlaceHeights?
    /// the eye of the first frame, before sway and flight
    public let eye: V3
    /// the direction towards the sun at midday, from the layout's `sun`
    public let noonSun: V3
    public var cam = Camera()
    public var firstEye = Camera()
    public var flight = Flight()
    public private(set) var clock = Clock()

    /// How near to the eye a walker may come, in metres. The room's near edge is built so that a body on the ground
    /// stays at least this far from the eye. A negative or non-number value is taken as the default 2.5.
    open var nearestWalk: Float { 2.5 }

    /// Override to give the room its own depth range (z). Nil, the default, builds it from the eye, the terrain
    /// bounds and `nearestWalk`. A range whose bounds are not numbers is ignored.
    open var roomDepth: ClosedRange<Float>? { nil }

    /// Where the animals may be. Built the first time it is read, after init, from `nearestWalk`, `roomDepth`, the
    /// camera and the layout's landmarks, so a subclass can set its own values in its init.
    public lazy var room: Room = {
        let range = self.depthRange()
        let converted = ModelPlace.convertedLandmarks(self.layout.landmarks, groundY: self.roomGround,
                                                      field: self.heights, eyeZ: self.eye.z,
                                                      forwardZ: self.roomForwardZ, range: range,
                                                      halfWidthAt: self.roomHalfWidth, ceilingAt: self.roomCeiling)
        var room = Room(depth: range, eye: self.eye,
                        ground: self.roomGround,
                        halfWidthAt: self.roomHalfWidth,
                        ceilingAt: self.roomCeiling,
                        landmarks: converted.marks,
                        lookoutHero: converted.hero)
        // a picture taller than it is wide cannot hold a big animal from nose to tail: nothing is said of it then, and
        // the animals go about as if there were none
        guard self.grid.aspect >= 1 else { return room }
        var still = self.firstEye
        still.pos = self.eye
        let whole = SIMD2(Float(self.grid.cols), Float(self.grid.rows))
        room.view = { p in
            let q = still.project(p)
            return q.z > 0.05 ? SIMD2(q.x, q.y) / whole : SIMD2(-1, -1)
        }
        // the trunks, roots and rocks as that eye sees them, a map of depths drawn when it is first asked for
        var map: CellBuffer?
        let owner = self.owner
        owner.place = self
        room.hides = { p in
            let q = still.project(p)
            guard q.z > 0.05, q.x >= 0, q.y >= 0, q.x < whole.x, q.y < whole.y else { return false }
            if map == nil, let self = owner.place {
                let empty = CellBuffer(depths: self.grid.cols, rows: self.grid.rows)
                let flown = self.cam
                self.cam = still
                self.drawStatic(empty)
                self.cam = flown
                map = empty
            }
            guard let seen = map else { return false }
            return seen.depth[Int(q.y) * seen.cols + Int(q.x)] < q.z - 0.1
        }
        return room
    }()

    /// The place, for the closures of its `room`, which may outlive it. Not a `weak` reference: one of those moves the
    /// reference counts of the whole place out of line, and the renderer, which counts at every cell, was 1 ms a frame
    /// slower for it.
    private final class Owner { unowned var place: ModelPlace? }
    private let owner = Owner()
    deinit { owner.place = nil }

    /// how far up the flight may take the eye without it going into the ground in front
    private let sink: Float
    /// tan of half the vertical field of view
    private let fovTan: Float
    /// picture width / height
    private let picAspect: Float
    /// what the room needs after init: where the eye looks, the terrain's z bounds, and the ground, width and
    /// ceiling functions at each depth
    private let roomForwardZ: Float
    private let roomBoundsZMin: Float
    private let roomBoundsZMax: Float
    private let roomGround: (Float, Float) -> Float
    private let roomHalfWidth: (Float) -> Float
    private let roomCeiling: (Float) -> Float
    /// the object ids whose cells were drawn from loose edges (threads, not triangles)
    private var lineOids: Set<UInt16> = []
    /// the variant of each scenery mesh, in the order of `layout.scenery`; "" where the mesh has none
    public let sceneryVariants: [String]
    /// the main hero's close spot, `lm.lookout.0`, also given to creatures as `room.lookoutHero`
    public var lookoutHero: Landmark? { room.lookoutHero }
    /// the object id of the terrain mesh; scenery starts after it
    public static let terrainOid: UInt16 = 1
    public static let sceneryOidBase = 10

    open var kind: SceneKind { .test }
    open var glowStrength: Float { 0.34 }

    // MARK: finding and loading the layout

    /// The repository root (from `AssetPaths`). Only command-line tools and checks rely on it.
    public static var repoRoot: URL { AssetPaths.repoRoot }

    /// The layout file for `key` (or the given file name): `assets/export/places/<file>`, else
    /// `Tests/Fixtures/<file>`, under the bundle's Resources first and the repository last (`AssetPaths.roots`).
    /// Nil when neither exists.
    public static func assetURL(key: String, file: String? = nil) -> URL? {
        let name = file ?? (key + ".glb")
        return AssetPaths.find(["assets/export/places/\(name)", "Tests/Fixtures/\(name)"])
    }

    /// Reads the layout, or the placeholder layout when the file is missing or cannot be read. Open so a place
    /// whose layout is not a file can bring its own.
    open class func loadLayout(key: String, file: String? = nil) -> PlaceLayout {
        if let url = assetURL(key: key, file: file), let parsed = try? AssetLoader.place(url) {
            return parsed
        }
        return placeholderLayout(key: key)
    }

    /// The fallback when no layout file can be read: a gentle 20 x 20 m ground, the test framing, a trunk, a perch
    /// and a pool, so the place still has a room for every realm and draws.
    public static func placeholderLayout(key: String) -> PlaceLayout {
        let n = 10
        let size: Float = 20
        var pos: [V3] = []
        var nrm: [V3] = []
        var idx: [UInt32] = []
        pos.reserveCapacity((n + 1) * (n + 1))
        for j in 0...n {
            for i in 0...n {
                let x = -size / 2 + size * Float(i) / Float(n)
                let z = -size / 2 + size * Float(j) / Float(n)
                pos.append(V3(x, 0, z))
                nrm.append(V3(0, 1, 0))
            }
        }
        for j in 0..<n {
            for i in 0..<n {
                let a = UInt32(j * (n + 1) + i), b = a + 1
                let c = a + UInt32(n + 1), d = c + 1
                idx.append(contentsOf: [a, b, c, b, d, c])
            }
        }
        let terrain = ModelMesh(name: "terrain", positions: pos, normals: nrm, indices: idx, material: 0)
        let rotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let camera: (position: V3, rotation: simd_quatf, yfov: Float) = (V3(0, 1.2, 8), rotation, 0.69395518)
        let sun = norm(V3(-0.42, 0.78, 0.35))
        let marks: [LayoutLandmark] = [
            LayoutLandmark(kind: .start(.ground), at: V3(0, 0, 0)),
            LayoutLandmark(kind: .trunk, index: 1, at: V3(2.5, 0, -1.5), b: V3(2.5, 2.0, -1.5), halfExtent: V3(0.12, 0.12, 0.12)),
            LayoutLandmark(kind: .perch, index: 1, at: V3(-1, 1.8, -1), b: V3(0, 2.1, -1.2), halfExtent: V3(0.04, 0.04, 0.04)),
            LayoutLandmark(kind: .water, index: 0, at: V3(-3.2, 0, -2), halfExtent: V3(1.5, 1, 1)),
        ]
        return PlaceLayout(key: key, terrain: terrain, scenery: [], landmarks: marks, camera: camera, sun: sun)
    }

    // MARK: start-up

    public required init(grid: Grid, seed: UInt64) {
        self.grid = grid
        self.seed = seed
        let layout = Self.loadLayout(key: Self.place.key, file: Self.layoutFile)
        self.layout = layout

        let field = PlaceHeights(mesh: layout.terrain)
        self.heights = field
        let groundY: (Float, Float) -> Float = { x, z in field?.height(x, z) ?? 0 }

        // The hero camera: position and orientation from camera.hero. The engine camera looks along its own `fwd`;
        // glTF's is local -Z, with +X right and +Y up.
        let camSpec = layout.camera
        let rotation = camSpec?.rotation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        var pos = camSpec?.position ?? V3(0, 1.2, 8)
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) { pos = V3(0, 1.2, 8) }
        var yfov = camSpec?.yfov ?? 0.69395518
        if !(yfov.isFinite && yfov > 0.02 && yfov < 3.0) { yfov = 0.69395518 }
        let tanHalf = tan(yfov * 0.5)
        let tanV = tanHalf.isFinite && tanHalf > 0.001 ? tanHalf : 0.361
        fovTan = tanV
        picAspect = grid.aspect

        var c = Camera()
        c.aspect = grid.cellAspect
        c.pos = pos
        c.right = norm(simd_act(rotation, V3(1, 0, 0)), V3(1, 0, 0))
        c.up = norm(simd_act(rotation, V3(0, 1, 0)), V3(0, 1, 0))
        c.fwd = norm(simd_act(rotation, V3(0, 0, -1)), V3(0, 0, -1))
        // The framing rule: the world height the picture shows at distance 1 is 2 tan(yfov/2), so a finer grid
        // (more rows) gets a focal in proportion and the same world fills the same share of the picture.
        c.frame(rows: grid.rows, height: 2 * tanV, at: 1)
        c.cx = Float(grid.cols) / 2
        c.cy = Float(grid.rows) / 2
        c.hazeFrom = 6
        self.cam = c
        self.eye = c.pos

        let fallbackSun = norm(V3(-0.42, 0.78, 0.35))
        self.noonSun = norm(layout.sun ?? fallbackSun, fallbackSun)

        // Depth range and half widths from the hero camera's frustum at each depth. The room itself is built lazily,
        // after init, so a subclass can tune `nearestWalk` or `roomDepth` first.
        let forwardZ: Float = c.fwd.z < -0.05 ? c.fwd.z : -1
        let boundsZMin = field?.zMin ?? -10, boundsZMax = field?.zMax ?? 10
        let tanH = tanV * picAspect
        let topRay = c.fwd + c.up * tanV
        let topZ: Float = topRay.z < -0.01 ? topRay.z : -1

        let halfWidthAt: (Float) -> Float = { z in
            let d = (z - c.pos.z) / forwardZ
            return max(d, 0) * tanH
        }
        let ceilingAt: (Float) -> Float = { z in
            let y = c.pos.y + topRay.y * ((z - c.pos.z) / topZ)
            return y.isFinite ? y : c.pos.y
        }
        self.roomForwardZ = forwardZ
        self.roomBoundsZMin = boundsZMin
        self.roomBoundsZMax = boundsZMax
        self.roomGround = groundY
        self.roomHalfWidth = halfWidthAt
        self.roomCeiling = ceilingAt

        // how far the flight may take the eye down without it going into the ground in front
        var ahead = -Float.greatestFiniteMagnitude
        let towardEye = -forwardZ // positive when the eye looks towards lower z
        if towardEye > 0 {
            var z = c.pos.z - towardEye * 3.2
            let last = c.pos.z - towardEye * 0.6
            var guardN = 0
            while z <= last && guardN < 64 {
                let half = min(halfWidthAt(z), 4)
                var x = -half
                while x <= half {
                    ahead = max(ahead, groundY(x, z))
                    x += 0.15
                }
                z += 0.12
                guardN += 1
            }
        }
        self.sink = ahead.isFinite ? clampf(c.pos.y - 0.03 - ahead - 0.06, 0, 0.1) : 0

        self.sceneryVariants = layout.scenery.map { $0.variant }
        var lines = Set<UInt16>()
        if let t = layout.terrain, t.isLines { lines.insert(ModelPlace.terrainOid) }
        for (k, entry) in layout.scenery.enumerated() where entry.mesh.isLines {
            lines.insert(UInt16(truncatingIfNeeded: ModelPlace.sceneryOidBase + k))
        }
        self.lineOids = lines

        look(0)
        firstEye = cam
    }

    /// The depth range of the room: the subclass's `roomDepth` when it gives one that is finite and ordered, else the
    /// terrain bounds trimmed to the camera's view, with its near edge `nearestWalk` metres from the eye.
    private func depthRange() -> ClosedRange<Float> {
        if let custom = roomDepth, custom.lowerBound.isFinite, custom.upperBound.isFinite,
           custom.lowerBound <= custom.upperBound {
            return custom
        }
        let rawNear = nearestWalk
        let nearWalk = rawNear.isFinite ? max(rawNear, 0) : 2.5
        let zNearRaw = eye.z + roomForwardZ * nearWalk
        let zNear = min(zNearRaw, roomBoundsZMax)
        let zFarRaw = max(roomBoundsZMin, eye.z + roomForwardZ * 60)
        let zFar = min(zFarRaw, zNear - 0.5)
        return min(zFar, zNear)...max(zFar, zNear)
    }

    // MARK: landmarks

    private static func convertedLandmarks(_ layout: [LayoutLandmark], groundY: @escaping (Float, Float) -> Float,
                                           field: PlaceHeights?, eyeZ: Float, forwardZ: Float,
                                           range: ClosedRange<Float>,
                                           halfWidthAt: (Float) -> Float,
                                           ceilingAt: (Float) -> Float) -> (marks: [Landmark], hero: Landmark?) {
        var marks: [Landmark] = []
        var hero: Landmark? = nil
        marks.reserveCapacity(layout.count + 3)
        let ok = { (v: V3) -> Bool in v.x.isFinite && v.y.isFinite && v.z.isFinite }
        for lm in layout {
            switch lm.kind {
            case .start(let realm):
                let at = ok(lm.at) ? lm.at : .zero
                marks.append(Landmark(.start(realm), at: at))
            case .water:
                let hx = lm.halfExtent.x.isFinite && abs(lm.halfExtent.x) > 1e-4 ? abs(lm.halfExtent.x) : 1
                let hz = lm.halfExtent.z.isFinite && abs(lm.halfExtent.z) > 1e-4 ? abs(lm.halfExtent.z) : 1
                marks.append(Landmark(.water, at: ok(lm.at) ? lm.at : .zero, across: SIMD2(hx, hz)))
            case .trunk, .perch:
                let a = ok(lm.at) ? lm.at : .zero
                let defaultB = a + V3(0, lm.kind == .trunk ? 2.5 : 0.3, 0)
                let b = lm.b.flatMap { ok($0) ? $0 : nil } ?? defaultB
                let segLen = simd_distance(a, b)
                guard segLen > 1e-3, segLen.isFinite else { continue }
                let fallbackR: Float = lm.kind == .trunk ? 0.12 : 0.04
                let scaled = lm.halfExtent.x
                // extras.galley.radius gives the radius in metres; the empty's scale is the older fallback
                let fromExtras = lm.radius ?? .nan
                let r: Float
                if fromExtras.isFinite && fromExtras > 0.004 && fromExtras < 2.0 {
                    r = fromExtras
                } else if scaled.isFinite && scaled > 0.004 && scaled < 0.6 {
                    r = scaled
                } else {
                    r = fallbackR
                }
                marks.append(Landmark(lm.kind, at: (a + b) / 2, across: SIMD2(r, r),
                                      high: lm.kind == .trunk ? segLen : 0, a: a, b: b, radius: r))
            case .dig, .cache, .scratch, .lookout:
                let ex = lm.halfExtent.x.isFinite && lm.halfExtent.x > 0 ? min(lm.halfExtent.x, 4) : 0.5
                let ez = lm.halfExtent.z.isFinite && lm.halfExtent.z > 0 ? min(lm.halfExtent.z, 4) : 0.5
                let hy = lm.halfExtent.y.isFinite && lm.halfExtent.y > 0 ? min(lm.halfExtent.y, 10) : 0
                // lm.scratch's scale is radius, half height, radius: high is the full height it stands
                let h = lm.kind == .scratch ? hy * 2 : hy
                let at = ok(lm.at) ? lm.at : .zero
                let mark = Landmark(lm.kind, at: at, across: SIMD2(ex, ez), high: h)
                marks.append(mark)
                if lm.kind == .lookout && lm.index == 0 { hero = mark }
            }
        }
        // A place must give every realm a place to start. Where the layout has none, stand in for it sensibly.
        let hasStart: (Realm) -> Bool = { realm in
            marks.contains { lm in
                if case .start(let r) = lm.kind { return r == realm }
                return false
            }
        }
        let midZ = clampf(eyeZ + forwardZ * 3.0, range.lowerBound + 0.5, max(range.upperBound - 0.5, range.lowerBound + 0.5))
        let groundStart: V3
        if let s = marks.first(where: { if case .start(.ground) = $0.kind { return true }; return false }) {
            groundStart = s.at
        } else {
            groundStart = V3(0, groundY(0, midZ), midZ)
            marks.append(Landmark(.start(.ground), at: groundStart))
        }
        if !hasStart(.trees) {
            let at: V3
            if let p = marks.first(where: { $0.kind == .perch }) {
                at = p.at
            } else if let t = marks.first(where: { $0.kind == .trunk }) {
                at = t.a + (t.b - t.a) * 0.65
            } else {
                let lo = groundStart.y + 0.8
                let hi = max(ceilingAt(groundStart.z) - 0.2, lo)
                at = V3(groundStart.x, min(max(lo, groundStart.y + 0.8), hi), groundStart.z)
            }
            marks.append(Landmark(.start(.trees), at: at))
        }
        if !hasStart(.air) {
            let z = midZ
            let lo = groundY(0, z) + 0.5
            let hi = max(ceilingAt(z) - 0.2, lo)
            let y = min(max(lo + 0.6, lo), hi)
            marks.append(Landmark(.start(.air), at: V3(0, y, z)))
        }
        return (marks, hero)
    }

    // MARK: the day: light, backdrop

    open func setClock(_ clock: Clock) { self.clock = clock }

    /// A unit vector towards the sun (day) or the moon (night).
    public var light: V3 { light(for: clock) }

    /// The light at a clock: by default the layout's midday sun swings from east to west over the day, sinking
    /// towards the horizon at dawn and dusk, and gives way to a moon at night. At hour 12 it is the layout's sun.
    open func light(for clock: Clock) -> V3 {
        let noon = noonSun
        let rawHour = clock.hour.isFinite ? clock.hour : 12
        let h = rawHour - 24 * (rawHour / 24).rounded(.down)
        if abs(h - 12) < 1e-4 { return noon }
        let night = clamp01(clock.night)
        let moon = norm(V3(-noon.x * 0.9 + 0.15, max(abs(noon.y), 0.55), -noon.z * 0.9 - 0.1), V3(0.3, 0.8, 0.2))
        // swing the horizontal direction 15 degrees an hour either side of noon
        let angle = (h - 12) * (TAU / 24)
        let cs = cos(angle), sn = sin(angle)
        let swung = V3(noon.x * cs + noon.z * sn, 0, -noon.x * sn + noon.z * cs)
        let horiz = norm(swung, V3(-0.5, 0, 0.3))
        // elevation: highest at noon, low near dawn and dusk
        let u = clampf((h - 12) / 7, -1, 1)
        let lift = max(0, cos(u * (.pi / 2)))
        let y = clampf(abs(noon.y) * (0.2 + 0.8 * lift), 0.06, 0.995)
        let flat = (1 - y * y).squareRoot()
        let sunDir = V3(horiz.x * flat, y, horiz.z * flat)
        return norm(lerp(sunDir, moon, night), noon)
    }

    /// How bright the light is at the clock: 1 by day, dimmed for the moon at night. Colours multiply by it.
    open func daylight(for clock: Clock) -> Float {
        1 - 0.8 * clamp01(clock.night)
    }

    /// The sky gradient behind the cells: a dark blue by day, near black at night.
    open var backdrop: Backdrop {
        let n = clamp01(clock.night)
        let top = Ink(0x18212E).mix(Ink(0x05070D), n)
        let bottom = Ink(0x0A0C11).mix(Ink(0x020306), n)
        return Backdrop(top: top, bottom: bottom, vignette: 0.45)
    }

    open func step(dt: Float, t: Float) {}

    /// After every cell has its character: light that falls on whole surfaces and the sky behind the cells, per
    /// cell. The default leaves both as they are; a scene overrides it for its own finish pass (water reflections,
    /// for one). Open so a subclass's override is called through `Habitat`.
    open func finish(_ buf: CellBuffer, backdrop: inout [V3], t: Float) {}

    /// A slow sway of the eye plus the flight drift, kept above the ground, as the test place does.
    open func look(_ t: Float) {
        let tt = t.isFinite ? t : 0
        let swayX = 0.16 * sin(tt * 0.045)
        let swayY = 0.016 * sin(tt * 0.037)
        var p = eye + cam.right * swayX + cam.up * swayY
        let perUnit = cam.focal * cam.aspect / max(abs(eye.z), 0.1)
        let off = flight.offset(tt, perUnit: perUnit, down: sink, up: 0.22)
        p += cam.right * off.x + cam.up * off.y
        let floor = (heights?.height(p.x, p.z) ?? 0) + 0.12
        if !(p.y >= floor) { p.y = floor }
        cam.pos = p
    }

    // MARK: drawing

    /// Draws the terrain and every scenery mesh: triangles as surfaces, loose edges as threads, each with its Mat
    /// and its light from Shade. `Vtx.p` carries the world position so `resolve` can key grain and shadows to it.
    open func draw(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        drawStatic(buf)
        drawDynamic(buf, t: t, cast: cast)
    }

    /// The terrain and every scenery mesh, which do not depend on `t`: the part `SceneryCache` snapshots.
    open func drawStatic(_ buf: CellBuffer) {
        if let terrain = layout.terrain {
            drawMesh(buf, terrain, mat: Mat.ground, oid: ModelPlace.terrainOid)
        }
        for (k, entry) in layout.scenery.enumerated() {
            drawMesh(buf, entry.mesh, mat: entry.material,
                     oid: UInt16(truncatingIfNeeded: ModelPlace.sceneryOidBase + k),
                     noFog: entry.variant == "far")
        }
    }

    /// The animals, drawn into the picture with the place's camera.
    open func drawDynamic(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void) {
        cast(buf, cam)
    }

    /// One mesh: triangles as shaded surfaces, or loose edges as threads carrying their screen direction in `par`.
    /// With `noFog` the light is taken with the haze fully off, as a `far` skyline mesh needs.
    public func drawMesh(_ buf: CellBuffer, _ mesh: ModelMesh, mat: UInt8, oid: UInt16, noFog: Bool = false) {
        let pos = mesh.positions
        let idx = mesh.indices
        guard pos.count >= 3, idx.count >= 3 else { return }
        let normals = mesh.normals
        let lightDir = light
        let cam = self.cam
        var shadeCam = cam
        if noFog { shadeCam.hazeFrom = -1e9 }
        let colsF = Float(buf.cols), rowsF = Float(buf.rows)
        let pad: Float = 1
        @inline(__always) func finitePoint(_ p: V3) -> Bool {
            p.x.isFinite && p.y.isFinite && p.z.isFinite
        }

        if mesh.isLines {
            var k = 0
            while k + 1 < idx.count {
                let ia = Int(idx[k]), ib = Int(idx[k + 1])
                k += 2
                guard ia >= 0, ib >= 0, ia < pos.count, ib < pos.count else { continue }
                let pa = pos[ia], pb = pos[ib]
                guard finitePoint(pa), finitePoint(pb) else { continue }
                guard simd_dot(pa - cam.pos, cam.fwd) > 0.08, simd_dot(pb - cam.pos, cam.fwd) > 0.08 else { continue }
                let sa = cam.project(pa), sb = cam.project(pb)
                guard finitePoint(sa), finitePoint(sb) else { continue }
                if max(sa.x, sb.x) < -pad || min(sa.x, sb.x) > colsF + pad
                    || max(sa.y, sb.y) < -pad || min(sa.y, sb.y) > rowsF + pad { continue }
                let na = ia < normals.count ? norm(normals[ia], V3(0, 1, 0)) : V3(0, 1, 0)
                let nb = ib < normals.count ? norm(normals[ib], V3(0, 1, 0)) : V3(0, 1, 0)
                let la = Shade.lum(normal: na, at: pa, cam: shadeCam, light: lightDir)
                let lb = Shade.lum(normal: nb, at: pb, cam: shadeCam, light: lightDir)
                buf.thread(sa, sb, mat: mat, oid: oid, lumA: la, lumB: lb, par: V3(sb.x - sa.x, sb.y - sa.y, 0))
            }
            return
        }

        var t = 0
        while t + 2 < idx.count {
            let i0 = Int(idx[t]), i1 = Int(idx[t + 1]), i2 = Int(idx[t + 2])
            t += 3
            guard i0 >= 0, i1 >= 0, i2 >= 0, i0 < pos.count, i1 < pos.count, i2 < pos.count else { continue }
            let p0 = pos[i0], p1 = pos[i1], p2 = pos[i2]
            guard finitePoint(p0), finitePoint(p1), finitePoint(p2) else { continue }
            guard simd_dot(p0 - cam.pos, cam.fwd) > 0.08,
                  simd_dot(p1 - cam.pos, cam.fwd) > 0.08,
                  simd_dot(p2 - cam.pos, cam.fwd) > 0.08 else { continue }
            let s0 = cam.project(p0), s1 = cam.project(p1), s2 = cam.project(p2)
            guard finitePoint(s0), finitePoint(s1), finitePoint(s2) else { continue }
            if max(s0.x, s1.x, s2.x) < -pad || min(s0.x, s1.x, s2.x) > colsF + pad
                || max(s0.y, s1.y, s2.y) < -pad || min(s0.y, s1.y, s2.y) > rowsF + pad { continue }
            let faceN = norm(simd_cross(p1 - p0, p2 - p0), V3(0, 1, 0))
            let n0 = i0 < normals.count ? norm(normals[i0], faceN) : faceN
            let n1 = i1 < normals.count ? norm(normals[i1], faceN) : faceN
            let n2 = i2 < normals.count ? norm(normals[i2], faceN) : faceN
            let l0 = Shade.lum(normal: n0, at: p0, cam: shadeCam, light: lightDir)
            let l1 = Shade.lum(normal: n1, at: p1, cam: shadeCam, light: lightDir)
            let l2 = Shade.lum(normal: n2, at: p2, cam: shadeCam, light: lightDir)
            buf.tri(Vtx(s: s0, lum: l0, p: p0), Vtx(s: s1, lum: l1, p: p1), Vtx(s: s2, lum: l2, p: p2),
                    mat: mat, oid: oid)
        }
    }

    // MARK: the defaults an artist overrides

    /// The material's base colour (0...1 per channel).
    open func baseColor(for material: UInt8) -> V3 {
        switch material {
        case Mat.ground: return rgb(128, 118, 88)
        case Mat.rock: return rgb(152, 150, 144)
        case Mat.water: return rgb(86, 130, 164)
        case Mat.trunk: return rgb(138, 112, 88)
        case Mat.foliage: return rgb(96, 124, 78)
        case Mat.grass: return rgb(112, 136, 82)
        case Mat.prop: return rgb(150, 132, 104)
        default: return rgb(140, 140, 140)
        }
    }

    private static let rockRamp = Ramp(".:;+*#")
    private static let trunkRamp = Ramp("|:;+x#")
    private static let foliageRamp = Ramp(".,:;*#")
    private static let grassRamp = Ramp(".:;+")
    private static let propRamp = Ramp(".:;+=x#")
    private static let plainRamp = Ramp(".:;+*#")

    /// The short ramp of glyphs, light to heavy, for a solid material.
    open func ramp(for material: UInt8) -> Ramp {
        switch material {
        case Mat.rock: return ModelPlace.rockRamp
        case Mat.trunk: return ModelPlace.trunkRamp
        case Mat.foliage: return ModelPlace.foliageRamp
        case Mat.grass: return ModelPlace.grassRamp
        case Mat.prop: return ModelPlace.propRamp
        default: return ModelPlace.plainRamp
        }
    }

    /// The light below which a rim is drawn on a solid material (Shade.rim's `below`).
    open func rimBelow(for material: UInt8) -> Float { 0.5 }
    /// Round rims give `(` and `)`; straight ones `|`.
    open func rimRound(for material: UInt8) -> Bool { material != Mat.trunk && material != Mat.prop }
    /// The floor and gain of a fill colour: `base × (floor + k × lum)`.
    open var fillFloor: Float { 0.3 }
    open var fillK: Float { 0.7 }
    /// The same for a rim colour, darker than the fill.
    open var rimFloor: Float { 0.25 }
    open var rimK: Float { 0.5 }
    /// How bright the ground stays where a shadow falls on it: 0.25 in full shadow, 1 in full light.
    open var shadowed: Float { 0.25 }

    @inline(__always) open func shade(_ lit: ShadowMap, _ p: V3) -> Float {
        let s = clamp01(shadowed)
        let r = lit.reaches(p)
        if r >= 1 { return 1 }
        // a shadow that reaches a cell always darkens it: step down to 1/256, below the 8-bit output, so that a
        // very faint shadow cannot round a colour up or leave it unchanged
        let v = min(1, s + (1 - s) * r)
        return min((v * 256).rounded(.down) / 256, 255.0 / 256)
    }

    /// The step of depth the ground is drawn in, for `Camera.depth`.
    @inline(__always) open func groundStep(_ d: Float) -> Float {
        max(heights?.step ?? 0.25, d * 0.09)
    }

    private static let placeIds = Pen.Ids(0..<1)

    @inline(__always) private func clampedColor(_ v: V3) -> V3 {
        V3(clamp01(v.x), clamp01(v.y), clamp01(v.z))
    }

    // MARK: resolving cells

    /// The variant of the scenery mesh a cell was drawn from: the string between the material and the number in
    /// its mesh name (`trunk.aspen.3` gives `aspen`). "" for the terrain and for a mesh with no variant.
    @inline(__always) public func variant(ofOid oid: UInt16) -> String {
        let k = Int(oid) - ModelPlace.sceneryOidBase
        return k >= 0 && k < sceneryVariants.count ? sceneryVariants[k] : ""
    }

    open func resolve(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        if buf.mat[i] == Mat.empty {
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
        return resolve(variant: variant(ofOid: buf.oid[i]), buf, c, r, t: t, lit: lit)
    }

    /// Resolves one scenery cell, told the variant of the mesh it was drawn from. A subclass overrides this to draw
    /// a variant its own way (`trunk.aspen` white bark, `trunk.scar` a scar, ...). The variant `far` is distant
    /// skyline: the default draws it as a dim flat silhouette with an outline, untouched by fog.
    open func resolve(variant: String, _ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        let m = buf.mat[i]
        if m == Mat.empty {
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
        if variant == "far" {
            return resolveFar(buf, c, r, t: t, lit: lit)
        }
        if lineOids.contains(buf.oid[i]) {
            return resolveThread(buf, c, r, t: t, lit: lit)
        }
        switch m {
        case Mat.ground: return resolveGround(buf, c, r, t: t, lit: lit)
        case Mat.water: return resolveWater(buf, c, r, t: t, lit: lit)
        default: return resolveSurface(buf, c, r, t: t, lit: lit)
        }
    }

    /// How dim a `far` skyline silhouette is: the share of the material's base colour it keeps. Flat, and the same
    /// at every distance, because fog does not hide the far skyline.
    open var farDim: Float { 0.3 }

    /// A `far` skyline mesh: a dim flat silhouette, with an outline of rim glyphs and no fog or haze. Its light
    /// (and so the fog in it) is not read, so its cells are the same near or far.
    open func resolveFar(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        let m = buf.mat[i]
        let base = baseColor(for: m)
        let day = daylight(for: clock)
        let dim = clamp01(farDim) * day
        if lineOids.contains(buf.oid[i]) {
            let dir = buf.par[i]
            let g: UInt8 = (dir.x == 0 && dir.y == 0) ? ch("|") : strokeGlyph(dir.x, dir.y)
            buf.glyph[i] = g
            buf.color[i] = clampedColor(base * dim)
            return g != 0
        }
        let e = buf.rim(c, r)
        if e.edge {
            let g = rimGlyph(e.gx, e.gy, round: rimRound(for: m))
            buf.glyph[i] = g
            buf.color[i] = clampedColor(base * clamp01(dim * 1.5))
            return g != 0
        }
        let g = ramp(for: m).glyph(1)
        buf.glyph[i] = g
        buf.color[i] = clampedColor(base * dim)
        return g != 0
    }

    /// Ground: sparse grain in every other column of the first frame's layout, carried with the world as the eye
    /// moves, lit by the surface and darkened by the shadow map.
    open func resolveGround(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let cols = buf.cols
        let i = r * cols + c
        let p = buf.par[i], d = buf.depth[i]
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else {
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
        let sl = heights?.slope(p.x, p.z) ?? (0, 0)
        let at = cam.depth(c, r, ground: p, slope: sl, drawn: d, step: groundStep(d))
        let laidCol = cam.laid(c, r, depth: at, by: firstEye).c
        var grain = laidCol & 1 == 0
        if grain && c > 0 && buf.mat[i - 1] == Mat.ground {
            let pl = buf.par[i - 1], dl = buf.depth[i - 1]
            let sll = heights?.slope(pl.x, pl.z) ?? (0, 0)
            let atl = cam.depth(c - 1, r, ground: pl, slope: sll, drawn: dl, step: groundStep(dl))
            if cam.laid(c - 1, r, depth: atl, by: firstEye).c & 1 == 0 { grain = false }
        }
        guard grain else {
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
        let raw = buf.lum[i]
        let l = raw.isFinite ? clamp01(raw) : 0
        let n = vnoise(p.x * 0.9 + 3.1 + t * 0.03, p.z * 0.9 + 7.7)
        let g: UInt8 = n > 0.5 ? ch(":") : ch(".")
        let col = baseColor(for: Mat.ground) * (l * shade(lit, p) * daylight(for: clock))
        buf.glyph[i] = g
        buf.color[i] = clampedColor(col)
        return false
    }

    /// Water: sparse `-` and `~` keyed to the world and drifting with time, darkened by the shadow map.
    open func resolveWater(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        let p = buf.par[i], d = buf.depth[i]
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else {
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
        let raw = buf.lum[i]
        let l = raw.isFinite ? clamp01(raw) : 0
        let w = vnoise(p.x * 2.6 + t * 0.15, p.z * 2.6 - t * 0.1)
        let rip = sin((p.x * 1.4 + p.z * 0.9) * 7.0 + t * 1.5 + w * 2.2)
        let field = vnoise(p.x * 0.8 + 11.3, p.z * 0.8 + 5.7)
        guard field > 0.62 || rip > 0.62 else {
            buf.glyph[i] = 0
            buf.color[i] = .zero
            return false
        }
        let g: UInt8 = rip > 0.15 ? ch("~") : ch("-")
        let f = cam.fog(d)
        let lum = (0.55 + 0.45 * l) * (0.45 + 0.55 * f)
        let col = baseColor(for: Mat.water) * ((0.45 + 0.35 * w) * lum * shade(lit, p) * daylight(for: clock))
        buf.glyph[i] = g
        buf.color[i] = clampedColor(col)
        return true
    }

    /// A solid surface: a rim where the form turns away from the light, else the material's short ramp.
    open func resolveSurface(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        let m = buf.mat[i]
        let raw = buf.lum[i]
        let l = raw.isFinite ? clamp01(raw) : 0
        let p = buf.par[i]
        let base = baseColor(for: m)
        let pOK = p.x.isFinite && p.y.isFinite && p.z.isFinite
        let sh = shade(lit, pOK ? p : .zero) * daylight(for: clock)
        let e = buf.rim(c, r)
        if e.edge {
            let patch = Patch(buf, c, r, ids: ModelPlace.placeIds)
            if let g = Shade.rim(patch, lum: l, below: rimBelow(for: m), round: rimRound(for: m)) {
                buf.glyph[i] = g
                buf.color[i] = clampedColor(Shade.color(base, lum: l, floor: rimFloor, k: rimK) * sh)
                return true
            }
        }
        let g = ramp(for: m).glyph(l)
        buf.glyph[i] = g
        buf.color[i] = clampedColor(Shade.color(base, lum: l, floor: fillFloor, k: fillK) * sh)
        return g != 0
    }

    /// A line mesh (grass blades, bamboo culms, twigs): the stroke glyph that follows its direction.
    open func resolveThread(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool {
        let i = r * buf.cols + c
        let m = buf.mat[i]
        let raw = buf.lum[i]
        let l = raw.isFinite ? clamp01(raw) : 0
        let dir = buf.par[i]
        let g: UInt8 = (dir.x == 0 && dir.y == 0) ? ch("|") : strokeGlyph(dir.x, dir.y)
        let base = baseColor(for: m)
        buf.glyph[i] = g
        buf.color[i] = clampedColor(Shade.color(base, lum: l, floor: fillFloor, k: fillK) * daylight(for: clock))
        return true
    }
}
