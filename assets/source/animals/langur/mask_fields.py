"""The langur's mask and colour, as functions of a surface point: position P, normal N, part name, cap flag (arrays).

Red: the black bare skin: face, ears, hands, feet. Green: the pale fur: brow, cheek ruff, throat, chest and belly.
Blue: eyes 255, nose 170, mouth line 85. Hard edged; evaluated per texel of the final mesh (build_mesh.py).
"""
import numpy as np
import spec

FUR = np.array((189, 183, 166)) / 255.0         # #BDB7A6
FUR_DARK = np.array((160, 154, 140)) / 255.0      # the back and the outer limbs, a shade darker
LIMB_DARK = np.array((128, 122, 112)) / 255.0     # forearms and shins darken towards the hands and feet
PALE = np.array((230, 225, 211)) / 255.0
BLACK = np.array((30, 27, 25)) / 255.0
EYE = np.array((150, 96, 38)) / 255.0             # amber brown
PUPIL = np.array((12, 8, 6)) / 255.0
LIPC = np.array((8, 7, 7)) / 255.0
MOUTH = np.array((92, 34, 34)) / 255.0            # inside the mouth (the caps)


def seg_param(p, a, b):
    a = np.asarray(a, float); b = np.asarray(b, float); d = b - a; L = np.linalg.norm(d); d = d / L
    t = (p - a) @ d
    perp = p - a - np.outer(t, d)
    return t / L, np.linalg.norm(perp, axis=1)


def seg_dist(P, a, b):
    t, d = seg_param(P, a, b)
    a = np.asarray(a, float); b = np.asarray(b, float)
    tc = np.clip(t, 0, 1)
    return np.linalg.norm(P - (a + np.outer(tc, b - a)), axis=1), t


def nearest_bone(P, names):
    D = np.stack([seg_dist(P, spec.BONES[n][0], spec.BONES[n][1])[0] for n in names], 1)
    return np.array(names)[D.argmin(1)]


def below_lip(P):
    c, n = np.array(spec.LIP_PLANE[0]), np.array(spec.LIP_PLANE[1], float)
    n = n / np.linalg.norm(n)
    return (P - c) @ n


def face_zones(P, N, part):
    """P in head space (spec.unhead)."""
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    head = part == "head"
    jaw = part == "jaw"
    front = (Y < -0.486) & (N[:, 1] < -0.10)
    # the black face: an oval below the brow, down over the muzzle; the jaw's front (the chin) too
    oval = (X / 0.047) ** 2 + ((Z - 0.482) / np.where(Z > 0.482, 0.052, 0.064)) ** 2 < 1
    under_brow = Z < 0.521 + 0.006 * (1 - (X / 0.04) ** 2)
    face = (head & front & oval & under_brow) | (jaw & (Y < -0.497) & oval)
    # the pale brow: a bold band along the top of the brow ridge
    brow = np.zeros(len(P), bool)
    for sx in (1, -1):
        a = np.array((0.040 * sx, -0.512, 0.530)); b = np.array((0.0, -0.528, 0.537))
        d, t = seg_dist(P, a, b)
        brow |= head & (d < 0.017) & (Z > 0.521 + 0.006 * (1 - (X / 0.04) ** 2)) & (Y < -0.49) & (np.abs(X) < 0.052)
    return face, brow


def fields(P, N, part, cap):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    AX = np.abs(X)
    is_ = {k: part == k for k in spec.PARTS}
    head, jaw, body = is_["head"], is_["jaw"], is_["body"]
    Ph = spec.unhead(P)
    HX, HY, HZ = Ph[:, 0], Ph[:, 1], Ph[:, 2]
    face, brow = face_zones(Ph, N, part)
    red = face.copy()
    red |= is_["ear.L"] | is_["ear.R"]
    for s in ("L", "R"):
        nb = nearest_bone(P, [f"leg.F{s}.{i}" for i in range(1, 4)])
        red |= is_[f"leg.F{s}"] & (nb == f"leg.F{s}.3")
        nb = nearest_bone(P, [f"leg.B{s}.{i}" for i in range(0, 4)])
        red |= is_[f"leg.B{s}"] & np.isin(nb, [f"leg.B{s}.2", f"leg.B{s}.3"])
    green = brow.copy()
    # cheek ruff: the sides of the face, framing the black, and the jaw's sides and underside (the beard)
    for sx in (1, -1):
        c = np.array((0.046 * sx, -0.468, 0.482))
        q = (Ph - c) / np.array((0.038, 0.058, 0.050))
        green |= head & (np.linalg.norm(q, axis=1) < 1.0) & (HX * sx > 0.022) & (HY < -0.42)
    green |= jaw & ~face
    green |= head & (HY < -0.47) & (HZ < 0.47) & ~face & (N[:, 2] < 0.2)
    # throat, chest and belly
    green |= body & (Y < -0.33) & (Z < 0.48) & (N[:, 2] < 0.0) & (AX < 0.06)
    green |= body & (N[:, 2] < -0.45) & (Y < 0.04) & (AX < 0.055)
    green &= ~red

    blue = np.zeros(n)
    front = head & (HY < -0.49) & (N[:, 1] < -0.3)
    for (ex, ez) in spec.EYES:
        d = np.hypot(HX - ex, HZ - ez)
        blue = np.where(front & (d < spec.EYE_R), 1.0, blue)
    nx, nz = spec.NOSE
    d = np.hypot((HX - nx) / spec.NOSE_R[0], (HZ - nz) / spec.NOSE_R[1])
    blue = np.where(front & (d < 1) & (blue == 0), 2 / 3, blue)
    bl = below_lip(P)
    mouth = head & (HY < -0.528) & (bl > 0) & (bl < 0.0065) & (np.abs(HX) < 0.019) & (N[:, 1] < -0.2)
    blue = np.where(mouth & (blue == 0), 1 / 3, blue)

    c = cap.astype(bool)
    return np.where(c, 0, red).astype(float), np.where(c, 0, green).astype(float), np.where(c, 0, blue)


def colour(P, N, part, cap, red, green, blue):
    """sRGB base colour per point."""
    n = len(P)
    Ph = spec.unhead(P)
    X, Z = Ph[:, 0], Ph[:, 2]
    col = np.tile(FUR, (n, 1))
    # dorsal shade: the back, the crown and the outer limbs
    top = np.clip((N[:, 2] - 0.2) / 0.6, 0, 1)
    col = col + (FUR_DARK - FUR) * (0.6 * top)[:, None] * np.isin(part, ["body", "head", "tail"])[:, None]
    for s in ("L", "R"):
        for leg, lo in ((f"leg.F{s}", f"leg.F{s}.2"), (f"leg.B{s}", f"leg.B{s}.1")):
            a, b = spec.BONES[lo][0], spec.BONES[lo][1]
            d, t = seg_dist(P, a, b)
            k = np.clip((t - 0.25) / 0.75, 0, 1) * (part == leg)
            col = col + (LIMB_DARK - col) * k[:, None]
    col = np.where(green[:, None] > 0.5, PALE, col)
    col = np.where(red[:, None] > 0.5, BLACK, col)
    # eyes: amber with a dark pupil; the nose and the mouth line black
    d = np.min([np.hypot(X - ex, Z - ez) for (ex, ez) in spec.EYES], axis=0)
    col = np.where(((blue > 0.9) & (d >= 0.0045))[:, None], EYE, col)
    col = np.where(((blue > 0.9) & (d < 0.0045))[:, None], PUPIL, col)
    col = np.where((np.abs(blue - 2 / 3) < 0.01)[:, None], BLACK * 0.5, col)
    col = np.where((np.abs(blue - 1 / 3) < 0.01)[:, None], LIPC, col)
    col = np.where((cap > 0)[:, None], MOUTH, col)
    return col.astype(np.float32)
