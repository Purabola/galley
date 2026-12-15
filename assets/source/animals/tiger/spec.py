"""Tiger measurements, read off the orthographic reference views of work/prep.blend (scripts/refviews.py).

Blender coordinates: metres, Z up, the tiger faces -Y (glTF +Z), its left side is +X. Origin on the ground under the
middle of the 1.9 m body (nose y -0.95, rump y +0.95).
"""

# bone: (head, tail, parent, deform)
BONES = {
    "root":     ((0, 0, 0), (0, 0, 0.2), None, True),
    "spine.0":  ((0, 0.76, 0.80), (0, 0.40, 0.815), "root", True),
    "spine.1":  ((0, 0.40, 0.815), (0, 0.02, 0.825), "spine.0", True),
    "spine.2":  ((0, 0.02, 0.825), (0, -0.33, 0.84), "spine.1", True),
    "neck":     ((0, -0.33, 0.84), (0, -0.65, 0.97), "spine.2", True),
    "head":     ((0, -0.65, 0.97), (0, -0.92, 0.96), "neck", True),
    "jaw":      ((0, -0.765, 0.857), (0, -0.90, 0.83), "head", True),
    "ear.L":    ((0.125, -0.69, 1.09), (0.16, -0.67, 1.21), "head", True),
    "ear.R":    ((-0.125, -0.69, 1.09), (-0.16, -0.67, 1.21), "head", True),
    "tail.0":   ((0, 0.92, 0.875), (0, 0.98, 0.75), "spine.0", True),
    "tail.1":   ((0, 0.98, 0.75), (0, 1.025, 0.57), "tail.0", True),
    "tail.2":   ((0, 1.025, 0.57), (0, 1.055, 0.39), "tail.1", True),
    "tail.3":   ((0, 1.055, 0.39), (0, 1.10, 0.24), "tail.2", True),
    "tail.4":   ((0, 1.10, 0.24), (0, 1.19, 0.15), "tail.3", True),
    "tail.5":   ((0, 1.19, 0.15), (0, 1.295, 0.21), "tail.4", True),
}
for s, x in (("L", 1), ("R", -1)):
    BONES.update({
        f"leg.F{s}.0": ((0.12 * x, -0.33, 0.92), (0.16 * x, -0.415, 0.615), "spine.2", True),   # shoulder blade
        f"leg.F{s}.1": ((0.16 * x, -0.415, 0.615), (0.15 * x, -0.22, 0.48), f"leg.F{s}.0", True),  # upper arm
        f"leg.F{s}.2": ((0.15 * x, -0.22, 0.48), (0.155 * x, -0.295, 0.15), f"leg.F{s}.1", True),  # forearm
        f"leg.F{s}.3": ((0.155 * x, -0.295, 0.15), (0.16 * x, -0.44, 0.05), f"leg.F{s}.2", True),  # paw
        f"leg.B{s}.0": ((0.13 * x, 0.77, 0.705), (0.15 * x, 0.62, 0.495), "spine.0", True),        # thigh
        f"leg.B{s}.1": ((0.15 * x, 0.62, 0.495), (0.15 * x, 0.905, 0.30), f"leg.B{s}.0", True),    # shin
        f"leg.B{s}.2": ((0.15 * x, 0.905, 0.30), (0.155 * x, 0.79, 0.07), f"leg.B{s}.1", True),    # hock to ball
        f"leg.B{s}.3": ((0.155 * x, 0.79, 0.07), (0.16 * x, 0.67, 0.05), f"leg.B{s}.2", True),     # toes
    })

# the parts, in part-number order (docs/ASSETS.md)
PARTS = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]

# face points
EYES = [(0.08, -0.825, 1.02), (-0.08, -0.825, 1.02)]
NOSE = (0.0, -0.94, 0.905)
# the lip line, one side (mirrored): philtrum down from the nose, then back along the lips to the corner
# (kept just above the jaw cut, so the whole line lies on the head part)
LIP = [(0.0, -0.935, 0.888), (0.0, -0.928, 0.872), (0.02, -0.915, 0.868), (0.04, -0.89, 0.864),
       (0.06, -0.85, 0.862), (0.075, -0.81, 0.866)]
# the jaw: the lip plane through the mouth and the hinge plane behind it
LIP_PLANE = ((0.0, -0.85, 0.856), (0.0, 0.083, 0.997))
HINGE_Y = -0.765
# whisker roots, one side (mirrored)
WHISKERS = [(0.03, -0.915, 0.875), (0.04, -0.905, 0.872), (0.048, -0.895, 0.868), (0.035, -0.91, 0.865),
            (0.045, -0.898, 0.861)]
