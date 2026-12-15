"""Bear measurements, read off the orthographic reference views of work/prep.blend (refviews.py) and slices of it.

Blender coordinates: metres, Z up, the bear faces -Y (glTF +Z), its left side is +X. Origin on the ground under the
middle of the 1.5 m body (nose y -0.775, rump y +0.79). Bears are plantigrade: the hind heel and the fore wrist pad
reach the ground.
"""

# bone: (head, tail, parent, deform). The leg joints sit a little bent at rest (elbow back, knee forward), so the
# two-bone IK chains have the reach a walking stride needs.
BONES = {
    "root":    ((0, 0, 0), (0, 0, 0.2), None, True),
    "spine.0": ((0, 0.62, 0.68), (0, 0.24, 0.745), "root", True),     # hips: pivots at the hip joints
    "spine.1": ((0, 0.24, 0.745), (0, -0.10, 0.745), "spine.0", True),
    "spine.2": ((0, -0.10, 0.745), (0, -0.30, 0.70), "spine.1", True),  # chest and withers
    "neck":    ((0, -0.30, 0.70), (0, -0.43, 0.65), "spine.2", True),
    "head":    ((0, -0.43, 0.65), (0, -0.775, 0.445), "neck", True),   # atlas (high, behind the ears) to nose tip
    "jaw":     ((0, -0.625, 0.445), (0, -0.745, 0.405), "head", True),
    "ear.L":   ((0.10, -0.50, 0.69), (0.135, -0.50, 0.79), "head", True),
    "ear.R":   ((-0.10, -0.50, 0.69), (-0.135, -0.50, 0.79), "head", True),
    "tail.0":  ((0, 0.765, 0.56), (0, 0.80, 0.535), "spine.0", True),        # a short stub
    "tail.1":  ((0, 0.80, 0.535), (0, 0.82, 0.505), "tail.0", True),
}
for s, x in (("L", 1), ("R", -1)):
    BONES.update({
        f"leg.F{s}.0": ((0.10 * x, -0.20, 0.80), (0.15 * x, -0.13, 0.55), "spine.2", True),    # shoulder blade
        f"leg.F{s}.1": ((0.15 * x, -0.13, 0.55), (0.15 * x, -0.03, 0.32), f"leg.F{s}.0", True),  # upper arm
        f"leg.F{s}.2": ((0.15 * x, -0.03, 0.32), (0.15 * x, -0.09, 0.07), f"leg.F{s}.1", True),  # forearm
        f"leg.F{s}.3": ((0.15 * x, -0.09, 0.07), (0.15 * x, -0.24, 0.025), f"leg.F{s}.2", True), # fore paw
        f"leg.B{s}.0": ((0.16 * x, 0.60, 0.66), (0.17 * x, 0.535, 0.37), "spine.0", True),      # thigh
        f"leg.B{s}.1": ((0.17 * x, 0.535, 0.37), (0.17 * x, 0.635, 0.085), f"leg.B{s}.0", True), # shin
        f"leg.B{s}.2": ((0.17 * x, 0.635, 0.085), (0.17 * x, 0.50, 0.03), f"leg.B{s}.1", True),  # heel to ball
        f"leg.B{s}.3": ((0.17 * x, 0.50, 0.03), (0.17 * x, 0.45, 0.02), f"leg.B{s}.2", True),    # toes
    })

# the parts, in part-number order (docs/ASSETS.md)
PARTS = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]

# face points
EYES = [(0.052, -0.64, 0.556), (-0.052, -0.64, 0.556)]
EYE_R = 0.016
NOSE = (0.0, -0.765, 0.445)
# the jaw: the lip plane through the mouth (under the nose pad to the mouth corner) and the hinge plane behind it
LIP_PLANE = ((0.0, -0.70, 0.421), (0.0, -0.144, 0.990))
HINGE_Y = -0.635
# the muzzle's tan: in front of this plane (point, normal pointing back), on the head and the whole jaw
MUZZLE_PLANE = ((0.0, -0.655, 0.48), (0.0, 0.97, 0.24))

# part borders: (point, normal); a part lies on the negative side unless noted
HEAD_PL = ((0, -0.40, 0.76), (0, 0.921, -0.391))
EAR_PL = ((0.1025, -0.50, 0.705), (0.644, 0, 0.765))           # left; mirrored for the right; ear on the + side
EAR_R = 0.085                                                   # and within this of the ear bone's line
EAR_BACK_Y = -0.435                                             # and in front of this
FDIAG = ((0, -0.24, 0.52), (0, 0.447, 0.894))                   # fore leg below
F_BACK_Y = 0.05
F_FRONT_Y = -0.24
F_IN_X = 0.065
BDIAG = ((0, 0.42, 0.34), (0, -0.406, 0.914))                   # hind leg below
B_IN_X = 0.055
TAIL_Y = 0.785                                                  # tail behind
