// Scenes: heroes sheet, jungle, philmont, night variant.
import Foundation

let which = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "heroes"
let outDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "."

func blit(_ src: Grid, into dst: Grid, c0: Int, r0: Int) {
    for r in 0..<src.rows { for c in 0..<src.cols {
        let i = r * src.cols + c, j = (r + r0) * dst.cols + (c + c0)
        dst.glyph[j] = src.glyph[i]; dst.color[j] = src.color[i]
    }}
}

func panel(_ b: Built, cols: Int, rows: Int, target: V3, dist: Float, from: V3) -> Grid {
    let g = Grid(cols, rows)
    cam = Camera(eye: target + norm(from) * dist, target: target, f: 1300, W: Float(cols) * CW, H: Float(rows) * CH, cw: CW, chh: CH)
    var s = Scene(); s.objs = [b.obj]; s.threads = b.threads; s.dots = b.dots
    render(s, g); return g
}

func heroes() {
    L = norm(V3(0.55, 0.75, 0.45)); sunTint = V3(1, 0.95, 0.88); ambTint = V3(0.6, 0.62, 0.7); amb = 0.22
    fog0 = 100; fogDen = 0
    let big = Grid(COLS, ROWS)
    var labels: [(String, CGFloat, CGFloat)] = []
    let top = 49
    let t = tiger(id: 1, pos: V3(0, 0, 0), yaw: 0, pool: false)
    blit(panel(t, cols: 150, rows: top, target: V3(-0.2, 0.55, 0), dist: 5.0, from: V3(-0.05, 0.1, 1)), into: big, c0: 0, r0: 0)
    labels.append(("Bengal tiger  (walk, side)", 12, 18))
    let b = bear(id: 2, pos: V3(0, 0, 0), yaw: 0, standing: false)
    blit(panel(b, cols: 100, rows: top, target: V3(0.2, 0.5, 0), dist: 4.3, from: V3(-0.05, 0.12, 1)), into: big, c0: 150, r0: 0)
    labels.append(("American black bear  (amble)", CGFloat(150) * CGFloat(CW) + 12, 18))
    let w = [62, 62, 63, 63]; var c0 = 0
    let small: [(Built, V3, Float, V3, String)] = [
        (langur(id: 3, pos: V3(0, 0, 0), yaw: 0), V3(0.02, -0.17, 0), 4.7, V3(0.35, 0.1, 1), "Hanuman langur"),
        (flycatcher(id: 4, pos: V3(0, 0, 0), yaw: 0), V3(-0.08, -0.1, 0), 1.9, V3(0.3, 0.1, 1), "Indian paradise flycatcher (male)"),
        (squirrel(id: 5, pos: V3(0, 0, 0), yaw: 0), V3(0.12, 0.0, 0), 1.75, V3(0.15, 0.1, 1), "Abert's squirrel"),
        (jay(id: 6, pos: V3(0, 0, 0), yaw: 0), V3(-0.02, 0.11, 0), 1.45, V3(0.25, 0.1, 1), "Steller's jay (scolding)"),
    ]
    for (k, (bb, tg, d, from, name)) in small.enumerated() {
        blit(panel(bb, cols: w[k], rows: ROWS - top, target: tg, dist: d, from: from), into: big, c0: c0, r0: top)
        labels.append((name, CGFloat(c0) * CGFloat(CW) + 12, CGFloat(top) * CGFloat(CH) + 18))
        c0 += w[k]
    }
    composite(big, sky: [(0, V3(0.012, 0.012, 0.016)), (1, V3(0.012, 0.012, 0.016))], labels: labels, path: outDir + "/heroes.png")
}


// MARK: shared scenery helpers
var nextId = 200
func newId() -> Int { nextId += 1; return nextId }

/// one cell gets a mark for a world grid point only when that point projects into it (keeps marks one cell big)
func ownsPoint(_ q: V3, _ h: Hit) -> Bool {
    guard let a = cam.project(q) else { return false }
    return Int(a.0 / cam.cw) == h.c && Int(a.1 / cam.chh) == h.r
}

func trunk(base: V3, top: V3, r0: Float, r1: Float, extra: [Prim] = [], shade: @escaping Shader) -> Obj {
    let o = Obj(newId(), shade: shade)
    o.prims = [cone(V3(0, 0, 0), top - base, r0, r1, 1)] + extra
    o.pos = base
    return o
}

func barkShade(_ col: V3, furrows: Float, plates: Bool = false) -> Shader {
    return { h, rim in
        let q = h.lp
        if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: false), lit(col, h, floor: 0.45, k: 0.7)) }
        let a = atan2(q.z, q.x)
        if plates {
            // ponderosa: puzzle plates split by dark seams
            let u = a * furrows / .pi + 0.4 * vnoise(q.y * 1.3, a * 2)
            let v = q.y * 2.2 + 0.5 * hashi(Int(floor(u)), 3)
            if fract(u) < 0.16 { return (ch("|"), col * 0.32) }
            if fract(v) < 0.12 { return (ch("_"), col * 0.32) }
            return (rampG(PLATE, h.lum), lit(col, h, floor: 0.32, k: 0.8))
        }
        let u = a * furrows / .pi + 0.35 * vnoise(q.y * 0.9, a * 3)
        if fract(u) < 0.22 { return (ch("|"), lit(col, h, floor: 0.12, k: 0.35)) }
        return (rampG(BARK, h.lum * 0.9), lit(col, h, floor: 0.25, k: 0.75))
    }
}

func rock(_ c: V3, _ r: V3, yaw: Float, col: V3) -> Obj {
    let o = Obj(newId()) { h, rim in
        if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: false), lit(col, h, floor: 0.45, k: 0.7)) }
        return (rampG(STONE, h.lum * 0.75), lit(col, h, floor: 0.2, k: 0.7))
    }
    o.prims = [ell(V3(0, 0, 0), r, 1), ell(V3(r.x * 0.3, r.y * 0.25, r.z * 0.2), r * 0.7, 1, k: 0.05)]
    o.pos = c; o.yaw = yaw
    return o
}

func leafSpray(_ at: V3, n: Int, size: Float, cols: [V3], seed: Int, droop: Float = 0.6) -> [Thread] {
    var out: [Thread] = []
    for k in 0..<n {
        let a = hashi(seed, k, 1) * 6.283, b = hashi(seed, k, 2)
        let base = at + V3(cos(a) * size * b, (hashi(seed, k, 3) - 0.5) * size * 0.6, sin(a) * size * b)
        let d = V3(cos(a) * 0.6, -droop + hashi(seed, k, 4) * 0.5, sin(a) * 0.6)
        let l = size * (0.25 + 0.2 * hashi(seed, k, 5))
        out.append(Thread(pts: [base, base + norm(d) * l], color: cols[k % cols.count], lumA: 0.9, lumB: 0.6))
    }
    return out
}

// MARK: jungle
func jungle(night: Bool) {
    if night {
        L = norm(V3(0.5, 0.7, 0.2)); sunTint = V3(0.55, 0.65, 0.9); ambTint = V3(0.2, 0.25, 0.4); amb = 0.12
        fog0 = 8; fogDen = 0.07; fogCol = V3(0.04, 0.06, 0.1); fogMin = 0.06
    } else {
        L = norm(V3(-0.75, 0.5, -0.3)); sunTint = V3(1.15, 0.92, 0.6); ambTint = V3(0.45, 0.48, 0.58); amb = 0.18
        fog0 = 8; fogDen = 0.06; fogCol = V3(0.3, 0.22, 0.12); fogMin = 0.08
    }
    cam = Camera(eye: V3(0.0, 2.0, 0), target: V3(0.0, 0.6, 8), f: 1310, W: Float(W), H: Float(H), cw: CW, chh: CH)
    var s = Scene()
    let wl: Float = -0.42
    let pc = V3(-0.3, wl, 6.6), prx: Float = 3.6, prz: Float = 1.9
    func cx(_ z: Float) -> Float { -0.6 + 0.3 * (z - 7) + 0.5 * sin(z * 0.3) }
    func bedAmt(_ x: Float, _ z: Float) -> Float { 1 - sstep(1.7, 2.7, abs(x - cx(z))) }
    func hgt(_ x: Float, _ z: Float) -> Float {
        let bas = max(0, 1 - len(V3((x - pc.x) / prx, 0, (z - pc.z) / prz)))
        return -0.36 * bedAmt(x, z) - 0.4 * sstep(0, 0.5, bas) + 0.08 * vnoise(x * 0.7, z * 0.7) + 0.05 * max(0, abs(x - cx(z)) - 3)
    }
    let SANDC = night ? hex(0x6E7480) : hex(0xC2AE88)
    let LITTER = night ? [hex(0x4A5060), hex(0x3E4452)] : [hex(0x9A6A34), hex(0x7E5A2E), hex(0xB08A48), hex(0x6E4A26)]
    let trees: [(Float, Float, Float)] = [(4.0, 6.4, 0.4), (-5.2, 11, 0.34), (2.9, 14, 0.3), (6.8, 17, 0.33), (-1.6, 21, 0.3),
                                          (-8.0, 17, 0.32), (9.5, 23, 0.3), (0.8, 29, 0.28), (-4.5, 31, 0.3), (5.2, 35, 0.27),
                                          (-11, 27, 0.3), (12, 33, 0.3), (-2, 42, 0.25), (8, 46, 0.25)]
    // ground
    let ground = Obj(100) { h, rim in
        let p = h.p
        let bed = bedAmt(p.x, p.z)
        if bed > 0.5 {
            let band = fract((p.z + 0.35 * sin(p.x * 1.1)) * 1.4)
            if band < 0.14 && h.c % 2 == 0 { return (h.lum > 0.55 ? ch(":") : ch("."), lit(SANDC, h, floor: 0.25, k: 0.6)) }
            let ix = Int(floor(p.x * 3)), iz = Int(floor(p.z * 3))
            if hashi(ix, iz, 7) < 0.06 && ownsPoint(V3((Float(ix) + 0.5) / 3, p.y, (Float(iz) + 0.5) / 3), h) {
                return (ch("o"), lit(SANDC * 0.8, h, floor: 0.3, k: 0.6))
            }
            return nil
        }
        var prox: Float = 0
        for t in trees { let d = len(V3(p.x - t.0, 0, p.z - t.1)); prox = max(prox, exp(-d / 2.2)) }
        let ix = Int(floor(p.x * 4)), iz = Int(floor(p.z * 4))
        if hashi(ix, iz, 11) < 0.16 + 0.35 * prox && ownsPoint(V3((Float(ix) + 0.5) / 4, p.y, (Float(iz) + 0.5) / 4), h) {
            let gs: [UInt8] = Array(",'`.".utf8)
            let k = Int(hashi(ix, iz, 5) * 4)
            return (gs[min(k, 3)], lit(LITTER[Int(hashi(ix, iz, 6) * Float(LITTER.count)) % LITTER.count], h, floor: 0.3, k: 0.7))
        }
        if h.c % 2 == 0 && fract(p.z * 1.1 + 0.3 * sin(p.x * 0.7)) < 0.09 { return (ch("."), lit(SANDC * 0.6, h, floor: 0.2, k: 0.5)) }
        return nil
    }
    ground.custom = { p in ((p.y - hgt(p.x, p.z)) * 0.55, 1) }
    ground.steps = 220; ground.stepK = 0.9; ground.tmax = 70
    s.objs.append(ground)
    // pool
    let WATER = night ? hex(0x5A7090) : hex(0x6A7C78), GLINT = night ? hex(0xC8D8F0) : hex(0xF0C27A)
    let pool = Obj(101) { h, rim in
        let p = h.p
        if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: false), SANDC * 0.55) }
        let v = norm(p - cam.pos); let rv = V3(v.x, -v.y, v.z)
        let spec = pow(max(0, dot(rv, L)), 6)
        let band = fract((p.z + 0.12 * sin(p.x * 2.3)) * 3.2)
        if spec > 0.35 && h.c % 2 == 0 && band < 0.5 { return (ch("~"), GLINT * (0.5 + 0.5 * spec)) }
        if band < 0.2 && (h.c + h.r) % 3 != 0 { return (ch("-"), WATER * 0.55) }
        return nil
    }
    pool.custom = { p in
        return (max(p.y - wl, (hgt(p.x, p.z) - p.y) * 0.55), 1)
    }
    pool.steps = 120; pool.tmax = 40
    s.objs.append(pool)
    // tiger lying in the pool, head and shoulders out
    let tg = tiger(id: 1, pos: V3(pc.x - 0.2, wl - 0.18, pc.z - 0.2), yaw: 0.22, scale: 1.0, pool: false)
    s.objs.append(tg.obj); s.threads += tg.threads; s.dots += tg.dots
    if night {
        // eyeshine
        s.dots = s.dots.map { d in d.glyph == ch("o") && d.color.x > 0.9 && d.color.z < 0.4 ? Dot(p: d.p, glyph: ch("@"), color: hex(0xE8F0A0), bias: d.bias) : d }
    }
    // ripples around the tiger
    let chest = tg.obj.toWorld(V3(0.0, 0.18, 0))
    for (k, rr) in [Float(1.0), 1.5, 2.1].enumerated() {
        var pts: [V3] = []
        for j in 0...40 {
            let a = Float(j) / 40 * 6.283
            let x = chest.x + cos(a) * rr * 1.3, z = chest.z + sin(a) * rr * 0.75
            if hgt(x, z) > wl - 0.03 { if pts.count > 1 { s.threads.append(Thread(pts: pts, color: WATER * (1.1 - 0.25 * Float(k)), glyph: ch("~"))) }; pts = []; continue }
            if hashi(k, j / 4, 9) < 0.3 { if pts.count > 1 { s.threads.append(Thread(pts: pts, color: WATER * (1.1 - 0.25 * Float(k)), glyph: ch("~"))) }; pts = []; continue }
            pts.append(V3(x, wl + 0.005, z))
        }
        if pts.count > 1 { s.threads.append(Thread(pts: pts, color: WATER * (1.1 - 0.25 * Float(k)), glyph: ch("~"))) }
    }
    // bank lips
    for side: Float in [-1, 1] {
        var pts: [V3] = []
        for j in 0...60 { let z = 3.0 + Float(j) * 0.6; let x = cx(z) + side * 2.05; pts.append(V3(x, hgt(x, z) + 0.02, z)) }
        s.threads.append(Thread(pts: pts, color: SANDC * 0.7))
    }
    // sal trunks
    let SAL = night ? hex(0x5A6070) : hex(0xA08A74)
    let base0 = V3(trees[0].0, hgt(trees[0].0, trees[0].1) - 0.1, trees[0].1)
    for (k, t) in trees.enumerated() {
        let base = V3(t.0, hgt(t.0, t.1) - 0.1, t.1)
        var extra: [Prim] = []
        if k == 0 { // the langur's branch
            extra.append(cone(V3(-0.2, 1.7, 0), V3(-3.0, 2.1, -0.4), 0.13, 0.05, 2, k: 0.15))
            extra.append(cone(V3(-2.0, 1.98, -0.25), V3(-2.6, 2.55, -0.6), 0.04, 0.02, 2, k: 0.03))
        }
        let o = trunk(base: base, top: V3(0.3 * (hashi(k, 1) - 0.5), 14, 0), r0: t.2 * 1.15, r1: t.2 * 0.75, extra: extra, shade: barkShade(SAL, furrows: 7))
        s.objs.append(o)
        // a few hot-season leaf sprays high up
        for j in 0..<5 {
            let at = base + V3((hashi(k, j, 1) - 0.5) * 3.5, 4.2 + hashi(k, j, 2) * 2.5, (hashi(k, j, 3) - 0.5) * 2)
            s.threads += leafSpray(at, n: 9, size: 0.7, cols: night ? [hex(0x384050)] : [hex(0x6E7A3C), hex(0xA08A3C), hex(0x8A5A2C)], seed: k * 31 + j)
        }
    }
    // langur on the branch
    let lg = langur(id: 3, pos: base0 + V3(-1.9, 2.07, -0.27), yaw: 3.14159 - 0.35, scale: 1.05)
    s.objs.append(lg.obj); s.threads += lg.threads; s.dots += lg.dots
    // rocks
    let ROCK = night ? hex(0x5A6070) : hex(0x9A8E78)
    for k in 0..<11 {
        let z = 5.5 + hashi(k, 1) * 14, side: Float = hashi(k, 2) < 0.5 ? -1 : 1
        let x = cx(z) + side * (1.6 + hashi(k, 3) * 1.6)
        let r = 0.12 + 0.3 * hashi(k, 4)
        s.objs.append(rock(V3(x, hgt(x, z) + r * 0.1, z), V3(r * 1.5, r * 0.45, r), yaw: hashi(k, 5) * 3, col: ROCK))
    }
    // bamboo clump, front left, culms arching
    let BAM = night ? hex(0x6A7060) : hex(0xB4A260)
    let bamBase = V3(-4.3, hgt(-4.3, 7.5), 7.5)
    var twigAt = V3(0, 0, 0)
    for k in 0..<7 {
        let a = -0.5 + Float(k) / 7 * 1.6 + 0.2 * hashi(k, 1)
        let dir = V3(cos(a), 0, sin(a) * 0.6)
        let Lc: Float = 6.5 + 2 * hashi(k, 2), spread = 0.3 + 0.35 * hashi(k, 3)
        var pts: [V3] = []
        for j in 0...24 {
            let t = Float(j) / 24
            pts.append(bamBase + V3(0.25 * hashi(k, 4) * dir.x, 0, 0) + dir * (spread * t * Lc) + V3(0, 1.0 * Lc * t - 0.45 * t * t * t * Lc, 0))
        }
        s.threads.append(Thread(pts: pts, color: BAM, lumA: 1.0, lumB: 0.75))
        if pts[0].z < 8 { s.threads.append(Thread(pts: pts.map { $0 + V3(0.05, 0, 0) }, color: BAM * 0.6)) }
        for j in stride(from: 3, to: 24, by: 3) { s.dots.append(Dot(p: pts[j], glyph: ch("="), color: BAM * 0.8, bias: 0.1)) }
        for j in stride(from: 14, to: 25, by: 2) {
            s.threads += leafSpray(pts[j], n: 3, size: 0.45, cols: night ? [hex(0x404838)] : [hex(0x9A9448), hex(0x7A8040), hex(0xA0783A)], seed: 500 + k * 40 + j, droop: 1.6)
        }
    }
    // the flycatcher's culm and twig, near the eye
    do {
        let b0 = V3(-2.1, hgt(-2.1, 3.6), 3.6)
        var pts: [V3] = []
        for j in 0...16 { let t = Float(j) / 16; pts.append(b0 + V3(-0.9 * t * t, 3.4 * t, -0.2 * t)) }
        s.threads.append(Thread(pts: pts, color: BAM, lumA: 1, lumB: 0.8))
        s.threads.append(Thread(pts: pts.map { $0 + V3(0.04, 0, 0) }, color: BAM * 0.55))
        for j in stride(from: 2, to: 16, by: 3) { s.dots.append(Dot(p: pts[j], glyph: ch("="), color: BAM * 0.9, bias: 0.1)) }
        for j in stride(from: 11, to: 17, by: 2) { s.threads += leafSpray(pts[j], n: 4, size: 0.4, cols: night ? [hex(0x404838)] : [hex(0x9A9448), hex(0xA0783A)], seed: 900 + j, droop: 1.4) }
        twigAt = pts[7]
    }
    let twigEnd = twigAt + V3(1.0, -0.05, -0.2)
    s.threads.append(Thread(pts: [twigAt, twigEnd], color: BAM * 0.8))
    let fly = flycatcher(id: 4, pos: twigAt + V3(0.65, -0.05, -0.13), yaw: 0.25, scale: 1.5, sway: 0.8)
    s.objs.append(fly.obj); s.threads += fly.threads; s.dots += fly.dots
    // dust motes in slanted light / fireflies at night
    if !night {
        for k in 0..<5 {
            let a = V3(-6 + Float(k) * 3.2, 8, 9 + Float(k) * 2.5), b = a + V3(5, -8, -2)
            for j in 0..<16 where hashi(k, j, 3) < 0.6 {
                let t = Float(j) / 16 + 0.03 * hashi(k, j)
                s.dots.append(Dot(p: a + (b - a) * t, glyph: ch("."), color: hex(0x8A6A40) * 0.8, bias: -0.1))
            }
        }
    } else {
        for k in 0..<14 {
            let p = V3(-6 + 12 * hashi(k, 1), 0.4 + 2.2 * hashi(k, 2), 5 + 14 * hashi(k, 3))
            s.dots.append(Dot(p: p, glyph: hashi(k, 4) < 0.5 ? ch("*") : ch("+"), color: hex(0xD8F070), bias: -0.1))
        }
    }
    s.bg = { c, r, d in
        if night && d.y > 0.12 {
            let k = r * 977 + c
            if hashi(k, 77) < 0.012 { return (hashi(k, 3) < 0.8 ? ch(".") : ch("+"), hex(0x8090B0) * (0.4 + 0.6 * hashi(k, 5))) }
        }
        return nil
    }
    let g = Grid(COLS, ROWS)
    render(s, g)
    let skyN: [(Float, V3)] = [(0, hex(0x02030A)), (0.45, hex(0x060A16)), (1, hex(0x030407))]
    let skyD: [(Float, V3)] = [(0, hex(0x060608)), (0.42, hex(0x100C08)), (0.52, hex(0x15100A)), (1, hex(0x070605))]
    let sky = night ? skyN : skyD
    composite(g, sky: sky, path: outDir + (night ? "/jungle-night.png" : "/jungle.png"))
}

// MARK: philmont
/// trunk drawn as an outline with sparse bark marks; plates = ponderosa seams, else aspen eye scars
func outlineTrunk(_ col: V3, rimCol: V3, plates: Bool, seed: Int) -> Shader {
    return { h, rim in
        let q = h.lp
        if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: false), rimCol * (0.55 + 0.45 * h.lum)) }
        let a = atan2(q.z, q.x)
        if plates {
            let u = a * 4 / .pi + 0.4 * vnoise(q.y * 1.3, a * 2)
            let v = q.y * 1.8 + 0.5 * hashi(Int(floor(u)), 3)
            if fract(u) < 0.1 && h.r % 2 == 0 { return (ch("|"), col * (0.35 + 0.5 * h.lum)) }
            if fract(v) < 0.09 && h.c % 2 == 0 { return (ch("_"), col * (0.35 + 0.5 * h.lum)) }
            return nil
        }
        let band = Int(floor(q.y * 1.4))
        if hashi(band, seed, 9) < 0.35 && abs(fract(q.y * 1.4) - 0.5) < 0.09 && abs(a + 1.57) < 0.9 {
            return (hashi(band, seed, 3) < 0.6 ? ch("o") : ch("="), hex(0x2A2A2C) * 2.2)
        }
        if q.y < 0.5 && h.c % 2 == 0 { return (ch(":"), col * 0.35) }
        return nil
    }
}

func philmont(night: Bool) {
    if night {
        L = norm(V3(0.55, 0.65, -0.35)); sunTint = V3(0.6, 0.7, 1.0); ambTint = V3(0.22, 0.27, 0.42); amb = 0.14
        fog0 = 9; fogDen = 0.05; fogCol = V3(0.04, 0.06, 0.12); fogMin = 0.07
    } else {
        L = norm(V3(-0.8, 0.4, -0.4)); sunTint = V3(1.1, 0.85, 0.62); ambTint = V3(0.45, 0.52, 0.72); amb = 0.2
        fog0 = 10; fogDen = 0.04; fogCol = V3(0.12, 0.14, 0.22); fogMin = 0.1
    }
    cam = Camera(eye: V3(0, 1.1, 0), target: V3(0, 1.25, 10), f: 1310, W: Float(W), H: Float(H), cw: CW, chh: CH)
    var s = Scene()
    func hgt(_ x: Float, _ z: Float) -> Float { (0.08 * x + 0.015 * z) * exp(-z / 40) + 0.2 * vnoise(x * 0.35, z * 0.35) - 0.12 }
    let GRASS = night ? hex(0x4A5268) : hex(0x6E6C4C)
    let ground = Obj(100) { h, rim in
        let p = h.p
        if h.c % 2 == 0 && fract(p.z * 0.9 + 0.25 * sin(p.x * 0.8)) < 0.1 { return (ch("."), lit(GRASS * 0.7, h, floor: 0.25, k: 0.5)) }
        let ix = Int(floor(p.x * 3)), iz = Int(floor(p.z * 3))
        if hashi(ix, iz, 21) < 0.1 && ownsPoint(V3((Float(ix) + 0.5) / 3, p.y, (Float(iz) + 0.5) / 3), h) {
            return (hashi(ix, iz, 2) < 0.5 ? ch(",") : ch("`"), lit(GRASS, h, floor: 0.3, k: 0.5))
        }
        return nil
    }
    ground.custom = { p in ((p.y - hgt(p.x, p.z)) * 0.6, 1) }
    ground.steps = 200; ground.tmax = 120; ground.backdrop = night ? hex(0x030406) : hex(0x060608)
    s.objs.append(ground)
    // far ridge and the Tooth of Time: a skyline silhouette on a plane 260 m out
    let GRANITE = night ? hex(0x5E6680) : hex(0x7E7C8A)
    func skyline(_ d: V3) -> (Float, Float, Bool)? {
        guard d.z > 0.05 else { return nil }
        let t = 260 / d.z; let x = cam.pos.x + d.x * t, y = cam.pos.y + d.y * t
        func ridgeH(_ x: Float) -> Float { 17 + 9 * sin(x * 0.012 + 1) + 6 * sin(x * 0.029 + 2) + 2.5 * sin(x * 0.071) + 1.2 * sin(x * 0.17) }
        let R = ridgeH(x)
        let tb = ridgeH(48) - 4
        let tx = (x - 48) / 8, ty = (y - tb) / 24
        let tooth = (tx * tx + ty * ty < 1 && y > tb) || (abs(x - 52) < 18 && y < tb + 8 * cos((x - 52) / 18 * 1.57))
        return (max(R, tooth ? y + 0.01 : R) - y, x, tooth)
    }
    s.bgBack = { c, r, d in
        guard let (above, _, _) = skyline(d), above > 0 else { return nil }
        return night ? hex(0x05070E) : hex(0x0B0B12)
    }
    s.bg = { c, r, d in
        if let (above, x, tooth) = skyline(d), above > 0 {
            if let (a2, _, _) = skyline(cam.ray(c, r - 1)), a2 <= 0 { return (ch("_"), GRANITE * 0.8) }
            if tooth {
                let lv = clampf(0.55 + 0.4 * sin(x * 0.3 + Float(r) * 0.25))
                if (c % 2 == 0 && r % 3 == 0) || (lv > 0.9 && c % 2 == 1) { return (rampG(STONE, lv * 0.8), GRANITE * (0.3 + 0.35 * lv)) }
                return nil
            }
            if c % 2 == 0 && r % 3 == 0 { return (ch("."), GRANITE * 0.2) }
            return nil
        }
        guard d.y > 0.02 else { return nil }
        let k = r * 977 + c
        if night {
            let band = exp(-pow((Float(c) * 0.35 - Float(r) * 1.1 - 20) / 18, 2))
            if hashi(k, 77) < 0.018 + 0.03 * band {
                let b = hashi(k, 5)
                return (b < 0.75 ? ch(".") : (b < 0.95 ? ch("+") : ch("*")), hex(0xA8B8E0) * (0.35 + 0.65 * hashi(k, 6)))
            }
        } else if d.y > 0.25 && hashi(k, 78) < 0.002 {
            return (ch("."), hex(0x8090B0) * 0.5)   // first stars of the evening
        }
        return nil
    }
    // ponderosas: outlines with sparse plate seams, dim and grey-orange
    let BARKO = night ? hex(0x585C6C) : hex(0x806A5C)
    let NEEDLE = night ? [hex(0x323A4C)] : [hex(0x46524A), hex(0x3C4840), hex(0x525A48)]
    let pines: [(Float, Float, Float)] = [(-2.75, 5.6, 0.34), (2.85, 6.2, 0.37), (-9.5, 17, 0.3), (10.5, 19, 0.32), (-1.5, 26, 0.28), (16, 30, 0.3), (-15, 28, 0.3), (5, 38, 0.26)]
    var pineBase: [V3] = []
    for (k, t) in pines.enumerated() {
        let base = V3(t.0, hgt(t.0, t.1) - 0.1, t.1); pineBase.append(base)
        var extra: [Prim] = []
        if k == 0 { extra.append(cone(V3(0.15, 2.0, -0.1), V3(1.45, 2.15, -1.3), 0.07, 0.03, 2, k: 0.05)) } // the jay's snag
        let o = trunk(base: base, top: V3(0, 20, 0), r0: t.2 * 1.2, r1: t.2 * 0.5, extra: extra,
                      shade: outlineTrunk(BARKO, rimCol: BARKO * 1.25, plates: true, seed: k))
        s.objs.append(o)
        let lo: Float = k < 2 ? 3.8 : 5, hi: Float = k < 2 ? 9 : 17
        let n = k < 2 ? 8 : 22
        for j in 0..<n {
            let y = lo + (hi - lo) * hashi(k, j, 1)
            let spread = (1.0 - (y - lo) / (hi - lo)) * 2.6 + 0.4
            let a = hashi(k, j, 2) * 6.283
            let at = base + V3(cos(a) * spread * hashi(k, j, 3), y, sin(a) * spread * hashi(k, j, 3) * 0.5)
            s.threads.append(Thread(pts: [base + V3(0, y - 0.2, 0), at], color: BARKO * 0.5))
            for m in 0..<6 {
                let b = Float(m) / 6 * 6.283
                s.threads.append(Thread(pts: [at, at + V3(cos(b) * 0.3, sin(b) * 0.26 + 0.05, 0.1)], color: NEEDLE[(j + m) % NEEDLE.count]))
            }
        }
    }
    // aspens: pale outlines with dark eye scars
    let ASP = night ? hex(0x7A8298) : hex(0xA8ACA6)
    let LEAFA = night ? [hex(0x3A4456)] : [hex(0x6E7A50), hex(0x5E6A48), hex(0x7E8458)]
    let aspens: [(Float, Float)] = [(-6.8, 10.5), (-5.7, 12), (-7.9, 13.2), (-4.9, 14.5), (-8.6, 11.4), (6.4, 12.5), (7.5, 13.6), (8.3, 11.6), (5.6, 15)]
    for (k, t) in aspens.enumerated() {
        let base = V3(t.0, hgt(t.0, t.1) - 0.1, t.1)
        s.objs.append(trunk(base: base, top: V3(0.2 * (hashi(k, 4) - 0.5), 9, 0), r0: 0.14, r1: 0.07,
                            shade: outlineTrunk(ASP, rimCol: ASP, plates: false, seed: k)))
        for j in 0..<5 {
            let at = base + V3((hashi(k, j, 1) - 0.5) * 1.8, 3.5 + 4.5 * hashi(k, j, 2), (hashi(k, j, 3) - 0.5) * 1.2)
            for m in 0..<7 {
                let p = at + V3((hashi(k * 9 + j, m, 1) - 0.5) * 1.0, (hashi(k * 9 + j, m, 2) - 0.5) * 0.8, 0)
                s.dots.append(Dot(p: p, glyph: hashi(k, j * 9 + m, 5) < 0.5 ? ch("o") : ch("."), color: LEAFA[(j + m) % LEAFA.count], bias: 0.5))
            }
        }
    }
    // bear cable and bear bag
    let p0 = pineBase[0] + V3(0.3, 3.6, 0), p1 = pineBase[1] + V3(-0.35, 3.6, 0)
    var cable: [V3] = []
    for j in 0...30 { let t = Float(j) / 30; cable.append(p0 + (p1 - p0) * t - V3(0, 0.35 * 4 * t * (1 - t), 0)) }
    s.threads.append(Thread(pts: cable, color: night ? hex(0x7A8298) : hex(0x8A8A88)))
    let hang = cable[17]
    let bagC = hang - V3(0, 0.75, 0)
    s.threads.append(Thread(pts: [hang, bagC + V3(0, 0.22, 0)], color: hex(0x7A7A78)))
    let BAG = night ? hex(0x5E5A64) : hex(0x7A5444)
    let bag = Obj(103) { h, rim in
        if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: true), lit(BAG, h, floor: 0.5, k: 0.6)) }
        if fract(h.lp.y * 7) < 0.18 { return (ch("-"), lit(BAG * 0.6, h)) }
        return (rampG(Array(".:=+".utf8), h.lum), lit(BAG, h, floor: 0.3, k: 0.7))
    }
    bag.prims = [ell(V3(0, 0, 0), V3(0.15, 0.24, 0.15), 1), cone(V3(0, 0.18, 0), V3(0, 0.27, 0), 0.07, 0.03, 1, k: 0.04)]
    bag.pos = bagC
    s.objs.append(bag)
    // the bear, standing, nose toward the bag
    let bx: Float = -0.55, bz: Float = 4.1
    let br = bear(id: 2, pos: V3(bx, hgt(bx, bz) - 0.02, bz), yaw: -0.35, scale: 1.0, standing: true)
    s.objs.append(br.obj); s.dots += br.dots
    // squirrel on the right pine's left flank (exaggerated size)
    let sq = squirrel(id: 5, pos: pineBase[1] + V3(-0.44, 1.55, -0.1), yaw: 3.14159, scale: 2.1)
    s.objs.append(sq.obj); s.threads += sq.threads; s.dots += sq.dots
    // jay on the snag of the left pine, scolding the bear (exaggerated size)
    let jy = jay(id: 6, pos: pineBase[0] + V3(1.15, 2.13, -1.1), yaw: -0.1, scale: 1.7)
    s.objs.append(jy.obj); s.threads += jy.threads; s.dots += jy.dots
    // grass tufts in the near meadow
    for k in 0..<40 {
        let x = -4 + 8 * hashi(k, 1), z = 2.4 + 4 * hashi(k, 2) * hashi(k, 3)
        let b = V3(x, hgt(x, z), z)
        for m in 0..<3 {
            let lean = (hashi(k, m, 4) - 0.5) * 0.2
            s.threads.append(Thread(pts: [b, b + V3(lean, 0.06 + 0.08 * hashi(k, m, 5), 0)], color: GRASS * (0.7 + 0.3 * hashi(k, m, 6)), lumA: 0.5, lumB: 1))
        }
    }
    for o in s.objs where o.backdrop == nil { o.backdrop = night ? hex(0x030408) : hex(0x060609) }
    let g = Grid(COLS, ROWS)
    render(s, g)
    let skyN: [(Float, V3)] = [(0, hex(0x020309)), (0.4, hex(0x050A18)), (0.5, hex(0x0A1124)), (0.58, hex(0x04060C)), (1, hex(0x020304))]
    let skyD: [(Float, V3)] = [(0, hex(0x04060E)), (0.25, hex(0x080E1E)), (0.38, hex(0x121A30)), (0.45, hex(0x22222E)), (0.5, hex(0x30262A)), (0.56, hex(0x0A0909)), (1, hex(0x050505))]
    composite(g, sky: night ? skyN : skyD, path: outDir + (night ? "/philmont-night.png" : "/philmont.png"))
}


switch which {
case "heroes": heroes()
case "jungle": jungle(night: false)
case "philmont": philmont(night: false)
case "philmont-night": philmont(night: true)
case "jungle-night": jungle(night: true)
default: print("unknown scene", which)
}
