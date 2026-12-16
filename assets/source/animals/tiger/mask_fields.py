"""The tiger's mask, as functions of a surface point: position P, normal N, part name, cap flag (numpy arrays).

Red: bold stripes, hard-edged. Green: the big pale areas, hard-edged. Blue: eye 255, nose 170, lip line 85.
Evaluated per texel of the final mesh (build_mesh.py), so edges are crisp and each mark sits only on its own part.
"""
import numpy as np
import spec


def seg_param(p, a, b):
    a = np.asarray(a, float); b = np.asarray(b, float); d = b - a; L = np.linalg.norm(d); d = d / L
    t = (p - a) @ d
    perp = p - a - np.outer(t, d)
    return t / L, np.linalg.norm(perp, axis=1)


def bone(n):
    return spec.BONES[n][0], spec.BONES[n][1]


# flank stripes, few and irregular (owner pass, 2026-12-15): each is a dict of
#   y0 (y at the spine), sl (slant per radian of phi), pst/pend (start/end angle down from the spine),
#   w (half width at the spine: 5-8 cm marks), wob (wobble amplitude, frequency),
#   fork (angle where a branch leaves, branch slant, branch end, branch width share) or None,
#   gap (phi range where the stripe is broken) or None
STRIPES = [
    dict(y0=-0.300, sl=0.04, pst=0.30, pend=1.10, w=0.025, wob=(0.010, 3.1), fork=None, gap=None),                 # shoulder, short
    dict(y0=-0.150, sl=0.08, pst=0.00, pend=1.55, w=0.030, wob=(0.018, 2.2), fork=None, gap=(0.92, 1.10)),         # broken
    dict(y0=0.010, sl=0.11, pst=0.00, pend=1.72, w=0.038, wob=(0.022, 1.7), fork=(0.95, -0.07, 1.50, 0.6), gap=None),   # long, forks forward
    dict(y0=0.165, sl=0.05, pst=0.00, pend=1.40, w=0.016, wob=(0.012, 2.8), fork=None, gap=None),                  # doubled pair, front
    dict(y0=0.225, sl=0.06, pst=0.10, pend=1.05, w=0.015, wob=(0.012, 2.8), fork=None, gap=None),                  # doubled pair, back
    dict(y0=0.360, sl=0.03, pst=0.00, pend=1.75, w=0.040, wob=(0.025, 1.4), fork=None, gap=None),                  # the boldest
    dict(y0=0.500, sl=0.13, pst=0.00, pend=1.25, w=0.028, wob=(0.010, 3.4), fork=None, gap=None),                  # short, steep
    dict(y0=0.610, sl=-0.03, pst=0.00, pend=1.60, w=0.034, wob=(0.018, 2.0), fork=(0.85, -0.09, 1.35, 0.55), gap=None),  # forks forward
    dict(y0=0.765, sl=-0.09, pst=0.00, pend=1.00, w=0.027, wob=(0.012, 2.6), fork=None, gap=(0.50, 0.62)),         # rump, broken
    dict(y0=0.875, sl=-0.12, pst=0.05, pend=0.75, w=0.021, wob=(0.008, 3.0), fork=None, gap=None),                 # rump, short
]
TAIL_RINGS = [0.18, 0.31, 0.43, 0.54, 0.64, 0.73, 0.81]


# eye shape: half width along the eye, half height, the rim's outer edge as a multiple of the almond, the slant
EYE_HW, EYE_HH, EYE_RIM, EYE_SLANT = 0.034, 0.019, 1.45, 0.12


def eye_frame(P, e):
    """The eye at spec point `e` in its own frame: along the eye (outward and back), up, and out of the face.
    Returns (r, inside, ring, above, below): r the almond radius (1 at the iris edge), the iris, the dark rim, and the
    pale patches above and below."""
    e = np.asarray(e, float); sx = 1.0 if e[0] >= 0 else -1.0
    nrm = np.array((0.45 * sx, -0.85, 0.25)); nrm /= np.linalg.norm(nrm)
    h = np.array((0.85 * sx, 0.45, 0.0)); h -= nrm * (h @ nrm); h /= np.linalg.norm(h)
    v = np.cross(nrm, h) * sx; v /= np.linalg.norm(v)
    if v[2] < 0:
        v = -v
    d = P - e
    dh, dv, dn = d @ h, d @ v, d @ nrm
    dv = dv - EYE_SLANT * dh                          # the outer corner sits higher
    r = np.sqrt((dh / EYE_HW) ** 2 + (dv / EYE_HH) ** 2)
    near = np.abs(dn) < 0.03
    inside = near & (r < 1)
    ring = near & (r >= 1) & (r < EYE_RIM)
    rr = EYE_RIM * EYE_HH
    above = near & ~inside & ~ring & (np.abs(dh) < 1.25 * EYE_HW) & (dv > 0) & (dv < rr + 0.024)
    below = near & ~inside & ~ring & (np.abs(dh) < 1.1 * EYE_HW) & (dv < 0) & (dv > -(rr + 0.018))
    return r, inside, ring, above, below


def fields(P, N, part, cap):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    AX = np.abs(X)
    sgn = np.where(X >= 0, 1.0, -1.0)
    red = np.full(n, -1.0)
    is_ = {k: part == k for k in spec.PARTS}
    legF = is_["leg.FL"] | is_["leg.FR"]
    legB = is_["leg.BL"] | is_["leg.BR"]

    def mark(sel, f):
        nonlocal red
        red = np.where(sel, np.maximum(red, f), red)

    # flank and shoulder: bands round the body, by the angle phi down from the spine
    zc = 0.62 + 0.05 * np.clip((0.2 - Y) / 0.6, 0, 1)
    phi = np.arctan2(AX, Z - zc)
    body = is_["body"]
    def width(ph, pst, pend, w):
        u = np.clip((ph - pst) / (pend - pst), 0, 1)
        taper = (1 - u) ** 0.75                                  # widest at the spine, thinning down the side
        tip = np.sqrt(np.clip((pend - ph) / 0.15, 0, 1))         # rounded lower end
        top = np.sqrt(np.clip((ph - pst) / 0.10, 0, 1)) if pst > 0 else 1.0
        return w * (0.18 + 0.82 * taper) * tip * top * (ph > pst - 0.02) * (ph < pend)

    flank = body & (Y > -0.42) & ~((Y > 0.6) & (Z < 0.75) & (AX > 0.09))   # the haunch keeps its own arcs
    for k, S in enumerate(STRIPES):
        y0s = S["y0"] + 0.02 * np.tanh(X / 0.06) * (1 if k % 2 else -1)   # the two sides differ, joined over the spine
        a, f = S["wob"]
        yc = y0s + S["sl"] * phi + a * np.sin(f * phi + 7 * S["y0"])
        ww = width(phi, S["pst"], S["pend"], S["w"])
        if S["gap"]:
            g0, g1 = S["gap"]
            ww = np.where((phi > g0) & (phi < g1), -1.0, ww)
        mark(flank, ww - np.abs(Y - yc))
        if S["fork"]:
            pf, slb, pendb, share = S["fork"]
            ycf = y0s + S["sl"] * pf + a * np.sin(f * pf + 7 * S["y0"])
            ycb = ycf + slb * (phi - pf)
            wb = S["w"] * share * np.sqrt(np.clip((phi - pf) / 0.12, 0, 1)) * np.clip(1 - (phi - pf) / (pendb - pf), 0, 1) ** 0.6
            mark(flank & (phi > pf) & (phi < pendb), wb - np.abs(Y - ycb))
    # neck: two stripes down the side from the nape
    for (y0, w, pend) in ((-0.47, 0.024, 1.25), (-0.585, 0.020, 1.05)):
        yc = y0 + 0.06 * phi
        mark(body & (Y < -0.36) & (Z > 0.62) & (phi < pend), w * (0.6 + 0.4 * np.clip(1 - (phi / pend) ** 2, 0, 1)) - np.abs(Y - yc))
    # haunch and thigh: arcs round the hip, open to the front
    r = np.hypot(Y - 0.60, Z - 0.80)
    haunch = (legB | (body & (Z < 0.75))) & (Y > 0.6) & (AX > 0.09)
    for (r0, w) in ((0.21, 0.022), (0.29, 0.024), (0.37, 0.022)):
        mark(haunch, w - np.abs(r - r0))
    # hind shins: two bars on the back
    for s, sx in (("L", 1), ("R", -1)):
        a, b = bone(f"leg.B{s}.1")
        t, d = seg_param(P, a, b)
        sel = is_[f"leg.B{s}"] & (N[:, 1] > 0.0) & (t > 0.2) & (t < 1.0) & (Z < 0.5)
        for (t0, w) in ((0.45, 0.020), (0.80, 0.018)):
            mark(sel, w - np.abs((t - t0) * 0.34))
    # fore legs: two bars on the back and inner side of the forearm
    for s, sx in (("L", 1), ("R", -1)):
        a, b = bone(f"leg.F{s}.2")
        t, d = seg_param(P, a, b)
        sel = is_[f"leg.F{s}"] & ((N[:, 1] > 0.2) | (N[:, 0] * sx < -0.3)) & (t > 0) & (t < 0.7)
        for (t0, w) in ((0.15, 0.018), (0.45, 0.017)):
            mark(sel, w - np.abs((t - t0) * 0.34))
    # tail: rings, and a black tip
    s_tail = np.full(n, 9.0); best = np.full(n, 9.0); acc = 0.0
    for i in range(6):
        a, b = bone(f"tail.{i}")
        L = float(np.linalg.norm(np.subtract(b, a)))
        t, d = seg_param(P, a, b)
        tc = np.clip(t, 0, 1)
        dd = np.linalg.norm(P - (np.asarray(a) + np.outer(tc, np.subtract(b, a))), axis=1)
        take = dd < best
        best = np.where(take, dd, best); s_tail = np.where(take, acc + tc * L, s_tail)
        acc += L
    tail = is_["tail"]
    for k, r0 in enumerate(TAIL_RINGS):
        mark(tail, 0.024 + 0.006 * k / len(TAIL_RINGS) - np.abs(s_tail - r0))
    mark(tail, s_tail - 0.875)
    # head (owner pass, 2026-12-15): forehead bars, a dark line back from each eye, two bold bars on each cheek,
    # the dark lower-lip edge
    head = is_["head"]
    jaw = is_["jaw"]
    Pyz = np.stack([np.zeros(n), Y, Z], 1)
    top = head & (Z > 1.045) & (N[:, 2] > 0.15) & (Y > -0.885) & (Y < -0.69)
    v = np.clip((Y + 0.885) / 0.195, 0, 1)                       # 0 at the brow, 1 back on the crown
    # centre bar, then a bar each side that fans out as it runs back over the crown
    bars = [(0.0, 0.0, 0.011, 0.0, 1.0)] + [(sx * 0.043, sx * 0.20, 0.010, 0.05, 0.9) for sx in (1, -1)]
    for (x0, dx, w, v0, v1) in bars:
        xc = x0 + dx * (Y + 0.885) + 0.004 * np.sin(18 * Y)
        ends = np.clip(np.minimum((v - v0) / 0.12, (v1 - v) / 0.18), 0, 1) ** 0.5
        mark(top, w * (0.55 + 0.45 * np.sin(np.pi * np.clip(v, 0, 1))) * ends - np.abs(X - xc))
    for sx in (1, -1):
        side = X * sx
        # the line back from the outer corner of the eye
        t, d = seg_param(Pyz, (0, -0.812, 1.022), (0, -0.715, 1.05))
        mark(head & (t > -0.02) & (t < 1) & (side > 0.092), 0.011 * (1 - 0.35 * np.clip(t, 0, 1)) - d)
        # two bold cheek bars, sweeping down and back over the white cheek
        for (p, q, w) in (((-0.795, 0.988), (-0.675, 0.893), 0.017), ((-0.745, 0.865), (-0.630, 0.775), 0.016)):   # 3+ cm, 6.5 cm apart (readable at 6 pt)
            t, d = seg_param(Pyz, (0, p[0], p[1]), (0, q[0], q[1]))
            mark((head | (body & (Y < -0.62))) & (t > 0) & (t < 1) & (side > 0.075),
                 w * np.sqrt(np.clip(np.minimum(t, 1 - t) / 0.15, 0, 1)) - d)
    # the lower lip: a dark band along the top edge of the jaw (signed distance below the lip plane)
    lp0, lpn = np.array(spec.LIP_PLANE[0]), np.array(spec.LIP_PLANE[1]) / np.linalg.norm(spec.LIP_PLANE[1])
    s_lip = (P - lp0) @ lpn
    mark(jaw, 0.022 + s_lip)
    # ear backs: dark
    ears = is_["ear.L"] | is_["ear.R"]
    mark(ears & (N[:, 1] > 0.1), np.full(n, 0.02))

    # green: the big pale areas
    green = np.zeros(n, bool)
    bl = 1.9 + 0.12 * np.sin(Y * 6 + 1) + 0.25 * np.clip((Y - 0.45) / 0.3, 0, 1)
    green |= body & (phi > bl) & (Y > -0.5)
    green |= body & (Y < -0.36) & (Z < 0.84) & (AX < 0.12) & (N[:, 1] < -0.1)        # throat and chest
    for s, sx in (("L", 1), ("R", -1)):
        green |= (is_[f"leg.F{s}"] | is_[f"leg.B{s}"]) & (N[:, 0] * sx < -0.35)       # inner legs
    green |= head & (Y < -0.86) & (Z < 0.895) & (AX < 0.075)                          # whisker pads
    green |= head & (Y < -0.83) & (Z < 0.95) & (AX > 0.028) & (N[:, 0] * sgn - N[:, 1] > 0.3)   # muzzle sides (outward faces only)
    green |= jaw                                                                       # chin (the lip edge is red)
    green |= head & (Y < -0.74) & (Z < 0.84) & (AX < 0.11)
    for sx in (1, -1):
        # the cheek ruff: big and clean, back onto the neck below the jaw line
        q = (P - np.array((0.13 * sx, -0.72, 0.915))) / np.array((0.11, 0.13, 0.085))
        green |= (head | (body & (Y < -0.60))) & (X * sx > 0.05) & (np.linalg.norm(q, axis=1) < 1)
    # the eyes (owner pass, 2026-12-15): an almond of blue (the iris, 5 cm wide), a dark rim round it (red), and
    # clean white fur above and below it (green), so each eye reads as a multi-cell feature at 6 pt
    in_eye = np.zeros(n, bool); rim_eye = np.zeros(n, bool)
    for e in spec.EYES:
        er, inside, ring, above, below = eye_frame(P, e)
        in_eye |= head & inside
        rim_eye |= head & ring
        green |= head & (above | below)
    near_eye = in_eye | rim_eye
    ear_spot = np.zeros(n, bool)
    for sx in (1, -1):
        ear_spot |= ears & (N[:, 1] > 0.1) & (np.linalg.norm((P - np.array((0.15 * sx, -0.655, 1.158))) * np.array((1, 1.6, 1)), axis=1) < 0.03)
    stripe = red > 0
    stripe &= ~(green & body & (phi > bl))       # no stripes on the belly
    stripe &= ~ear_spot
    stripe &= ~in_eye
    stripe |= rim_eye
    green &= ~near_eye
    # folds inside the mouth corners face into the head: no marks there
    inward = (head | jaw) & (np.sum(N * (P - np.array((0.0, -0.78, 0.95))), axis=1) < 0)
    stripe &= ~inward
    green &= ~inward
    green = (green & ~stripe) | ear_spot

    # blue: eyes, nose, lip line (head only)
    blue = np.zeros(n)
    for e in spec.EYES:
        blue = np.where(head & eye_frame(P, e)[1], 1.0, blue)
    d = np.linalg.norm((P - np.array(spec.NOSE)) * np.array((0.8, 1.0, 1.3)), axis=1)
    blue = np.where(head & (d < 0.028) & (blue == 0), 2 / 3, blue)
    for sx in (1, -1):
        pts = [np.array((p[0] * sx, p[1], p[2])) for p in spec.LIP]
        for a, b in zip(pts, pts[1:]):
            t, dd = seg_param(P, a, b)
            blue = np.where(head & (t >= -0.05) & (t <= 1.05) & (dd < 0.0075) & (blue == 0), 1 / 3, blue)

    c = cap.astype(bool)
    return np.where(c, 0, stripe).astype(float), np.where(c, 0, green).astype(float), np.where(c, 0, blue)
