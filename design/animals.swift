// The six heroes as SDF bodies + threads + dots, each with its own cell shader.
import Foundation

typealias Built = (obj: Obj, threads: [Thread], dots: [Dot])

func place(_ o: Obj, _ pos: V3, _ yaw: Float, _ scale: Float) { o.pos = pos; o.yaw = yaw; o.scale = scale }

// MARK: Bengal tiger ----------------------------------------------------------------
enum TG { static let torso = 1, head = 2, ruff = 3, muzzle = 4, ear = 5, fore = 6, hind = 7, tail = 8, paw = 9 }
let T_ORANGE = hex(0xE8892C), T_WHITE = hex(0xEDE6D4), T_STRIPE = hex(0x70240A), T_EAR = hex(0x3A2418)

func tiger(id: Int, pos: V3, yaw: Float, scale: Float = 1, pool: Bool) -> Built {
    let hx: Float = pool ? 1.0 : 1.02, hy: Float = pool ? 1.08 : 0.72
    var p: [Prim] = []
    p.append(ell(V3(0, 0.7, 0), V3(0.58, 0.22, 0.23), TG.torso))
    p.append(ell(V3(0.36, 0.66, 0), V3(0.3, 0.28, 0.25), TG.torso, k: 0.12))
    p.append(ell(V3(-0.42, 0.72, 0), V3(0.3, 0.26, 0.23), TG.torso, k: 0.12))
    p.append(ell(V3(0.4, 0.92, 0), V3(0.15, 0.08, 0.15), TG.torso, k: 0.1))
    p.append(ell(V3(-0.2, 0.5, 0), V3(0.32, 0.12, 0.2), TG.torso, k: 0.12))   // belly flap
    p.append(cone(V3(0.5, 0.78, 0), V3(hx - 0.12, hy + 0.02, 0), 0.2, 0.16, TG.torso, k: 0.1))
    p.append(ell(V3(hx, hy, 0), V3(0.2, 0.18, 0.19), TG.head, k: 0.06))
    for s: Float in [-1, 1] { p.append(ell(V3(hx - 0.06, hy - 0.08, s * 0.13), V3(0.14, 0.14, 0.09), TG.ruff, k: 0.05)) }
    p.append(ell(V3(hx + 0.15, hy - 0.06, 0), V3(0.11, 0.08, 0.1), TG.muzzle, k: 0.07))
    for s: Float in [-1, 1] { p.append(ell(V3(hx - 0.07, hy + 0.15, s * 0.12), V3(0.035, 0.065, 0.06), TG.ear, k: 0.025)) }
    // legs: (shoulder/hip, elbow/knee, wrist/hock, paw)
    let fore: [[V3]] = [[V3(0.4, 0.62, 0.13), V3(0.36, 0.32, 0.14), V3(0.47, 0.12, 0.14), V3(0.53, 0.05, 0.14)],
                        [V3(0.36, 0.62, -0.13), V3(0.3, 0.32, -0.14), V3(0.21, 0.12, -0.14), V3(0.25, 0.05, -0.14)]]
    let hind: [[V3]] = [[V3(-0.45, 0.66, 0.13), V3(-0.3, 0.4, 0.15), V3(-0.5, 0.2, 0.14), V3(-0.44, 0.05, 0.14)],
                        [V3(-0.45, 0.66, -0.13), V3(-0.4, 0.4, -0.15), V3(-0.66, 0.22, -0.14), V3(-0.62, 0.05, -0.14)]]
    for l in fore {
        p.append(cone(l[0], l[1], 0.15, 0.1, TG.fore, k: 0.06)); p.append(cone(l[1], l[2], 0.095, 0.075, TG.fore, k: 0.04))
        p.append(ell(l[3] + V3(0.03, 0, 0), V3(0.1, 0.05, 0.08), TG.paw, k: 0.04))
    }
    for l in hind {
        p.append(cone(l[0], l[1], 0.18, 0.1, TG.hind, k: 0.08)); p.append(cone(l[1], l[2], 0.085, 0.06, TG.hind, k: 0.03))
        p.append(cone(l[2], l[3], 0.06, 0.06, TG.hind, k: 0.03)); p.append(ell(l[3] + V3(0.04, 0, 0), V3(0.09, 0.045, 0.075), TG.paw, k: 0.03))
    }
    let tailPts: [V3] = pool
        ? [V3(-0.62, 0.72, 0), V3(-0.9, 0.62, 0.05), V3(-1.2, 0.6, 0.12), V3(-1.45, 0.64, 0.12), V3(-1.58, 0.76, 0.08)]
        : [V3(-0.62, 0.76, 0), V3(-0.85, 0.62, 0), V3(-1.02, 0.42, 0), V3(-1.2, 0.28, 0.02), V3(-1.38, 0.3, 0.04), V3(-1.48, 0.42, 0.04)]
    p += chain(tailPts, 0.065, 0.042, TG.tail, k: 0.03)
    let o = Obj(id) { h, rim in tigerShade(h, rim, hx: hx, hy: hy, yaw: yaw) }
    o.prims = p; place(o, pos, yaw, scale)
    var th: [Thread] = [], dots: [Dot] = []
    for s: Float in [-1, 1] {
        let root = V3(hx + 0.2, hy - 0.07, s * 0.08)
        for k in 0..<4 {
            let a = Float(k) * 0.12 - 0.15
            let tip = root + V3(0.16 + 0.04 * Float(k % 2), a, s * 0.14)
            th.append(Thread(pts: [o.toWorld(root), o.toWorld(tip)], color: T_WHITE * 0.8, oid: id, lumA: 0.9, lumB: 0.35))
        }
        dots.append(Dot(p: o.toWorld(V3(hx + 0.115, hy + 0.035, s * 0.105)), glyph: ch("o"), color: hex(0xF2C443), bias: 0.06))
        dots.append(Dot(p: o.toWorld(V3(hx - 0.11, hy + 0.15, s * 0.12)), glyph: ch("o"), color: T_WHITE, bias: 0.05))
    }
    dots.append(Dot(p: o.toWorld(V3(hx + 0.255, hy - 0.035, 0)), glyph: ch("v"), color: hex(0xC97A6A), bias: 0.06))
    return (o, th, dots)
}

func tigerShade(_ h: Hit, _ rim: Rim, hx: Float, hy: Float, yaw: Float) -> (UInt8, V3)? {
    let q = h.lp
    var base = T_ORANGE
    var stripe = false
    var tan = V3(0, 1, 0)
    switch h.part {
    case TG.torso:
        if q.y < 0.47 + 0.03 * sin(q.x * 9) && q.x < 0.75 { base = T_WHITE }
        let u = q.x * 5.2 + 0.8 * (q.y - 0.7) + 0.3 * sin(q.y * 9 + q.x * 4) + 0.4 * vnoise(q.x * 3 + 10, q.y * 3)
        let idx = Int(floor(u)); let f = fract(u)
        let dudy: Float = 0.8 + 0.3 * 9 * cos(q.y * 9 + q.x * 4)
        if f < 0.24 + 0.14 * hashi(idx, 3) && q.y > 0.46 + 0.18 * hashi(idx, 7) && vnoise(q.y * 7, Float(idx) * 3.1) > 0.2 && q.x < 0.6 {
            stripe = true; tan = V3(-dudy, 5.2, 0)
        }
    case TG.head:
        if len(V3(q.x - (hx + 0.1), q.y - (hy + 0.06), abs(q.z) - 0.085)) < 0.045 { base = T_WHITE }
        let u = (q.y - hy) * 22 - abs(q.z) * 4
        if fract(u) < 0.28 && q.y > hy + 0.03 && q.x < hx + 0.09 && abs(q.z) < 0.12 { stripe = true; tan = V3(0, 0.2, 1) }
    case TG.ruff:
        base = T_WHITE
        let u = (q.x - hx) * 15 - (q.y - hy) * 12
        if fract(u) < 0.3 && q.y > hy - 0.15 { stripe = true; tan = V3(12, 15, 0) }
    case TG.muzzle:
        if q.y < hy - 0.035 || abs(q.z) > 0.05 { base = T_WHITE }
    case TG.ear:
        base = T_EAR
    case TG.fore, TG.hind:
        if q.y < 0.22 { base = mixv(T_ORANGE, T_WHITE, 0.45) }
        let u = q.y * 8 + q.x * 2
        if fract(u) < 0.28 && q.y > 0.24 && hashi(Int(floor(u)), h.part) > 0.3 { stripe = true; tan = V3(1, -0.15, 0) }
    case TG.paw:
        base = mixv(T_ORANGE, T_WHITE, 0.6)
    case TG.tail:
        let u = -q.x * 6
        if fract(u) < 0.36 { stripe = true; tan = V3(0, 1, 0) }
        if q.x < -1.36 { stripe = true }
    default: break
    }
    if rim.edge { return rimCell(rim, base, h) }
    if stripe {
        return (screenStroke(h.p, rotY(tan, yaw)), T_STRIPE * (0.6 + 0.7 * h.lum))
    }
    return (rampG(FUR, h.lum), lit(base, h))
}

// MARK: American black bear ---------------------------------------------------------
enum BR { static let body = 1, head = 2, muzzle = 3, ear = 4, limb = 5, paw = 6 }
let B_FUR = hex(0x34363E), B_MUZ = hex(0xC89A64), B_RIM = hex(0xA4B4D0)

func bear(id: Int, pos: V3, yaw: Float, scale: Float = 1, standing: Bool) -> Built {
    var p: [Prim] = []
    var eye: [V3] = [], nose: V3, claws: [V3] = []
    if !standing {
        p.append(ell(V3(0, 0.68, 0), V3(0.46, 0.25, 0.27), BR.body))
        p.append(ell(V3(0.3, 0.62, 0), V3(0.25, 0.26, 0.25), BR.body, k: 0.14))
        p.append(ell(V3(-0.36, 0.72, 0), V3(0.28, 0.28, 0.28), BR.body, k: 0.14))
        p.append(cone(V3(0.42, 0.66, 0), V3(0.7, 0.58, 0), 0.19, 0.14, BR.body, k: 0.1))
        p.append(ell(V3(0.8, 0.57, 0), V3(0.19, 0.175, 0.175), BR.head, k: 0.05))
        p.append(cone(V3(0.9, 0.55, 0), V3(1.1, 0.48, 0), 0.1, 0.06, BR.muzzle, k: 0.05))
        for s: Float in [-1, 1] { p.append(ell(V3(0.72, 0.77, s * 0.11), V3(0.035, 0.08, 0.07), BR.ear, k: 0.02)) }
        let legs: [[V3]] = [[V3(0.35, 0.5, 0.15), V3(0.38, 0.24, 0.16), V3(0.39, 0.05, 0.16)],
                            [V3(0.25, 0.5, -0.15), V3(0.22, 0.22, -0.16), V3(0.16, 0.05, -0.16)],
                            [V3(-0.38, 0.5, 0.15), V3(-0.3, 0.25, 0.16), V3(-0.38, 0.05, 0.16)],
                            [V3(-0.42, 0.5, -0.15), V3(-0.48, 0.25, -0.16), V3(-0.44, 0.05, -0.16)]]
        for (k, l) in legs.enumerated() {
            p.append(cone(l[0], l[1], k < 2 ? 0.14 : 0.17, 0.11, BR.limb, k: 0.08))
            p.append(cone(l[1], l[2], 0.105, 0.09, BR.limb, k: 0.04))
            p.append(ell(l[2] + V3(0.05, -0.005, 0), V3(0.11, 0.045, 0.085), BR.paw, k: 0.04))
            if k == 0 { for c in 0..<3 { claws.append(l[2] + V3(0.16, -0.03, 0.04 * Float(c - 1))) } }
        }
        p.append(ell(V3(-0.64, 0.8, 0), V3(0.045, 0.04, 0.035), BR.body, k: 0.03))
        eye = [V3(0.93, 0.62, 0.1), V3(0.93, 0.62, -0.1)]; nose = V3(1.15, 0.49, 0)
    } else {
        for s: Float in [-1, 1] {
            p.append(ell(V3(0.08, 0.045, s * 0.15), V3(0.13, 0.045, 0.085), BR.paw, k: 0.03))
            p.append(cone(V3(0, 0.08, s * 0.15), V3(0.03, 0.4, s * 0.16), 0.09, 0.12, BR.limb, k: 0.04))
            p.append(cone(V3(0.03, 0.4, s * 0.16), V3(-0.02, 0.66, s * 0.13), 0.13, 0.19, BR.limb, k: 0.08))
        }
        p.append(ell(V3(-0.06, 0.74, 0), V3(0.24, 0.26, 0.27), BR.body, k: 0.12))
        p.append(ell(V3(0.0, 1.05, 0), V3(0.26, 0.37, 0.27), BR.body, k: 0.15))
        p.append(ell(V3(0.06, 1.3, 0), V3(0.24, 0.21, 0.26), BR.body, k: 0.12))
        p.append(cone(V3(0.07, 1.42, 0), V3(0.13, 1.6, 0), 0.17, 0.14, BR.body, k: 0.08))
        p.append(ell(V3(0.16, 1.66, 0), V3(0.19, 0.175, 0.175), BR.head, fwd: V3(1, 0.5, 0), up: V3(0, 1, 0)))
        p.append(cone(V3(0.26, 1.7, 0), V3(0.42, 1.82, 0), 0.1, 0.06, BR.muzzle, k: 0.05))
        for s: Float in [-1, 1] { p.append(ell(V3(0.05, 1.83, s * 0.11), V3(0.035, 0.08, 0.07), BR.ear, k: 0.02)) }
        for s: Float in [-1, 1] {
            let sh = V3(0.1, 1.38, s * 0.2), el = V3(0.32, 1.26, s * 0.23), wr = V3(0.46, 1.36, s * 0.2)
            p.append(cone(sh, el, 0.12, 0.09, BR.limb, k: 0.07)); p.append(cone(el, wr, 0.09, 0.075, BR.limb, k: 0.03))
            p.append(ell(wr + V3(0.04, -0.07, 0), V3(0.06, 0.085, 0.07), BR.paw, k: 0.03, fwd: V3(1, -0.4, 0)))
            if s > 0 { for c in 0..<3 { claws.append(wr + V3(0.08, -0.16, 0.035 * Float(c - 1))) } }
        }
        p.append(ell(V3(-0.29, 0.66, 0), V3(0.04, 0.045, 0.035), BR.body, k: 0.03))
        eye = [V3(0.27, 1.76, 0.1), V3(0.27, 1.76, -0.1)]; nose = V3(0.455, 1.845, 0)
    }
    let o = Obj(id) { h, rim in
        if h.part == BR.muzzle {
            if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: true), B_MUZ * (0.7 + 0.4 * h.lum)) }
            return (rampG(FUR, 0.3 + 0.7 * h.lum), B_MUZ * (0.5 + 0.6 * h.lum))
        }
        if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: true), B_RIM * (0.65 + 0.45 * h.lum)) }
        let sheen = pow(h.lum, 2.2) * 0.6
        return (rampG(FURD, h.lum * 0.85), mixv(B_FUR * 1.2, B_RIM, sheen))
    }
    o.prims = p; place(o, pos, yaw, scale)
    var dots: [Dot] = eye.map { Dot(p: o.toWorld($0), glyph: ch("o"), color: hex(0xD9C49A), bias: 0.05) }
    dots.append(Dot(p: o.toWorld(nose), glyph: ch("@"), color: hex(0x22242A), bias: 0.06))
    dots += claws.map { Dot(p: o.toWorld($0), glyph: ch(","), color: hex(0xCFC6B8), bias: 0.08) }
    return (o, [], dots)
}

// MARK: Hanuman langur --------------------------------------------------------------
enum LG { static let body = 1, head = 2, face = 3, limb = 4, hand = 5, tail = 6 }
let L_FUR = hex(0xBDB7A6), L_FACE = hex(0x4A423E)

func langur(id: Int, pos: V3, yaw: Float, scale: Float = 1) -> Built {
    var p: [Prim] = []
    p.append(ell(V3(0, 0.12, 0), V3(0.13, 0.11, 0.12), LG.body))
    p.append(cone(V3(0, 0.16, 0), V3(0.05, 0.42, 0), 0.13, 0.11, LG.body, k: 0.08))
    p.append(ell(V3(0.09, 0.56, 0), V3(0.085, 0.09, 0.085), LG.head, k: 0.05))
    p.append(ell(V3(0.07, 0.62, 0), V3(0.07, 0.04, 0.07), LG.head, k: 0.03))    // crown fur
    p.append(ell(V3(0.155, 0.535, 0), V3(0.05, 0.065, 0.058), LG.face, k: 0.02))
    p.append(ell(V3(0.165, 0.585, 0), V3(0.035, 0.018, 0.065), LG.face, k: 0.01)) // brow ridge
    for s: Float in [-1, 1] {
        p.append(cone(V3(0.06, 0.42, s * 0.09), V3(0.13, 0.24, s * 0.1), 0.045, 0.035, LG.limb, k: 0.04))
        p.append(cone(V3(0.13, 0.24, s * 0.1), V3(0.17, 0.05, s * 0.08), 0.035, 0.03, LG.limb, k: 0.02))
        p.append(ell(V3(0.18, 0.03, s * 0.08), V3(0.035, 0.03, 0.03), LG.hand, k: 0.01))
        p.append(cone(V3(0.03, 0.1, s * 0.08), V3(0.2, 0.2, s * 0.1), 0.06, 0.04, LG.limb, k: 0.04))
        p.append(cone(V3(0.2, 0.2, s * 0.1), V3(0.19, 0.02, s * 0.07), 0.04, 0.03, LG.limb, k: 0.02))
        p.append(ell(V3(0.21, 0.0, s * 0.07), V3(0.045, 0.02, 0.03), LG.hand, k: 0.01))
    }
    let tail = [V3(-0.11, 0.06, 0), V3(-0.18, -0.12, 0.01), V3(-0.21, -0.4, 0.02), V3(-0.18, -0.7, 0.03), V3(-0.11, -0.9, 0.03), V3(-0.02, -0.96, 0.02), V3(0.04, -0.9, 0.0)]
    p += chain(tail, 0.03, 0.022, LG.tail, k: 0.02)
    let o = Obj(id) { h, rim in
        var base = L_FUR; var ramp = FUR
        if h.part == LG.face || h.part == LG.hand { base = L_FACE; ramp = Array("=#".utf8) }
        if rim.edge { return rimCell(rim, h.part == LG.face ? L_FACE * 1.5 : base, h) }
        return (rampG(ramp, h.lum), lit(base, h))
    }
    o.prims = p; place(o, pos, yaw, scale)
    let th = [Thread(pts: tail.map { o.toWorld($0) }, color: L_FUR * 0.75, oid: id)]
    let dots = [Dot(p: o.toWorld(V3(0.2, 0.56, 0.03)), glyph: ch("."), color: hex(0xD8B070), bias: 0.04)]
    return (o, th, dots)
}

// MARK: Indian paradise flycatcher (white male) -------------------------------------
enum FC { static let body = 1, head = 2, crest = 3, bill = 4, wing = 5, tail = 6 }
let F_WHITE = hex(0xF0EFE8), F_HEAD = hex(0x4A5878)

func flycatcher(id: Int, pos: V3, yaw: Float, scale: Float = 1, sway: Float = 0) -> Built {
    var p: [Prim] = []
    p.append(ell(V3(0, 0.06, 0), V3(0.055, 0.038, 0.034), FC.body, fwd: V3(1, 0.55, 0)))
    p.append(ell(V3(0.045, 0.115, 0), V3(0.032, 0.03, 0.028), FC.head, k: 0.015))
    p.append(cone(V3(0.03, 0.135, 0), V3(-0.005, 0.172, 0), 0.016, 0.004, FC.crest, k: 0.01))
    p.append(cone(V3(0.07, 0.113, 0), V3(0.1, 0.108, 0), 0.008, 0.002, FC.bill))
    p.append(ell(V3(-0.018, 0.068, 0.026), V3(0.05, 0.02, 0.008), FC.wing, k: 0.005, fwd: V3(1, 0.4, 0)))
    p.append(cone(V3(-0.045, 0.04, 0), V3(-0.085, 0.015, 0), 0.016, 0.01, FC.tail, k: 0.01))
    let o = Obj(id) { h, rim in
        var base = F_WHITE; var ramp = FEATHER
        if h.part == FC.head || h.part == FC.crest { base = F_HEAD; ramp = Array(":=oO@".utf8) }
        if h.part == FC.bill { base = hex(0x7FA0D0) }
        if h.part == FC.wing && h.lp.x < -0.04 { if !rim.edge { return (ch("="), F_HEAD * (0.6 + 0.6 * h.lum)) } }
        if rim.edge { return rimCell(rim, base, h) }
        return (rampG(ramp, 0.25 + 0.75 * h.lum), lit(base, h, floor: 0.65, k: 0.6))
    }
    o.prims = p; place(o, pos, yaw, scale)
    var th: [Thread] = []
    for k in 0..<2 {
        var pts: [V3] = []
        for j in 0...14 {
            let s = Float(j) / 14
            pts.append(V3(-0.085 - 0.12 * s - 0.02 * Float(k), 0.015 - 0.36 * s, 0.006 * Float(k)
                          + 0.03 * sin(s * 5 + sway + Float(k)) * s))
            pts[pts.count - 1].x += 0.04 * sin(s * 4.2 + sway + 1.3 * Float(k)) * s
        }
        th.append(Thread(pts: pts.map { o.toWorld($0) }, color: F_WHITE, oid: id, lumA: 0.9, lumB: 0.55))
    }
    th.append(Thread(pts: [o.toWorld(V3(0.0, 0.03, 0.01)), o.toWorld(V3(0.005, 0.0, 0.01))], color: hex(0x6A6A70), oid: id))
    let dots = [Dot(p: o.toWorld(V3(0.066, 0.122, 0.022)), glyph: ch("o"), color: hex(0x74A8E8), bias: 0.02)]
    return (o, th, dots)
}

// MARK: Abert's squirrel (clinging head-up on a trunk; trunk surface at local x = 0) ---
enum SQ { static let body = 1, head = 2, ear = 3, limb = 4, tail = 5 }
let S_GREY = hex(0x9A9DA4), S_RUF = hex(0xB65C2C), S_WHITE = hex(0xE4E4DE)

func squirrel(id: Int, pos: V3, yaw: Float, scale: Float = 1) -> Built {
    var p: [Prim] = []
    p.append(ell(V3(0.06, 0.0, 0), V3(0.05, 0.11, 0.05), SQ.body))
    p.append(ell(V3(0.065, -0.075, 0), V3(0.06, 0.06, 0.055), SQ.body, k: 0.04))
    p.append(ell(V3(0.065, 0.145, 0), V3(0.04, 0.048, 0.04), SQ.head, k: 0.03))
    p.append(cone(V3(0.065, 0.16, 0), V3(0.058, 0.215, 0), 0.03, 0.014, SQ.head, k: 0.02))
    for s: Float in [-1, 1] {
        p.append(cone(V3(0.075, 0.17, s * 0.022), V3(0.1, 0.205, s * 0.028), 0.012, 0.006, SQ.ear, k: 0.008))
        p.append(cone(V3(0.05, 0.08, s * 0.035), V3(0.012, 0.12, s * 0.04), 0.016, 0.012, SQ.limb, k: 0.015))
        p.append(cone(V3(0.06, -0.09, s * 0.045), V3(0.012, -0.05, s * 0.05), 0.022, 0.014, SQ.limb, k: 0.02))
    }
    let tail = [V3(0.09, -0.12, 0), V3(0.15, -0.15, -0.01), V3(0.2, -0.08, -0.02), V3(0.22, 0.03, -0.02), V3(0.23, 0.11, -0.02), V3(0.27, 0.17, -0.02)]
    p += chain(tail, 0.035, 0.068, SQ.tail, k: 0.035)
    let o = Obj(id) { h, rim in
        let q = h.lp
        var base = S_GREY
        if h.part == SQ.body || h.part == SQ.head {
            if q.x > 0.095 + 0.006 * sin(q.y * 30) && q.y < 0.13 && q.y > -0.06 { // back stripe as a mark
                if rim.edge { return rimCell(rim, S_RUF, h) }
                return (ch("%"), S_RUF * (0.55 + 0.6 * h.lum))
            }
            if q.x < 0.032 && q.y < 0.1 { base = S_WHITE }
        }
        if h.part == SQ.ear { base = hex(0x6E6E76) }
        if h.part == SQ.tail {
            if rim.edge { return (rimGlyph(rim.gx, rim.gy, round: true), S_WHITE * (0.5 + 0.5 * h.lum)) }
            return (rampG(Array(".:;=+x".utf8), h.lum), lit(S_GREY, h))
        }
        if rim.edge { return rimCell(rim, base, h) }
        return (rampG(FUR, h.lum), lit(base, h))
    }
    o.prims = p; place(o, pos, yaw, scale)
    var th: [Thread] = []
    for s: Float in [-1, 1] {
        let tip = V3(0.1, 0.205, s * 0.028)
        for k in 0..<3 {
            let d = V3(0.018 * Float(k - 1), 0.055, s * 0.012 * Float(k))
            th.append(Thread(pts: [o.toWorld(tip), o.toWorld(tip + d)], color: hex(0xC8C8D0), oid: id))
        }
    }
    let dots = [Dot(p: o.toWorld(V3(0.085, 0.165, 0.03)), glyph: ch("o"), color: hex(0xE8E8E8), bias: 0.02)]
    return (o, th, dots)
}

// MARK: Steller's jay (scolding, crest up) -------------------------------------------
enum JY { static let body = 1, head = 2, crest = 3, bill = 4, wing = 5, tail = 6 }
let J_BLUE = hex(0x3C74F0), J_HEAD = hex(0x3E4658), J_BAR = hex(0x9CC4FF)

func jay(id: Int, pos: V3, yaw: Float, scale: Float = 1) -> Built {
    var p: [Prim] = []
    p.append(ell(V3(0, 0.09, 0), V3(0.075, 0.05, 0.045), JY.body, fwd: V3(1, 0.6, 0)))
    p.append(ell(V3(0.06, 0.17, 0), V3(0.036, 0.034, 0.031), JY.head, k: 0.02))
    p.append(cone(V3(0.045, 0.19, 0), V3(-0.015, 0.295, 0), 0.026, 0.006, JY.crest, k: 0.015))
    p.append(cone(V3(0.09, 0.175, 0), V3(0.128, 0.172, 0), 0.009, 0.002, JY.bill))
    p.append(cone(V3(0.09, 0.163, 0), V3(0.122, 0.146, 0), 0.007, 0.002, JY.bill))
    p.append(ell(V3(-0.025, 0.085, 0.036), V3(0.07, 0.03, 0.012), JY.wing, k: 0.008, fwd: V3(1, 0.45, 0)))
    p.append(ell(V3(-0.12, 0.0, 0), V3(0.085, 0.03, 0.012), JY.tail, k: 0.015, fwd: V3(1, 0.8, 0)))
    let o = Obj(id) { h, rim in
        let q = h.lp
        var base = J_BLUE
        if h.part == JY.head || h.part == JY.crest || (h.part == JY.body && q.y > 0.12) { base = J_HEAD }
        if h.part == JY.bill { base = hex(0x55565C) }
        if h.part == JY.head && q.x > 0.07 && q.y > 0.175 && !rim.edge { return (ch("|"), J_BAR * (0.6 + 0.5 * h.lum)) }
        if (h.part == JY.wing || h.part == JY.tail) && fract(q.x * 55) < 0.3 && !rim.edge {
            return (ch("="), hex(0x0E1A44) * 2.2 * (0.5 + 0.5 * h.lum))
        }
        if rim.edge { return rimCell(rim, base * (base.x < 0.3 && base.z > 0.3 ? 1.0 : 1.3), h) }
        return (rampG(FEATHER, 0.2 + 0.8 * h.lum), base * (0.55 + 0.6 * h.lum))
    }
    o.prims = p; place(o, pos, yaw, scale)
    let th = [Thread(pts: [o.toWorld(V3(0.0, 0.05, 0.015)), o.toWorld(V3(0.01, 0.0, 0.015))], color: hex(0x50525A), oid: id)]
    let dots = [Dot(p: o.toWorld(V3(0.082, 0.18, 0.026)), glyph: ch("."), color: hex(0xD8E0F0), bias: 0.02)]
    return (o, th, dots)
}
