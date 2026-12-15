// Galley V2 mockup renderer. One ray per character cell into SDF bodies, threads and dots,
// then a resolve pass (rims, ramps, marks) and a CoreText composite with a light glow.
// Build: swiftc -O mock.swift -o mock ; run: ./mock <heroes|jungle|philmont|philmont-night|jungle-night> <outdir>
import Foundation
import CoreGraphics
import CoreText
import ImageIO

// MARK: math
struct V3 { var x: Float, y: Float, z: Float
    @inline(__always) init(_ x: Float, _ y: Float, _ z: Float) { self.x = x; self.y = y; self.z = z } }
@inline(__always) func +(a: V3, b: V3) -> V3 { V3(a.x+b.x, a.y+b.y, a.z+b.z) }
@inline(__always) func -(a: V3, b: V3) -> V3 { V3(a.x-b.x, a.y-b.y, a.z-b.z) }
@inline(__always) func *(a: V3, s: Float) -> V3 { V3(a.x*s, a.y*s, a.z*s) }
@inline(__always) func *(s: Float, a: V3) -> V3 { V3(a.x*s, a.y*s, a.z*s) }
@inline(__always) func *(a: V3, b: V3) -> V3 { V3(a.x*b.x, a.y*b.y, a.z*b.z) }
@inline(__always) func /(a: V3, s: Float) -> V3 { V3(a.x/s, a.y/s, a.z/s) }
@inline(__always) prefix func -(a: V3) -> V3 { V3(-a.x, -a.y, -a.z) }
@inline(__always) func dot(_ a: V3, _ b: V3) -> Float { a.x*b.x + a.y*b.y + a.z*b.z }
@inline(__always) func cross(_ a: V3, _ b: V3) -> V3 { V3(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x) }
@inline(__always) func len(_ a: V3) -> Float { sqrt(dot(a, a)) }
@inline(__always) func norm(_ a: V3) -> V3 { let l = len(a); return l > 1e-9 ? a / l : a }
@inline(__always) func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func mixv(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
@inline(__always) func clampf(_ x: Float, _ a: Float = 0, _ b: Float = 1) -> Float { min(max(x, a), b) }
@inline(__always) func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = clampf((x - a) / (b - a)); return t * t * (3 - 2 * t) }
@inline(__always) func fract(_ x: Float) -> Float { x - floor(x) }
@inline(__always) func hashi(_ a: Int, _ b: Int = 0, _ c: Int = 0) -> Float {
    var h = UInt32(truncatingIfNeeded: a &* 374761393 &+ b &* 668265263 &+ c &* 2147483647 &+ 1013904223)
    h = (h ^ (h >> 13)) &* 1274126177; h ^= h >> 16
    return Float(h & 0xFFFFFF) / Float(0x1000000)
}
func vnoise(_ x: Float, _ y: Float) -> Float {
    let ix = Int(floor(x)), iy = Int(floor(y)); let fx = x - floor(x), fy = y - floor(y)
    let ux = fx*fx*(3-2*fx), uy = fy*fy*(3-2*fy)
    let a = hashi(ix, iy), b = hashi(ix+1, iy), c = hashi(ix, iy+1), d = hashi(ix+1, iy+1)
    return mixf(mixf(a, b, ux), mixf(c, d, ux), uy)
}
func hex(_ v: UInt32) -> V3 { V3(Float((v >> 16) & 255)/255, Float((v >> 8) & 255)/255, Float(v & 255)/255) }
@inline(__always) func ch(_ s: String) -> UInt8 { s.utf8.first! }
func rotY(_ v: V3, _ a: Float) -> V3 { let c = cos(a), s = sin(a); return V3(v.x*c + v.z*s, v.y, -v.x*s + v.z*c) }

// MARK: SDF primitives
struct Prim {
    var kind: UInt8          // 0 ellipsoid, 1 round cone
    var a: V3, b: V3
    var ex = V3(1,0,0), ey = V3(0,1,0), ez = V3(0,0,1)
    var r: V3
    var part: Int
    var k: Float
}
func ell(_ c: V3, _ r: V3, _ part: Int, k: Float = 0, fwd: V3 = V3(1,0,0), up: V3 = V3(0,1,0)) -> Prim {
    let ex = norm(fwd); let ez = norm(cross(ex, up)); let ey = cross(ez, ex)
    return Prim(kind: 0, a: c, b: c, ex: ex, ey: ey, ez: ez, r: r, part: part, k: k)
}
func cone(_ a: V3, _ b: V3, _ ra: Float, _ rb: Float, _ part: Int, k: Float = 0) -> Prim {
    Prim(kind: 1, a: a, b: b, r: V3(ra, rb, 0), part: part, k: k)
}
func chain(_ pts: [V3], _ r0: Float, _ r1: Float, _ part: Int, k: Float = 0.02) -> [Prim] {
    var out: [Prim] = []
    for i in 0..<(pts.count - 1) {
        let t0 = Float(i) / Float(pts.count - 1), t1 = Float(i + 1) / Float(pts.count - 1)
        out.append(cone(pts[i], pts[i+1], mixf(r0, r1, t0), mixf(r0, r1, t1), part, k: k))
    }
    return out
}
@inline(__always) func evalPrim(_ q: Prim, _ p: V3) -> Float {
    if q.kind == 0 {
        let d = p - q.a
        let lx = dot(d, q.ex), ly = dot(d, q.ey), lz = dot(d, q.ez)
        let ax = lx / q.r.x, ay = ly / q.r.y, az = lz / q.r.z
        let k0 = sqrt(ax*ax + ay*ay + az*az)
        let k1 = sqrt(ax*ax/(q.r.x*q.r.x) + ay*ay/(q.r.y*q.r.y) + az*az/(q.r.z*q.r.z))
        return k1 > 1e-6 ? k0 * (k0 - 1) / k1 : -min(q.r.x, min(q.r.y, q.r.z))
    }
    let a = q.a, b = q.b, r1 = q.r.x, r2 = q.r.y
    let ba = b - a; let l2 = dot(ba, ba); let rr = r1 - r2; let a2 = l2 - rr*rr; let il2 = 1 / l2
    let pa = p - a; let y = dot(pa, ba); let z = y - l2
    let xv = pa * l2 - ba * y; let x2 = dot(xv, xv); let y2 = y*y*l2; let z2 = z*z*l2
    let sg: Float = rr > 0 ? 1 : (rr < 0 ? -1 : 0)
    let k = sg * rr * rr * x2
    if (z > 0 ? 1 : -1) * a2 * z2 > k { return sqrt(x2 + z2) * il2 - r2 }
    if (y > 0 ? 1 : -1) * a2 * y2 < k { return sqrt(x2 + y2) * il2 - r1 }
    return (sqrt(x2 * a2 * il2) + y * rr) * il2 - r1
}
@inline(__always) func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
    let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k * 0.25
}
func primCenter(_ q: Prim) -> (V3, Float) {
    if q.kind == 0 { return (q.a, max(q.r.x, max(q.r.y, q.r.z))) }
    return ((q.a + q.b) * 0.5, len(q.b - q.a) * 0.5 + max(q.r.x, q.r.y))
}

// MARK: camera
struct Camera {
    var pos: V3, fwd: V3, right: V3, up: V3, f: Float, W: Float, H: Float, cw: Float, chh: Float
    init(eye: V3, target: V3, f: Float, W: Float, H: Float, cw: Float, chh: Float) {
        pos = eye; fwd = norm(target - eye); right = norm(cross(V3(0,1,0), fwd)); up = cross(fwd, right)
        self.f = f; self.W = W; self.H = H; self.cw = cw; self.chh = chh
    }
    func ray(_ c: Int, _ r: Int) -> V3 {
        let sx = (Float(c) + 0.5) * cw - W / 2, sy = (Float(r) + 0.5) * chh - H / 2
        return norm(fwd + right * (sx / f) - up * (sy / f))
    }
    /// pixel x, pixel y, distance
    func project(_ p: V3) -> (Float, Float, Float)? {
        let v = p - pos; let zc = dot(v, fwd); if zc < 0.05 { return nil }
        return (W/2 + f * dot(v, right) / zc, H/2 - f * dot(v, up) / zc, len(v))
    }
}

// MARK: scene objects
struct Hit { var t: Float; var p: V3; var lp: V3; var n: V3; var part: Int; var lum: Float; var diff: Float; var c: Int; var r: Int }
struct Rim { var edge: Bool; var gx: Float; var gy: Float }
typealias Shader = (Hit, Rim) -> (UInt8, V3)?

final class Obj {
    let id: Int
    var prims: [Prim] = []
    var pos = V3(0,0,0); var yaw: Float = 0; var scale: Float = 1
    var custom: ((V3) -> (Float, Int))? = nil
    var shade: Shader
    var bc = V3(0,0,0); var br: Float = 1e9
    var steps = 96; var stepK: Float = 0.95; var tmax: Float = 400
    var fogMul: Float = 1
    var backdrop: V3? = nil
    init(_ id: Int, shade: @escaping Shader) { self.id = id; self.shade = shade }
    func finalize() {
        if custom != nil || prims.isEmpty { return }
        var c = V3(0,0,0); for q in prims { c = c + primCenter(q).0 }; c = c / Float(prims.count)
        var r: Float = 0; for q in prims { let (pc, pr) = primCenter(q); r = max(r, len(pc - c) + pr) }
        bc = toWorld(c); br = r * scale * 1.08 + 0.02
    }
    @inline(__always) func local(_ p: V3) -> V3 { rotY((p - pos) / scale, -yaw) }
    @inline(__always) func toWorld(_ l: V3) -> V3 { pos + rotY(l * scale, yaw) }
    @inline(__always) func dirWorld(_ l: V3) -> V3 { rotY(l, yaw) }
    @inline(__always) func sdf(_ pw: V3) -> (Float, Int) {
        if let c = custom { return c(pw) }
        let p = local(pw)
        var d: Float = 1e9, best: Float = 1e9, part = 0
        for q in prims {
            let e = evalPrim(q, p)
            if e < best { best = e; part = q.part }
            d = q.k > 0 ? smin(d, e, q.k) : min(d, e)
        }
        return (d * scale, part)
    }
}

struct Thread { var pts: [V3]; var color: V3; var glyph: UInt8 = 0; var oid: Int = 9000; var fog: Bool = true; var lumA: Float = 1; var lumB: Float = 1 }
struct Dot { var p: V3; var glyph: UInt8; var color: V3; var bias: Float = 0.25; var oid: Int = 9001 }

// MARK: globals for shaders
var cam = Camera(eye: V3(0,0,-5), target: V3(0,0,0), f: 1300, W: 100, H: 100, cw: 6, chh: 10)
var L = norm(V3(-0.6, 0.6, -0.5))
var sunTint = V3(1.0, 0.88, 0.7)
var ambTint = V3(0.55, 0.6, 0.72)
var amb: Float = 0.2
var fog0: Float = 12, fogDen: Float = 0.03, fogCol = V3(0.1, 0.08, 0.06), fogMin: Float = 0.12

func lit(_ base: V3, _ h: Hit, floor: Float = 0.3, k: Float = 0.85) -> V3 {
    base * (floor + k * h.lum) * mixv(ambTint, sunTint, h.diff)
}
func rampG(_ r: [UInt8], _ l: Float) -> UInt8 {
    let i = Int(pow(clampf(l), 1.35) * Float(r.count)); return r[min(max(i, 0), r.count - 1)]
}
func strokeGlyph(_ dx: Float, _ dy: Float) -> UInt8 {
    let ax = abs(dx), ay = abs(dy)
    if ay < 0.42 * ax { return ch("-") }
    if ax < 0.42 * ay { return ch("|") }
    return dx * dy < 0 ? ch("/") : ch("\\")
}
func rimGlyph(_ gx: Float, _ gy: Float, round: Bool) -> UInt8 {
    let tx = -gy, ty = gx; let ax = abs(tx), ay = abs(ty)
    if ay < 0.42 * ax { return gy > 0 ? ch("-") : ch("_") }
    if ax < 0.42 * ay { return round ? (gx > 0 ? ch("(") : ch(")")) : ch("|") }
    return tx * ty < 0 ? ch("/") : ch("\\")
}
/// the stroke a world direction makes on screen at a world point
func screenStroke(_ p: V3, _ d: V3) -> UInt8 {
    guard let a = cam.project(p), let b = cam.project(p + norm(d) * 0.05) else { return ch("|") }
    return strokeGlyph(b.0 - a.0, b.1 - a.1)
}
func rimCell(_ rim: Rim, _ base: V3, _ h: Hit, round: Bool = true) -> (UInt8, V3) {
    (rimGlyph(rim.gx, rim.gy, round: round), lit(base, h, floor: 0.5, k: 0.65))
}

// MARK: ramps (light to heavy, one per material)
let FUR: [UInt8] = Array(".:;=+xX%&".utf8)
let FURD: [UInt8] = Array(".:;=+x".utf8)            // dark fur: never reaches the heavy end
let FEATHER: [UInt8] = Array(".-~=oO0@".utf8)
let BARK: [UInt8] = Array(".:!|lI[#".utf8)
let PLATE: [UInt8] = Array(".:=[]#".utf8)
let STONE: [UInt8] = Array(".:-=+#%".utf8)
let SAND: [UInt8] = Array(".,:;".utf8)

// MARK: grid + renderer
final class Grid {
    let cols: Int, rows: Int
    var depth: [Float], oid: [Int], glyph: [UInt8], color: [V3]
    var hits: [Hit?], hitObj: [Int]
    var back: [V3?]
    init(_ c: Int, _ r: Int) {
        cols = c; rows = r
        depth = Array(repeating: Float.infinity, count: c*r); oid = Array(repeating: 0, count: c*r)
        glyph = Array(repeating: 32, count: c*r); color = Array(repeating: V3(0,0,0), count: c*r)
        hits = Array(repeating: nil, count: c*r); hitObj = Array(repeating: -1, count: c*r)
        back = Array(repeating: nil, count: c*r)
    }
}

func fogged(_ col: V3, _ t: Float, _ mul: Float = 1) -> V3 {
    let f = max(fogMin, exp(-max(0, t - fog0) * fogDen * mul))
    return col * f + fogCol * (1 - f) * 0.2
}

struct Scene {
    var objs: [Obj] = []
    var threads: [Thread] = []
    var dots: [Dot] = []
    var bg: ((Int, Int, V3) -> (UInt8, V3)?)? = nil
    var bgBack: ((Int, Int, V3) -> V3?)? = nil
}

func render(_ s: Scene, _ g: Grid) {
    for o in s.objs { o.finalize() }
    let n = g.cols * g.rows
    // march into raw buffers (no shared Swift arrays across threads)
    let hb = UnsafeMutablePointer<Hit?>.allocate(capacity: n); hb.initialize(repeating: nil, count: n)
    let ob = UnsafeMutablePointer<Int>.allocate(capacity: n); ob.initialize(repeating: -1, count: n)
    let cols = g.cols
    let objs = s.objs
    let camL = cam
    DispatchQueue.concurrentPerform(iterations: g.rows) { r in
        for c in 0..<cols {
            let d = camL.ray(c, r); let o = camL.pos
            var best = Float.infinity; var bo = -1; var bpart = 0
            for k in 0..<objs.count {
                let obj = objs[k]
                var t0: Float = 0.05, t1: Float = min(obj.tmax, best)
                if obj.custom == nil {
                    let oc = o - obj.bc; let b = dot(oc, d); let cc = dot(oc, oc) - obj.br * obj.br
                    let disc = b*b - cc; if disc < 0 { continue }
                    let sq = sqrt(disc); t0 = max(-b - sq, 0.05); t1 = min(-b + sq, best)
                    if t0 >= t1 { continue }
                }
                var t = t0
                for _ in 0..<obj.steps {
                    let (dist, part) = obj.sdf(o + d * t)
                    if dist < 0.0012 * t + 0.0008 { if t < best { best = t; bo = k; bpart = part }; break }
                    t += dist * obj.stepK
                    if t > t1 { break }
                }
            }
            if bo >= 0 {
                let obj = objs[bo]; let p = o + d * best
                let e = max(0.0008, 0.0012 * best)
                let a = obj.sdf(p + V3(e,-e,-e)).0, b = obj.sdf(p + V3(-e,-e,e)).0
                let cc = obj.sdf(p + V3(-e,e,-e)).0, dd = obj.sdf(p + V3(e,e,e)).0
                var nn = norm(V3(a - b - cc + dd, -a - b + cc + dd, -a + b - cc + dd))
                if dot(nn, d) > 0 { nn = -nn }
                let wrap = clampf((dot(nn, L) + 0.2) / 1.2)
                let sky = 0.5 + 0.5 * nn.y
                let lum = clampf(amb * (0.6 + 0.4 * sky) + (1 - amb) * wrap)
                let i = r * cols + c
                ob[i] = bo
                hb[i] = Hit(t: best, p: p, lp: obj.custom == nil ? obj.local(p) : p, n: nn, part: bpart, lum: lum, diff: wrap, c: c, r: r)
            }
        }
    }
    for i in 0..<n { if let h = hb[i] { g.hits[i] = h; g.depth[i] = h.t; g.hitObj[i] = ob[i]; g.oid[i] = s.objs[ob[i]].id; g.back[i] = s.objs[ob[i]].backdrop } }
    hb.deallocate(); ob.deallocate()
    // threads
    for th in s.threads {
        for k in 0..<(th.pts.count - 1) {
            guard let a = cam.project(th.pts[k]), let b = cam.project(th.pts[k+1]) else { continue }
            let ax = a.0 / cam.cw, ay = a.1 / cam.chh, bx = b.0 / cam.cw, by = b.1 / cam.chh
            let span = max(abs(bx - ax), abs(by - ay)); if span > 3000 { continue }
            let m = max(Int(span.rounded(.up)), 1)
            let gl = th.glyph != 0 ? th.glyph : strokeGlyph(b.0 - a.0, b.1 - a.1)
            for j in 0...m {
                let t = Float(j) / Float(m)
                let x = ax + (bx - ax) * t, y = ay + (by - ay) * t
                guard x >= 0, y >= 0, x < Float(g.cols), y < Float(g.rows) else { continue }
                let i = Int(y) * g.cols + Int(x)
                let z = a.2 + (b.2 - a.2) * t
                if z >= g.depth[i] { continue }
                let segT = (Float(k) + t) / Float(th.pts.count - 1)
                let lm = mixf(th.lumA, th.lumB, segT)
                g.depth[i] = z; g.oid[i] = th.oid; g.hits[i] = nil; g.glyph[i] = gl
                g.color[i] = th.fog ? fogged(th.color * lm, z) : th.color * lm
            }
        }
    }
    for dt in s.dots {
        guard let a = cam.project(dt.p) else { continue }
        let x = Int(a.0 / cam.cw), y = Int(a.1 / cam.chh)
        guard x >= 0, y >= 0, x < g.cols, y < g.rows else { continue }
        let i = y * g.cols + x
        if a.2 > g.depth[i] + dt.bias { continue }
        g.depth[i] = min(a.2, g.depth[i]); g.hits[i] = nil; g.glyph[i] = dt.glyph; g.color[i] = fogged(dt.color, a.2)
        if g.oid[i] == 0 { g.oid[i] = dt.oid }
    }
    // resolve
    var out = [(Int, UInt8, V3)]()
    out.reserveCapacity(n)
    for r in 0..<g.rows { for c in 0..<g.cols {
        let i = r * g.cols + c
        guard let h = g.hits[i] else { continue }
        let id = g.oid[i], z = g.depth[i]
        let flat = s.objs[g.hitObj[i]].custom != nil
        let thr: Float = flat ? 1e9 : 0.02 * z + 0.04
        func inside(_ dc: Int, _ dr: Int) -> Float {
            let cc = c + dc, rr = r + dr
            if cc < 0 || rr < 0 || cc >= g.cols || rr >= g.rows { return 1 }
            let j = rr * g.cols + cc
            if g.oid[j] == id && abs(g.depth[j] - z) < thr { return 1 }
            if g.oid[j] >= 9000 || (g.hits[j] == nil && g.oid[j] != 0 && g.depth[j] < z + 0.5) { return 1 }
            if g.oid[j] != 0 && g.depth[j] < z - (flat ? 0.3 : thr) { return 1 }
            return 0
        }
        let l = inside(-1, 0), rt = inside(1, 0), u = inside(0, -1), d = inside(0, 1)
        var edge = l == 0 || rt == 0
        var rim = Rim(edge: false, gx: 0, gy: 0)
        if !edge {
            if u == 0 && d == 0 { edge = false }
            else if u == 0 { edge = inside(0, 2) == 1 }
            else if d == 0 { edge = inside(0, -2) == 1 }
        }
        if edge {
            let ul = inside(-1, -1), ur = inside(1, -1), dl = inside(-1, 1), dr = inside(1, 1)
            rim = Rim(edge: true, gx: (ur + 2*rt + dr) - (ul + 2*l + dl), gy: (dl + 2*d + dr) - (ul + 2*u + ur))
        }
        let ob = s.objs[g.hitObj[i]]
        if let (gl, col) = ob.shade(h, rim) { out.append((i, gl, fogged(col, h.t, ob.fogMul))) }
        else { out.append((i, 32, V3(0,0,0))) }
    }}
    for (i, gl, col) in out { g.glyph[i] = gl; g.color[i] = col }
    if let bg = s.bg {
        for r in 0..<g.rows { for c in 0..<g.cols {
            let i = r * g.cols + c
            if g.oid[i] == 0, let (gl, col) = bg(c, r, cam.ray(c, r)) { g.glyph[i] = gl; g.color[i] = col }
            if g.oid[i] == 0, let bb = s.bgBack { g.back[i] = bb(c, r, cam.ray(c, r)) }
        }}
    }
}

// MARK: composite
let W = 1512, H = 982, COLS = 250, ROWS = 98
let CW = Float(W) / Float(COLS), CH = Float(H) / Float(ROWS)

func loadFont(_ size: CGFloat) -> CTFont {
    let url = URL(fileURLWithPath: "/System/Library/Fonts/SFNSMono.ttf") as CFURL
    if let ds = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor], let d = ds.first {
        return CTFontCreateWithFontDescriptor(d, size, nil)
    }
    return CTFontCreateWithName("Menlo" as CFString, size, nil)
}
func inkOf(_ g: UInt8) -> Float {
    switch g { case 32: return 0
    case ch("."), ch(","), ch("'"), ch("`"): return 0.3
    case ch("-"), ch("_"), ch(":"), ch(";"), ch("/"), ch("\\"), ch("|"), ch("("), ch(")"), ch("+"), ch("="), ch("*"), ch("~"), ch("!"): return 0.6
    default: return 1 }
}

func composite(_ g: Grid, sky: [(Float, V3)], labels: [(String, CGFloat, CGFloat)] = [], glowK: Float = 0.3, path: String) {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // sky gradient (stops from top=0 to bottom=1)
    let colors = sky.map { CGColor(red: CGFloat($0.1.x), green: CGFloat($0.1.y), blue: CGFloat($0.1.z), alpha: 1) } as CFArray
    let locs = sky.map { CGFloat($0.0) }
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: locs)!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])
    // solid things hide the sky behind them
    for r in 0..<g.rows {
        var c = 0
        while c < g.cols {
            guard let b = g.back[r * g.cols + c] else { c += 1; continue }
            var e = c + 1
            while e < g.cols, let b2 = g.back[r * g.cols + e], b2.x == b.x, b2.y == b.y, b2.z == b.z { e += 1 }
            ctx.setFillColor(red: CGFloat(b.x), green: CGFloat(b.y), blue: CGFloat(b.z), alpha: 1)
            ctx.fill(CGRect(x: CGFloat(Float(c) * CW), y: CGFloat(Float(H) - Float(r + 1) * CH), width: CGFloat(Float(e - c) * CW) + 0.5, height: CGFloat(CH) + 0.5))
            c = e
        }
    }
    // glow at cell resolution, separable blur
    var gb = [V3](repeating: V3(0,0,0), count: g.cols * g.rows)
    for i in 0..<gb.count { gb[i] = g.color[i] * inkOf(g.glyph[i]) }
    func blur(_ src: [V3], _ dx: Int, _ dy: Int, _ sigma: Float) -> [V3] {
        let rad = Int(ceil(sigma * 2.5)); var w = [Float](); var ws: Float = 0
        for k in -rad...rad { let v = exp(-Float(k*k) / (2*sigma*sigma)); w.append(v); ws += v }
        var dst = src
        for r in 0..<g.rows { for c in 0..<g.cols {
            var acc = V3(0,0,0)
            for k in -rad...rad {
                let cc = min(max(c + k*dx, 0), g.cols-1), rr = min(max(r + k*dy, 0), g.rows-1)
                acc = acc + src[rr*g.cols + cc] * w[k+rad]
            }
            dst[r*g.cols + c] = acc / ws
        }}
        return dst
    }
    gb = blur(blur(gb, 1, 0, 1.3), 0, 1, 0.75)
    var px = [UInt8](repeating: 0, count: g.cols * g.rows * 4)
    for i in 0..<gb.count {
        let v = gb[i] * glowK
        px[i*4] = UInt8(clampf(v.x) * 255); px[i*4+1] = UInt8(clampf(v.y) * 255); px[i*4+2] = UInt8(clampf(v.z) * 255); px[i*4+3] = 255
    }
    let prov = CGDataProvider(data: Data(px) as CFData)!
    let gimg = CGImage(width: g.cols, height: g.rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: g.cols*4, space: cs,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)!
    ctx.saveGState(); ctx.interpolationQuality = .high; ctx.setBlendMode(.plusLighter)
    ctx.draw(gimg, in: CGRect(x: 0, y: 0, width: W, height: H)); ctx.restoreGState()
    // glyphs
    let font = loadFont(10)
    var table = [CGGlyph](repeating: 0, count: 128)
    for code in 32..<127 { var u = UniChar(code); var gl: CGGlyph = 0; CTFontGetGlyphsForCharacters(font, &u, &gl, 1); table[code] = gl }
    var filled = 0
    for r in 0..<g.rows { for c in 0..<g.cols {
        let i = r * g.cols + c; let gch = g.glyph[i]; if gch == 32 || gch >= 127 { continue }
        filled += 1
        let col = g.color[i]
        ctx.setFillColor(red: CGFloat(clampf(col.x)), green: CGFloat(clampf(col.y)), blue: CGFloat(clampf(col.z)), alpha: 1)
        var gl = table[Int(gch)]
        var pos = CGPoint(x: CGFloat(Float(c) * CW), y: CGFloat(Float(H) - Float(r + 1) * CH + 2.6))
        CTFontDrawGlyphs(font, &gl, &pos, 1, ctx)
    }}
    // labels
    let lf = loadFont(11)
    for (s, x, y) in labels {
        let attr = [kCTFontAttributeName as NSAttributedString.Key: lf,
                    kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(red: 0.62, green: 0.62, blue: 0.6, alpha: 1)] as [NSAttributedString.Key: Any]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attr))
        ctx.textPosition = CGPoint(x: x, y: CGFloat(H) - y); CTLineDraw(line, ctx)
    }
    let img = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
    print(path, "filled \(Int(100 * Float(filled) / Float(g.cols * g.rows)))%")
}
