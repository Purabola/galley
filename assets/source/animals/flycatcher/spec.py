"""Flycatcher measurements, read off work/prep.blend (refviews.py and vertex dumps of the bill, eye and midline).

DESIGN SCALE: everything in Blender (prep to anim) is built at a 0.20 m body. export.py scales the finished .glb
by EXPORT_SCALE to the real bird: bill tip to tail base 0.11 m, ribbons 0.27 m beyond the tail feathers. All
lengths below are design-scale metres.

Blender coordinates: metres, Z up, the bird faces -Y (glTF +Z), its left side is +X. Origin on the perch line (the
toe soles) under the middle of the 0.20 m body: bill tip y -0.10, tail base y +0.10. The tail feathers reach
y 0.214; the two ribbons go on to 0.45 m behind the tail base.
"""
import math

TAIL_BASE_Y = 0.092
EXPORT_SCALE = 0.11 / 0.20           # design scale to real size (applied by export.py)
RIBBON_LEN = 0.613                    # from the tail base to the ribbon tips, along the ribbon (0.337 m real)
RIBBON_BONES = 6                      # tail.2 .. tail.7 carry the free ribbons
TAIL_TIP = (0.0, 0.214, 0.108)

# bone: (head, tail, parent, deform)
BONES = {
    "root":    ((0, 0, 0), (0, 0, 0.03), None, True),
    "spine.0": ((0, 0.027, 0.085), (0, -0.008, 0.094), "root", True),      # pivot over the feet, to the chest
    "spine.1": ((0, -0.008, 0.094), (0, -0.030, 0.103), "spine.0", True),
    "neck":    ((0, -0.030, 0.103), (0, -0.046, 0.117), "spine.1", True),
    "head":    ((0, -0.046, 0.117), (0, -0.084, 0.1172), "neck", True),
    "jaw":     ((0, -0.0825, 0.1115), (0, -0.0995, 0.1127), "head", True),
    "tail.0":  ((0, TAIL_BASE_Y, 0.108), (0, 0.152, 0.108), "spine.0", True),
    "tail.1":  ((0, 0.152, 0.108), TAIL_TIP, "tail.0", True),
}
# the ribbons: straight on from the tail tip, drooping a little more with each bone
_seg = (RIBBON_LEN - (TAIL_TIP[1] - TAIL_BASE_Y)) / RIBBON_BONES
_p = TAIL_TIP
for i in range(RIBBON_BONES):
    a = math.radians(3 + 3 * i)
    q = (0.0, _p[1] + _seg * math.cos(a), _p[2] - _seg * math.sin(a))
    BONES[f"tail.{i + 2}"] = (_p, q, f"tail.{i + 1}", True)
    _p = q
TAIL_BONES = [f"tail.{i}" for i in range(RIBBON_BONES + 2)]

# The central feathers share the fan, then each has its own flexible shaft.
OTHER_RIBBON = [f"ribbon.R.{i}" for i in range(2, RIBBON_BONES + 2)]
for j, name in enumerate(OTHER_RIBBON):
    h, t, _, _ = BONES[TAIL_BONES[j + 2]]
    BONES[name] = (h, t, OTHER_RIBBON[j - 1] if j else "tail.1", True)

# wings: shoulder, elbow, wrist, tip of the folded wing (left; the right is mirrored)
WING = [(0.022, -0.008, 0.106), (0.027, 0.035, 0.104), (0.025, 0.085, 0.099), (0.017, 0.1425, 0.092)]
# legs: knee (hidden in the belly feathers), ankle (where the leg leaves the feathers), foot, front toe tips
LEG = [(0.011, 0.008, 0.066), (0.0115, 0.028, 0.047), (0.012, 0.0265, 0.004), (0.012, 0.011, 0.002)]
for s, sx in (("L", 1), ("R", -1)):
    w = [(x * sx, y, z) for x, y, z in WING]
    l = [(x * sx, y, z) for x, y, z in LEG]
    for i in range(3):
        BONES[f"wing.{s}.{i}"] = (w[i], w[i + 1], "spine.1" if i == 0 else f"wing.{s}.{i - 1}", True)
        BONES[f"leg.B{s}.{i}"] = (l[i], l[i + 1], "spine.0" if i == 0 else f"leg.B{s}.{i - 1}", True)

# Parent segment, insertion point, shaft length, fan angle. The outer
# primaries pivot at the hand, the broader secondaries along the forearm.
FEATHERS = [(2, 0.085, 0.098, -10), (2, 0.084, 0.116, 4), (2, 0.083, 0.109, 18),
            (2, 0.082, 0.096, 30), (2, 0.081, 0.089, 42), (2, 0.080, 0.085, 54),
            (1, 0.074, 0.081, 65), (1, 0.061, 0.079, 72), (1, 0.047, 0.074, 78)]
for s, sx in (("L", 1), ("R", -1)):
    for j, (parent, y, length, _) in enumerate(FEATHERS):
        x, z = sx * (0.021 + 0.0006 * j), 0.096 + j * 0.0007
        BONES[f"vane.{s}.{j}"] = ((x, y, z), (x, y + length, z), f"wing.{s}.{parent}", True)

# the parts, in part-number order (docs/ASSETS.md)
PARTS = ["body", "head", "jaw", "wing.L", "wing.R", "leg.BL", "leg.BR", "tail"]

# cuts
GAPE_PLANE = ((0.0, -0.0999, 0.1129), (0.0, -0.117, 0.993))   # point, normal (up): the bill's gape
HINGE_Y = -0.0825                                              # the jaw is in front of this
BILL_BASE_Y = -0.0832                                          # feathers behind, bare bill in front
HEAD_PLANE = ((0.0, -0.020, 0.139), (0.0, 0.663, -0.749))      # nape to throat; the head is on the negative side
HOOD_PLANE = ((0.0, 0.000, 0.131), (0.0, 0.814, -0.581))       # the black hood ends here on the body
TAIL_PLANE_Y = 0.112
LEG_CUT_Z = 0.047

# face points
EYES = [(0.0197, -0.0645, 0.1272), (-0.0197, -0.0645, 0.1272)]
EYE_R = 0.0055          # the eye feature (mask blue 255): caricature, bigger than life
EYE_IRIS = 0.0036       # dark eye inside the pale blue ring
EYE_RING = 0.0068       # outer edge of the ring
NOSTRIL = (0.0, -0.0905, 0.1200)   # on the culmen near the bill base (mask blue 170)
GAPE_BAND = 0.0016      # the mouth line: this far above the gape on the upper mandible (mask blue 85)

# the crest: a pointed tuft rising back off the crown (spine points, half width, half height)
CREST = [((0.0, -0.068, 0.1350), 0.0085, 0.0070), ((0.0, -0.052, 0.1435), 0.0095, 0.0075),
         ((0.0, -0.036, 0.1490), 0.0080, 0.0060), ((0.0, -0.022, 0.1530), 0.0055, 0.0042),
         ((0.0, -0.010, 0.1555), 0.0030, 0.0024), ((0.0, 0.000, 0.1570), 0.0, 0.0)]
