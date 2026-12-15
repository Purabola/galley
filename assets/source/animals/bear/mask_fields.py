"""The bear's mask and colour regions, as functions of a surface point: position P, normal N, part name, cap flag
(numpy arrays, rest pose). Evaluated per texel of the final mesh (build_mesh.py), so edges are crisp and each mark
sits only on its own part.

Red: the dark paws (a bear's feet are darker than its coat) and the ear backs. Green: the tan muzzle and chin.
Blue: eye 255 (two), nose 170 (one), mouth line 85 (one, along the lip just above the jaw cut).
"""
import numpy as np
import spec

PAW_Z = 0.075          # the top of the dark paw, a hard line round the foot
EAR_BACK_N = 0.2       # ear-part points whose normal faces back this much are the dark ear back


def plane(P, pc, pn):
    pn = np.asarray(pn, float); pn = pn / np.linalg.norm(pn)
    return (P - np.asarray(pc, float)) @ pn


def fields(P, N, part, cap):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    is_ = {k: part == k for k in spec.PARTS}
    legs = is_["leg.FL"] | is_["leg.FR"] | is_["leg.BL"] | is_["leg.BR"]
    head, jaw = is_["head"], is_["jaw"]
    c = cap.astype(bool)

    # red: the paws, and the backs of the ears
    ears = is_["ear.L"] | is_["ear.R"]
    red = (legs & (Z < PAW_Z)) | (ears & (N[:, 1] > EAR_BACK_N))

    # blue: eyes, nose, mouth line (head only)
    blue = np.zeros(n)
    for e in spec.EYES:
        d = np.linalg.norm((P - np.array(e)) * np.array((1.0, 0.8, 1.0)), axis=1)
        blue = np.where(head & (d < spec.EYE_R), 1.0, blue)
    d = np.linalg.norm((P - np.array(spec.NOSE)) * np.array((0.85, 1.0, 1.3)), axis=1)
    nose = head & (d < 0.032) & (blue == 0)
    blue = np.where(nose, 2 / 3, blue)
    lip = plane(P, *spec.LIP_PLANE)
    mouth = head & (lip > 0) & (lip < 0.0075) & (Y < spec.HINGE_Y - 0.004) & (blue == 0) & ~c
    blue = np.where(mouth, 1 / 3, blue)

    # green: the tan muzzle (head in front of the muzzle plane, not the nose) and the whole jaw
    muz = plane(P, *spec.MUZZLE_PLANE) < 0
    green = (head & muz & ~nose & ~mouth) | jaw
    return (np.where(c, 0, red).astype(float), np.where(c, 0, green).astype(float), np.where(c, 0, blue))


# coats (sRGB 0-255), multiplied by the source fur's own light and dark detail. Cinnamon is the default.
COATS = {
    "cinnamon": dict(coat=(146, 84, 50), back=(160, 96, 58), leg_dark=0.70, legs=None, tan=(200, 160, 110),
                     paw=(62, 38, 26), ear=(92, 52, 32)),
    "black":    dict(coat=(30, 25, 23), back=(36, 30, 27), leg_dark=0.85, legs=None, tan=(196, 156, 108),
                     paw=(16, 13, 12), ear=(20, 16, 14)),
    "blond":    dict(coat=(196, 150, 90), back=(210, 166, 104), leg_dark=1.0, legs=(112, 76, 46),
                     tan=(170, 122, 78), paw=(66, 44, 28), ear=(120, 84, 52)),
}
CINNAMON = COATS["cinnamon"]["coat"]
NOSE_C = (30, 22, 20)
EYE_C = (22, 15, 11)
MOUTH_C = (46, 26, 22)
CAP_C = (70, 22, 20)


def srgb_to_lin(c):
    c = np.asarray(c, float) / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def tint(P, N, part, cap, coat="cinnamon"):
    """Linear RGB base tint per point for one coat, and how much of the fur detail to keep (0..1)."""
    C = COATS[coat]
    R, G, B = fields(P, N, part, cap)
    n = len(P)
    Z = P[:, 2]
    legs = np.isin(part, ["leg.FL", "leg.FR", "leg.BL", "leg.BR"])
    ears = np.isin(part, ["ear.L", "ear.R"])
    up = np.clip(N[:, 2], 0, 1) * np.clip((Z - 0.55) / 0.3, 0, 1)
    col = srgb_to_lin(C["coat"])[None, :] * (1 - up[:, None]) + srgb_to_lin(C["back"])[None, :] * up[:, None]
    # the legs darken toward the paws: by a factor, or (blond) toward a darker brown
    down = np.where(legs, 1 - np.clip((Z - 0.08) / 0.32, 0, 1), 0.0)
    if C["legs"] is not None:
        col = col * (1 - down[:, None]) + srgb_to_lin(C["legs"])[None, :] * down[:, None]
    else:
        col = col * (1 - (1 - C["leg_dark"]) * down)[:, None]
    detail = np.ones(n)
    col = np.where(G[:, None] > 0.5, srgb_to_lin(C["tan"])[None, :], col)
    col = np.where((R[:, None] > 0.5) & legs[:, None], srgb_to_lin(C["paw"])[None, :], col)
    col = np.where((R[:, None] > 0.5) & ears[:, None], srgb_to_lin(C["ear"])[None, :], col)
    for lvl, cc in ((1.0, EYE_C), (2 / 3, NOSE_C), (1 / 3, MOUTH_C)):
        hit = np.abs(B - lvl) < 0.01
        col = np.where(hit[:, None], srgb_to_lin(cc)[None, :], col)
        detail = np.where(hit, 0.0, detail)
    capm = cap.astype(bool)
    col = np.where(capm[:, None], srgb_to_lin(CAP_C)[None, :], col)
    detail = np.where(capm, 0.0, detail)
    return col, detail
