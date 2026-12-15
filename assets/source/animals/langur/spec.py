"""Langur measurements: the bones, the body's shape as signed-distance primitives, the face points.

Blender coordinates: metres, Z up, the langur faces -Y (glTF +Z), its left side is +X. Standing pose on all fours
(the rest pose). Origin on the ground under the hips (the hip joints are at y 0). Head and body about 0.69 m (rump
y +0.095, nose y -0.60), the tail 0.92 m on top. The head is drawn 1.3x real size (HEAD_SCALE): the scenes show the langur at 2x and
ASCII art rewards a big, bold face.
"""
import math

# ---------------------------------------------------------------- bones: (head, tail, parent, deform)
BONES = {
    "root":     ((0, 0, 0), (0, 0, 0.12), None, True),
    "spine.0":  ((0, 0.075, 0.445), (0, -0.07, 0.452), "root", True),
    "spine.1":  ((0, -0.07, 0.452), (0, -0.19, 0.458), "spine.0", True),
    "spine.2":  ((0, -0.19, 0.458), (0, -0.30, 0.462), "spine.1", True),
    "neck":     ((0, -0.30, 0.462), (0, -0.41, 0.505), "spine.2", True),
    "head":     ((0, -0.41, 0.505), (0, -0.56, 0.505), "neck", True),
    "jaw":      ((0, -0.468, 0.470), (0, -0.545, 0.438), "head", True),
    "ear.L":    ((0.068, -0.434, 0.530), (0.086, -0.434, 0.562), "head", True),
    "ear.R":    ((-0.068, -0.434, 0.530), (-0.086, -0.434, 0.562), "head", True),
}
# the tail: ten bones along a gentle arc back from the rump, rising, then falling
TAIL_N = 10
TAIL_LEN = 0.92
TAIL_BASE = (0.0, 0.075, 0.445)


def tail_points(n=TAIL_N):
    pts = [TAIL_BASE]
    y, z = TAIL_BASE[1], TAIL_BASE[2]
    seg = TAIL_LEN / n
    for i in range(n):
        a = math.radians(22 - 52 * (i + 0.5) / n)        # angle above the horizontal, pointing back (+y)
        y += seg * math.cos(a); z += seg * math.sin(a)
        pts.append((0.0, y, z))
    return pts


TP = tail_points()
for i in range(TAIL_N):
    BONES[f"tail.{i}"] = (TP[i], TP[i + 1], "spine.0" if i == 0 else f"tail.{i - 1}", True)

for s, x in (("L", 1), ("R", -1)):
    SH = (0.082 * x, -0.29, 0.405)       # shoulder joint
    EL = (0.088 * x, -0.255, 0.235)      # elbow
    WR = (0.088 * x, -0.295, 0.062)      # wrist
    FT = (0.088 * x, -0.378, 0.011)      # finger tips, the palm flat on the ground
    HP = (0.066 * x, 0.0, 0.410)         # hip joint
    KN = (0.082 * x, -0.125, 0.250)      # knee
    AN = (0.082 * x, 0.010, 0.072)       # ankle (heel lifted)
    BA = (0.084 * x, -0.095, 0.014)      # ball of the foot
    TT = (0.086 * x, -0.150, 0.008)      # toe tips
    BONES.update({
        f"leg.F{s}.0": ((0.030 * x, -0.235, 0.480), SH, "spine.2", True),     # shoulder blade
        f"leg.F{s}.1": (SH, EL, f"leg.F{s}.0", True),                           # upper arm
        f"leg.F{s}.2": (EL, WR, f"leg.F{s}.1", True),                           # forearm
        f"leg.F{s}.3": (WR, FT, f"leg.F{s}.2", True),                           # hand
        f"leg.B{s}.0": (HP, KN, "spine.0", True),                               # thigh
        f"leg.B{s}.1": (KN, AN, f"leg.B{s}.0", True),                           # shin
        f"leg.B{s}.2": (AN, BA, f"leg.B{s}.1", True),                           # foot, heel to ball
        f"leg.B{s}.3": (BA, TT, f"leg.B{s}.2", True),                           # toes
    })

# the parts, in part-number order (docs/ASSETS.md)
PARTS = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]

# ---------------------------------------------------------------- shape: signed-distance primitives
# ("ell", centre, radii)            ellipsoid
# ("cap", a, b, ra, rb)             round cone from a (radius ra) to b (radius rb)
# ("flat", a, b, w, t)              a flattened capsule (hand, foot): half width w, half thickness t
# Each group is smooth-unioned inside, then groups are unioned with the blend radius given.
HEAD_C = (0.0, -0.452, 0.524)
GROUPS = {
    "torso": (0.035, [
        ("ell", (0, -0.255, 0.428), (0.074, 0.115, 0.092)),      # chest, deep
        ("ell", (0, -0.125, 0.438), (0.064, 0.090, 0.070)),      # waist
        ("ell", (0, 0.000, 0.437), (0.074, 0.095, 0.074)),       # hips
        ("cap", (0, -0.29, 0.455), (0, -0.405, 0.498), 0.050, 0.046),   # neck
    ]),
    "head": (0.024, [
        ("ell", HEAD_C, (0.066, 0.070, 0.064)),                  # cranium
        ("ell", (0, -0.503, 0.494), (0.047, 0.036, 0.050)),      # face, flat
        ("ell", (0, -0.527, 0.469), (0.030, 0.029, 0.026)),      # muzzle, short
        ("ell", (0, -0.432, 0.576), (0.042, 0.050, 0.026)),      # crown, swept back
        ("ell", (0.046, -0.468, 0.482), (0.032, 0.050, 0.042)),  # cheek ruff L, swept back
        ("ell", (-0.046, -0.468, 0.482), (0.032, 0.050, 0.042)), # cheek ruff R
    ]),
    "brow": (0.010, [
        ("cap", (0.040, -0.512, 0.530), (0.0, -0.528, 0.537), 0.009, 0.0105),
        ("cap", (-0.040, -0.512, 0.530), (0.0, -0.528, 0.537), 0.009, 0.0105),
    ]),
    "chin": (0.010, [
        ("ell", (0, -0.512, 0.448), (0.034, 0.036, 0.024)),
    ]),
    "ear.L": (0.006, [("ell", (0.077, -0.434, 0.543), (0.014, 0.022, 0.026))]),
    "ear.R": (0.006, [("ell", (-0.077, -0.434, 0.543), (0.014, 0.022, 0.026))]),
    "tail": (0.0, []),
}
# ---- the head is drawn big: everything of the head is scaled about the head joint
HEAD_PIVOT = (0.0, -0.41, 0.505)
HEAD_SCALE = 1.3


def hs(p):
    """A point given in head space (the numbers above) to the model."""
    return tuple(c + (v - c) * HEAD_SCALE for v, c in zip(p, HEAD_PIVOT))


def unhead(P):
    """Model points (numpy (n, 3)) back to head space, where the face numbers are given."""
    import numpy as np
    c = np.array(HEAD_PIVOT)
    return c + (P - c) / HEAD_SCALE


def _scale_prim(p):
    if p[0] == "ell":
        return ("ell", hs(p[1]), tuple(r * HEAD_SCALE for r in p[2]))
    if p[0] == "cap":
        return ("cap", hs(p[1]), hs(p[2]), p[3] * HEAD_SCALE, p[4] * HEAD_SCALE)
    return p


for g in ("head", "brow", "chin", "ear.L", "ear.R"):
    k, prims = GROUPS[g]
    GROUPS[g] = (k * HEAD_SCALE, [_scale_prim(p) for p in prims])
for b in ("jaw", "ear.L", "ear.R"):
    h, t, par, d = BONES[b]
    BONES[b] = (hs(h), hs(t), par, d)
BONES["head"] = (BONES["head"][0], hs(BONES["head"][1]), "neck", True)
for s, x in (("L", 1), ("R", -1)):
    B = BONES
    GROUPS[f"arm.{s}"] = (0.03, [
        ("cap", (0.075 * x, -0.29, 0.43), B[f"leg.F{s}.1"][1], 0.040, 0.031),
        ("cap", B[f"leg.F{s}.2"][0], B[f"leg.F{s}.2"][1], 0.030, 0.021),
        ("flat", B[f"leg.F{s}.3"][0], B[f"leg.F{s}.3"][1], 0.023, 0.012),
    ])
    GROUPS[f"leg.{s}"] = (0.03, [
        ("cap", (0.060 * x, 0.01, 0.43), B[f"leg.B{s}.0"][1], 0.054, 0.036),
        ("cap", B[f"leg.B{s}.1"][0], B[f"leg.B{s}.1"][1], 0.034, 0.022),
        ("flat", B[f"leg.B{s}.2"][0], B[f"leg.B{s}.3"][1], 0.025, 0.013),
    ])
for i in range(TAIL_N):
    r0 = 0.022 - 0.0095 * i / TAIL_N
    r1 = 0.022 - 0.0095 * (i + 1) / TAIL_N
    GROUPS["tail"][1].append(("cap", TP[i], TP[i + 1], r0, r1))

# blend of each group into the torso (or into the head for the head's own bits)
UNION = [("head", "torso", 0.030), ("brow", "head", 0.010), ("chin", "head", 0.012),
         ("ear.L", "head", 0.006), ("ear.R", "head", 0.006),
         ("arm.L", "torso", 0.030), ("arm.R", "torso", 0.030), ("leg.L", "torso", 0.034), ("leg.R", "torso", 0.034),
         ("tail", "torso", 0.020)]

# ---------------------------------------------------------------- face points, in head space (front view x, z)
EYES = [(0.025, 0.513), (-0.025, 0.513)]
EYE_R = 0.0095
NOSE = (0.0, 0.478)
NOSE_R = (0.011, 0.007)
# the mouth line, one side (mirrored), (x, z), on the head just above the jaw cut
LIP = [(0.0, 0.463), (0.012, 0.462), (0.024, 0.465)]
# the jaw: the lip plane through the mouth (point, normal) and the hinge plane behind it
# (in head space; LIP_PLANE and HINGE_Y below are in the model)
LIP_PLANE = (hs((0.0, -0.53, 0.458)), (0.0, 0.18, 0.984))
HINGE_Y = hs((0, -0.468, 0))[1]
