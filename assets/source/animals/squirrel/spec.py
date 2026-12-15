"""Abert's squirrel: bone layout, the shape's joints and the face points. Plain Python (no bpy).

Blender coordinates: metres, Z up, the squirrel faces -Y (glTF +Z), its left side is +X. Origin on the ground under
the middle of the body. Real size 0.28 m head and body (nose y -0.163, rump y +0.13), a little caricature: the head,
eyes and ear tufts are larger than life, the tail bushier.
Rest pose: standing on all fours, tail held up over the back in an S.
"""


def mirror(p, sx):
    return (p[0] * sx, p[1], p[2])


# the tail's centre line, base to tip (x = 0): back and up from the rump, forward over the back, tip curled back
TAIL = [(0, 0.126, 0.082), (0, 0.160, 0.090), (0, 0.188, 0.112), (0, 0.198, 0.146), (0, 0.189, 0.181),
        (0, 0.162, 0.205), (0, 0.132, 0.222), (0, 0.112, 0.248), (0, 0.120, 0.278)]
NT = len(TAIL) - 1          # tail bones

# leg joints, left side (mirrored for the right)
FRONT = [(0.012, -0.040, 0.098),   # top of the shoulder blade
         (0.021, -0.060, 0.060),   # shoulder
         (0.024, -0.046, 0.034),   # elbow
         (0.023, -0.068, 0.011),   # wrist
         (0.022, -0.088, 0.004)]   # finger tips
HIND = [(0.028, 0.086, 0.080),     # hip
        (0.037, 0.048, 0.046),     # knee
        (0.033, 0.100, 0.014),     # heel (hock)
        (0.031, 0.058, 0.004),     # ball of the foot
        (0.030, 0.040, 0.003)]     # toe tips

# bone: (head, tail, parent, deform)
BONES = {
    "root":    ((0, 0, 0), (0, 0, 0.04), None, True),
    "spine.0": ((0, 0.126, 0.082), (0, 0.060, 0.086), "root", True),
    "spine.1": ((0, 0.060, 0.086), (0, -0.005, 0.079), "spine.0", True),
    "spine.2": ((0, -0.005, 0.079), (0, -0.060, 0.081), "spine.1", True),
    "neck":    ((0, -0.060, 0.081), (0, -0.100, 0.113), "spine.2", True),
    "head":    ((0, -0.100, 0.113), (0, -0.177, 0.114), "neck", True),
    "jaw":     ((0, -0.135, 0.101), (0, -0.168, 0.101), "head", True),
    "ear.L":   ((0.020, -0.108, 0.154), (0.027, -0.105, 0.190), "head", True),
    "ear.R":   ((-0.020, -0.108, 0.154), (-0.027, -0.105, 0.190), "head", True),
}
for i in range(NT):
    BONES[f"tail.{i}"] = (TAIL[i], TAIL[i + 1], "spine.0" if i == 0 else f"tail.{i - 1}", True)
for s, sx in (("L", 1), ("R", -1)):
    F = [mirror(p, sx) for p in FRONT]
    H = [mirror(p, sx) for p in HIND]
    BONES.update({
        f"leg.F{s}.0": (F[0], F[1], "spine.2", True),            # shoulder blade
        f"leg.F{s}.1": (F[1], F[2], f"leg.F{s}.0", True),        # upper arm
        f"leg.F{s}.2": (F[2], F[3], f"leg.F{s}.1", True),        # forearm
        f"leg.F{s}.3": (F[3], F[4], f"leg.F{s}.2", True),        # fore paw
        f"leg.B{s}.0": (H[0], H[1], "spine.0", True),            # thigh
        f"leg.B{s}.1": (H[1], H[2], f"leg.B{s}.0", True),        # shin
        f"leg.B{s}.2": (H[2], H[3], f"leg.B{s}.1", True),        # hind foot, heel to ball
        f"leg.B{s}.3": (H[3], H[4], f"leg.B{s}.2", True),        # toes
    })

# the parts, in part-number order (docs/ASSETS.md)
PARTS = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]

# face points
EYE_R = 0.0085                                  # eye region radius (the eye bulge)
RING_R = 0.0135                                 # outer radius of the white eye ring
EYES = [(0.0285, -0.128, 0.134), (-0.0285, -0.128, 0.134)]
NOSE = (0.0, -0.178, 0.114)
# the mouth line, one side (mirrored): down from the nose, then back along the upper lip
MOUTH = [(0.0, -0.1765, 0.1095), (0.0, -0.1745, 0.1065), (0.0048, -0.1715, 0.1055), (0.0095, -0.1665, 0.1055)]
# the jaw: below the lip plane and in front of the hinge plane
LIP_PLANE = ((0.0, -0.165, 0.1012), (0.0, 0.25, 0.968))
HINGE_Y = -0.134
