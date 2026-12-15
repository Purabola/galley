"""The jay's mask and colour, as functions of a surface point: position P, normal N, part name, cap flag and the
`param` UV (see build_mesh.py), all numpy arrays. Evaluated per texel of the final mesh, so edges are crisp and each
mark sits only on its own part.

Red (dark marks): the black hood (head, crest, bill, throat, upper breast and mantle), black bars across the wings
and the tail. Green (pale): the blue-white forehead streaks and a short pale brow over each eye. Blue: the two eyes
255, the nostril bristles on the bill base 170, the gape at the bill tip 85.
"""
import numpy as np
import spec


def srgb(c):
    c = np.asarray(c, float) / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


BLUE = srgb((60, 116, 240))           # #3C74F0
BLUE_BACK = srgb((50, 98, 212))
BLUE_BELLY = srgb((72, 126, 238))
WING_BLUE = srgb((56, 114, 242))
WING_DARK = srgb((40, 84, 196))       # primaries, a shade darker
WING_UNDER = srgb((78, 96, 136))
TAIL_UNDER = srgb((52, 64, 100))
HOOD = srgb((34, 36, 46))             # charcoal black, a little blue (lifted so it shows on a black canvas)
CREST = srgb((30, 32, 42))
BILL = srgb((17, 17, 19))
BAR = srgb((14, 17, 26))
STREAK = srgb((156, 196, 255))        # #9CC4FF
LEG = srgb((32, 32, 34))
EYE = srgb((10, 8, 8))
MOUTH = srgb((74, 40, 44))

WING_BARS = [0.034, 0.060, 0.086]     # y of each bar's middle at mid chord (folded wing)
WING_BAR_HW = 0.0066
TAIL_BARS = [0.121, 0.146, 0.171]
TAIL_BAR_HW = 0.0062


def seg_dist(p, a, b):
    a = np.asarray(a, float); b = np.asarray(b, float); d = b - a; L2 = d @ d
    t = np.clip(((p - a) @ d) / L2, 0, 1)
    return np.linalg.norm(p - (a + np.outer(t, d)), axis=1), t


def hood_side(P):
    """> 0 on the black side of the hood border on the body: a plane from the upper breast up to the mantle."""
    Y, Z = P[:, 1], P[:, 2]
    n = np.array((-0.351, 0.936))
    return (Y + 0.064) * n[0] + (Z - 0.099) * n[1] + 0.003 * np.cos(P[:, 0] / 0.03)


def regions(P, N, part, cap, prm):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    is_ = {k: part == k for k in spec.PARTS}
    head = is_["head"]
    c = cap.astype(bool)
    wing = is_["wing.L"] | is_["wing.R"]
    s, hv = prm[:, 0], prm[:, 1]
    w_in = hv >= 5
    h = np.where(w_in, hv - 10, hv)
    tail_under = is_["tail"] & (hv >= 5)

    # ---- green: forehead streaks (a pale V up from the bill base) and a pale brow over each eye
    green = np.zeros(n, bool)
    for sx in (1, -1):
        d, t = seg_dist(P, (0.0042 * sx, -0.0835, 0.1660), (0.0098 * sx, -0.0685, 0.1795))
        green |= head & (d < 0.0031) & (N[:, 2] > -0.2) & (X * sx > 0.0012)
        q = (P - np.array((0.0172 * sx, -0.0615, 0.1722))) / np.array((0.0050, 0.0058, 0.0030))
        green |= head & (np.linalg.norm(q, axis=1) < 1) & (X * sx > 0)
    green &= ~c

    # ---- red: the hood, the crest, the bill; bars on wings and tail
    red = np.zeros(n, bool)
    red |= head | is_["crest"] | is_["jaw"]
    red |= is_["body"] & (hood_side(P) > 0)
    for yc in WING_BARS:
        ycc = yc - 0.008 * (h - 0.5)                     # the bars lean forward toward the top edge
        red |= wing & ~w_in & (np.abs(Y - ycc) < WING_BAR_HW) & (s > 0.15) & (s < 0.92)
    for yc in TAIL_BARS:
        red |= is_["tail"] & ~tail_under & (np.abs(Y - yc) < TAIL_BAR_HW)
    red &= ~green
    red &= ~c

    # ---- blue: eyes, nostril, gape at the bill tip (head only)
    blue = np.zeros(n)
    for e in spec.EYES:
        blue = np.where(head & ~c & (np.linalg.norm(P - np.array(e), axis=1) < spec.EYE_R), 1.0, blue)
    q = (P - np.array(spec.NOSTRIL)) / np.array(spec.NOSTRIL_R)
    blue = np.where(head & ~c & (np.linalg.norm(q, axis=1) < 1) & (N[:, 2] > 0.2) & (Y < spec.BILL_FEATHER_Y - 0.001)
                    & (blue == 0), 2 / 3, blue)
    pc, pn = np.array(spec.GAPE_PLANE[0]), np.array(spec.GAPE_PLANE[1]); pn = pn / np.linalg.norm(pn)
    above = (P - pc) @ pn
    near_tip = np.linalg.norm(P - np.array(spec.BILL_TIP), axis=1) < spec.MOUTH_R
    blue = np.where(head & ~c & near_tip & (above > -0.0005) & (blue == 0), 1 / 3, blue)
    return red, green, blue, wing, w_in, h, s, tail_under


def fields(P, N, part, cap, prm):
    red, green, blue, *_ = regions(P, N, part, cap, prm)
    return red.astype(float), green.astype(float), blue


def colour(P, N, part, cap, prm, R=None, G=None):
    red, green, blue, wing, w_in, h, s, tail_under = regions(P, N, part, cap, prm)
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    is_ = {k: part == k for k in spec.PARTS}
    col = np.tile(BLUE, (n, 1))
    # body: darker on the back, lighter below; black above the hood border with a narrow grade into the blue
    up = np.clip((N[:, 2] + 0.2) / 1.0, 0, 1)[:, None]
    body = is_["body"]
    bcol = BLUE_BELLY * (1 - up) + BLUE_BACK * up
    g = np.clip(hood_side(P) / 0.004 + 0.5, 0, 1)[:, None]
    bcol = bcol * (1 - g) + HOOD * g
    col = np.where(body[:, None], bcol, col)
    col = np.where((is_["head"] | is_["jaw"])[:, None], HOOD, col)
    # the bill: everything in front of the feathers
    bill = (is_["head"] | is_["jaw"]) & (Y < -0.081 + 0.004 * np.clip((0.152 - Z) / 0.01, -1, 1))
    col = np.where(bill[:, None], BILL, col)
    col = np.where(is_["crest"][:, None], CREST, col)
    # wings and tail
    wcol = np.where(((h < 0.38) & (s > 0.45))[:, None], WING_DARK, WING_BLUE)
    wcol = np.where(w_in[:, None], WING_UNDER, wcol)
    col = np.where(wing[:, None], wcol, col)
    col = np.where(is_["tail"][:, None], np.where(tail_under[:, None], TAIL_UNDER, WING_BLUE), col)
    col = np.where((is_["leg.BL"] | is_["leg.BR"])[:, None], LEG, col)
    # marks
    col = np.where((red & (wing | is_["tail"]))[:, None], BAR, col)
    col = np.where(green[:, None], STREAK, col)
    col = np.where((blue >= 0.99)[:, None], EYE, col)
    col = np.where(cap.astype(bool)[:, None], MOUTH, col)
    return col
