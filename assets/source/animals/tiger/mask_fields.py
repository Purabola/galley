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


# flank stripes: (y at the spine, slant per radian, end angle, start angle, half width at the spine)
STRIPES = [
    (-0.30, 0.05, 1.05, 0.25, 0.024), (-0.15, 0.06, 1.40, 0.0, 0.026),
    (-0.00, 0.07, 1.80, 0.0, 0.030), (0.14, 0.06, 1.95, 0.15, 0.028), (0.28, 0.07, 2.05, 0.0, 0.032),
    (0.43, 0.05, 1.90, 0.0, 0.030), (0.58, 0.02, 1.70, 0.0, 0.029), (0.72, -0.04, 1.25, 0.0, 0.026),
    (0.84, -0.08, 0.95, 0.0, 0.022),
]
TAIL_RINGS = [0.18, 0.31, 0.43, 0.54, 0.64, 0.73, 0.81]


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
    for (y0, sl, pend, pst, w) in STRIPES:
        y0s = y0 + 0.012 * np.tanh(X / 0.06)            # left and right differ a little, joined smoothly over the spine
        yc = y0s + sl * phi + 0.022 * np.sin(2.3 * phi + 5 * y0)
        taper = np.clip(1 - ((phi - pst) / (pend - pst)) ** 2, 0, 1)
        tip = np.sqrt(np.clip((pend - phi) / 0.18, 0, 1))  # round the lower end
        top = np.sqrt(np.clip((phi - pst) / 0.12, 0, 1)) if pst > 0 else 1.0
        ww = w * (0.55 + 0.45 * taper) * tip * top
        mark(body & (Y > -0.42), ww - np.abs(Y - yc))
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
    # head: two bars across each cheek, two short forehead marks
    head = is_["head"]
    Pyz = np.stack([np.zeros(n), Y, Z], 1)
    for sx in (1, -1):
        side = X * sx
        for (p, q, w) in (((-0.80, 0.99), (-0.715, 0.915), 0.009), ((-0.765, 0.925), (-0.69, 0.865), 0.009)):
            t, d = seg_param(Pyz, (0, p[0], p[1]), (0, q[0], q[1]))
            mark((head | (body & (Y < -0.62))) & (t > 0) & (t < 1) & (side > 0.075), w - d)
        t, d = seg_param(Pyz, (0, -0.83, 1.075), (0, -0.77, 1.11))
        mark(head & (t > 0) & (t < 1) & (side > 0.006) & (side < 0.032) & (N[:, 2] > 0.3), 0.010 - d)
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
    green |= head & (Y < -0.86) & (Z < 0.895) & (AX < 0.075)                          # muzzle, whisker pads
    green |= is_["jaw"]                                                                # chin
    green |= head & (Y < -0.74) & (Z < 0.84) & (AX < 0.11)
    for sx in (1, -1):
        q = (P - np.array((0.10 * sx, -0.75, 0.905))) / np.array((0.09, 0.085, 0.06))
        green |= (head | (body & (Y < -0.62))) & (X * sx > 0.055) & (np.linalg.norm(q, axis=1) < 1)   # cheeks (and body slivers at the jaw line)
        green |= head & (np.linalg.norm(P - np.array((0.06 * sx, -0.85, 1.055)), axis=1) < 0.017)  # eye spots
    ear_spot = np.zeros(n, bool)
    for sx in (1, -1):
        ear_spot |= ears & (N[:, 1] > 0.1) & (np.linalg.norm((P - np.array((0.15 * sx, -0.655, 1.158))) * np.array((1, 1.6, 1)), axis=1) < 0.03)
    stripe = red > 0
    stripe &= ~(green & body & (phi > bl))       # no stripes on the belly
    stripe &= ~ear_spot
    green = (green & ~stripe) | ear_spot

    # blue: eyes, nose, lip line (head only)
    blue = np.zeros(n)
    for e in spec.EYES:
        blue = np.where(head & (np.linalg.norm(P - np.array(e), axis=1) < 0.02), 1.0, blue)
    d = np.linalg.norm((P - np.array(spec.NOSE)) * np.array((0.8, 1.0, 1.3)), axis=1)
    blue = np.where(head & (d < 0.028) & (blue == 0), 2 / 3, blue)
    for sx in (1, -1):
        pts = [np.array((p[0] * sx, p[1], p[2])) for p in spec.LIP]
        for a, b in zip(pts, pts[1:]):
            t, dd = seg_param(P, a, b)
            blue = np.where(head & (t >= -0.05) & (t <= 1.05) & (dd < 0.0075) & (blue == 0), 1 / 3, blue)

    c = cap.astype(bool)
    return np.where(c, 0, stripe).astype(float), np.where(c, 0, green).astype(float), np.where(c, 0, blue)
