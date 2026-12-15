"""The squirrel's mask and colour, as functions of a surface point: position P, normal N, part name, cap flag.

Red: dark markings, hard-edged: the rufous back stripe and the ear backs.
Green: pale areas, hard-edged: the white belly, throat and chin, the white eye rings.
Blue: features: eye 255 (two), nose 170 (one), mouth line 85 (one).
Evaluated per texel of the final mesh (build_mesh.py), so edges are crisp and each mark sits only on its own part.
NOSE and MOUTH are replaced by points snapped onto the surface before use (build_mesh.py sets them).
"""
import numpy as np
import spec

NOSE = np.array(spec.NOSE)
MOUTH = [np.array(p) for p in spec.MOUTH]

# body centre height along y (the torso chain in shape.py), for "above / below the middle"
_BY = [-0.104, -0.084, -0.060, -0.030, 0.010, 0.048, 0.085, 0.116, 0.134]
_BZ = [0.114, 0.097, 0.080, 0.076, 0.079, 0.087, 0.092, 0.085, 0.079]
_BRX = [0.025, 0.028, 0.030, 0.031, 0.034, 0.038, 0.040, 0.034, 0.012]
_BRY = [0.027, 0.031, 0.034, 0.035, 0.039, 0.043, 0.045, 0.038, 0.012]


def srgb(h):
    h = h.lstrip("#")
    c = np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)   # linear


GREY = srgb("#9A9DA4")
RUFOUS = srgb("#B65C2C")
EARBACK = srgb("#8E4A2A")
EARFRONT = srgb("#8E9097")
WHITE = srgb("#E4E4DE")
FROST = srgb("#C2C4C9")
EYE = srgb("#0D0D0F")
NOSEC = srgb("#4A3A3A")
MOUTHC = srgb("#2A2222")
CAP = np.array((0.06, 0.012, 0.01))


def seg_dist(P, a, b):
    d = b - a; L2 = d @ d
    t = np.clip((P - a) @ d / L2, 0, 1)
    return np.linalg.norm(P - (a + t[:, None] * d), axis=1)


def stripe_halfwidth(Y):
    """Half width of the back stripe (m, across the back) along y: shoulders to rump, rounded ends."""
    y0, y1 = -0.075, 0.118
    k = np.clip((Y - y0) / (y1 - y0), 0, 1)
    end = np.sqrt(np.clip(np.minimum(k / 0.10, (1 - k) / 0.12), 0, 1))
    return 0.0145 * end * ((Y > y0) & (Y < y1))


def fields(P, N, part, cap):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    AX = np.abs(X)
    is_ = {k: part == k for k in spec.PARTS}
    body, head, jaw = is_["body"], is_["head"], is_["jaw"]
    ears = is_["ear.L"] | is_["ear.R"]
    zc = np.interp(Y, _BY, _BZ)

    # red: the back stripe (top of the body) and the ear backs
    red = body & (Z > zc) & (AX < stripe_halfwidth(Y)) & (N[:, 2] > 0.15)
    red |= ears & (N[:, 1] > 0.05)

    # green: belly, chest, throat and chin; the eye rings
    # phi: the angle round the body's section, 0 on the spine, pi under the belly
    phi = np.arctan2(AX / np.interp(Y, _BY, _BRX), (Z - zc) / np.interp(Y, _BY, _BRY))
    green = body & (phi > 2.25) & (Y < 0.112)
    green |= body & (Y < -0.040) & (phi > 1.95 - 0.40 * np.clip((-0.040 - Y) / 0.05, 0, 1))   # chest and throat
    green |= jaw
    green |= head & (Z < 0.1045 - 0.25 * np.clip(Y + 0.115, 0, 1)) & (AX < 0.021)                                  # under the chin, behind the jaw
    eye_d = np.min([np.linalg.norm(P - np.array(e), axis=1) for e in spec.EYES], 0)
    is_eye = head & (eye_d < spec.EYE_R * 1.10)
    green |= head & ~is_eye & (eye_d < spec.RING_R)
    green &= ~red

    # blue: eyes, nose, mouth line (head only)
    blue = np.where(is_eye, 1.0, 0.0)
    q = (P - NOSE) / np.array((0.0052, 0.0050, 0.0040))
    blue = np.where(head & (np.linalg.norm(q, axis=1) < 1) & (blue == 0), 2 / 3, blue)
    md = np.full(n, 1.0)
    for sx in (1, -1):
        pts = [p * np.array((sx, 1, 1)) for p in MOUTH]
        for a, b in zip(pts, pts[1:]):
            md = np.minimum(md, seg_dist(P, a, b))
    blue = np.where(head & (md < 0.0015) & (blue == 0), 1 / 3, blue)
    green &= blue == 0

    c = cap.astype(bool)
    return np.where(c, 0, red).astype(float), np.where(c, 0, green).astype(float), np.where(c, 0, blue)


def colour(P, N, part, cap, R, G, B):
    """Linear RGB per point: flat paint by region."""
    n = len(P)
    X = P[:, 0]
    col = np.tile(GREY, (n, 1))
    tail = part == "tail"
    # the tail: frosted toward its side edges (the long hairs' pale tips)
    if tail.any():
        k = np.clip((np.abs(X) - 0.022) / 0.012, 0, 1)
        col[tail] = GREY + (FROST - GREY) * k[tail][:, None]
    ears = (part == "ear.L") | (part == "ear.R")
    col[ears] = EARFRONT
    col[R > 0.5] = RUFOUS
    col[(R > 0.5) & ears] = EARBACK
    col[G > 0.5] = WHITE
    col[np.abs(B - 1) < 0.01] = EYE
    col[np.abs(B - 2 / 3) < 0.01] = NOSEC
    col[np.abs(B - 1 / 3) < 0.01] = MOUTHC
    col[cap.astype(bool)] = CAP
    return col
