"""Steller's jay measurements, read off orthographic views and ray probes of work/shape.blend.

Blender coordinates: metres, Z up, the jay faces -Y (glTF +Z), its left side is +X. Bill tip y -0.115, tail tip
y +0.185 (0.30 m). Origin on the ground (lowest toe) under the middle of the body.
"""

# bone: (head, tail, parent)
BONES = {
    "root":     ((0, 0, 0), (0, 0, 0.03), None),
    "spine.0":  ((0, 0.070, 0.066), (0, 0.022, 0.086), "root"),          # rump and hips
    "spine.1":  ((0, 0.022, 0.086), (0, -0.014, 0.124), "spine.0"),      # chest and shoulders
    "neck":     ((0, -0.014, 0.124), (0, -0.036, 0.150), "spine.1"),
    "head":     ((0, -0.036, 0.150), (0, -0.080, 0.158), "neck"),
    "jaw":      ((0, -0.074, 0.1515), (0, -0.112, 0.1500), "head"),       # lower mandible, hinged behind the gape
    "crest.0":  ((0, -0.040, 0.176), (0, -0.020, 0.203), "head"),
    "crest.1":  ((0, -0.020, 0.203), (0, 0.008, 0.229), "crest.0"),
    "tail.0":   ((0, 0.070, 0.057), (0, 0.108, 0.046), "spine.0"),
    "tail.1":   ((0, 0.108, 0.046), (0, 0.146, 0.032), "tail.0"),
    "tail.2":   ((0, 0.146, 0.032), (0, 0.186, 0.017), "tail.1"),
}
for s, x in (("L", 1), ("R", -1)):
    BONES.update({
        # wings: shoulder, then along the folded wing's leading (upper) edge to the tip
        # (x is taken from the wing mesh in build_rig.py)
        f"wing.{s}.0": ((0.020 * x, -0.016, 0.114), (0.030 * x, 0.030, 0.0944), "spine.1"),
        f"wing.{s}.1": ((0.030 * x, 0.030, 0.0944), (0.026 * x, 0.075, 0.0686), f"wing.{s}.0"),
        f"wing.{s}.2": ((0.026 * x, 0.075, 0.0686), (0.012 * x, 0.121, 0.0565), f"wing.{s}.1"),
        # legs: the feathered tibia (mostly inside the body), the bare tarsus, the front toes
        f"leg.B{s}.0": ((0.022 * x, 0.012, 0.088), (0.017 * x, 0.016, 0.042), "spine.0"),
        f"leg.B{s}.1": ((0.017 * x, 0.016, 0.042), (0.0186 * x, -0.016, 0.010), f"leg.B{s}.0"),
        f"leg.B{s}.2": ((0.0186 * x, -0.016, 0.010), (0.0186 * x, -0.050, 0.003), f"leg.B{s}.1"),
    })

# the parts, in part-number order (docs/ASSETS.md; `crest` is the jay's own, after the head it stands on)
PARTS = ["body", "head", "crest", "jaw", "wing.L", "wing.R", "leg.BL", "leg.BR", "tail"]

# face points
EYES = [(0.0211, -0.0604, 0.1642), (-0.0211, -0.0604, 0.1642)]
EYE_R = 0.0052
NOSTRIL = (0.0, -0.0855, 0.1625)            # the nasal bristles on top of the bill base
NOSTRIL_R = (0.0075, 0.0055, 0.004)
BILL_TIP = (0.0, -0.1151, 0.1514)
BILL_FEATHER_Y = -0.0815                   # the bill starts in front of this
MOUTH_R = 0.0036                           # the gape mark: the upper bill's edge within this of the tip
# the gape: plane between the mandibles (point, normal), the hinge plane behind it (y), the chin below it (z)
GAPE_PLANE = ((0.0, -0.115, 0.1506), (0.0, -0.075, 0.997))
HINGE_Y = -0.079
CHIN_Z = 0.140
# the head/body border: a plane through the nape and the throat (normal points into the head)
HEAD_PLANE = ((0.0, -0.008, 0.150), (0.0, -0.459, 0.889))

# the crest: a fin from the whole crown, its front edge from the forehead, its back edge from the nape, to a tip
CREST_FRONT = (-0.073, 0.171)               # (y, z), sunk into the forehead
CREST_FRONT_CTRL = (-0.058, 0.206)
CREST_BACK = (-0.010, 0.171)                # sunk into the nape
CREST_BACK_CTRL = (-0.006, 0.197)
CREST_TIP = (0.008, 0.229)
CREST_HALF_W = 0.0125

# the folded wing, side view: y from the wrist to the tip; top (leading) and bottom edge heights
WING_Y = (-0.034, 0.122)
WING_TOP = [(-0.034, 0.108), (-0.020, 0.125), (0.000, 0.125), (0.030, 0.104), (0.060, 0.082), (0.090, 0.067),
            (0.122, 0.060)]
WING_BOT = [(-0.034, 0.108), (-0.020, 0.090), (0.000, 0.080), (0.030, 0.072), (0.060, 0.064), (0.090, 0.056),
            (0.122, 0.054)]
WING_TIP_ROUND = 0.106                      # the primaries' tip is rounded from here back
WING_GAP = 0.0012                           # off the body
WING_THICK = (0.0055, 0.0025)               # at the wrist, at the tip

# the tail, closed: centre line from under the rump to the tip, half width along it, thickness
TAIL_LINE = [(0.066, 0.058), (0.105, 0.047), (0.145, 0.033), (0.185, 0.017)]
TAIL_HALF_W = [(0.0, 0.014), (0.35, 0.020), (0.75, 0.024), (1.0, 0.0235)]
TAIL_THICK = (0.0085, 0.0045)
