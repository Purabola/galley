"""Step 3 of the squirrel: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Every clip is in place: the root never moves; in a gait the ground slides back under the feet. A pose is a State:
hips and spine, neck and head, jaw, ears, tail, shoulder roll, and for each foot where its tip stands and which way
its paw (front) or heel-to-ball bone (hind) points. Feet are placed with IK, then the paw/foot is turned to point.
A fore paw can also be held up: then its tip and direction are given in the head's frame (holding a cone at the
mouth, washing the face), blended with the ground position by `hold`.

climb is authored in the body's own frame with the trunk as the ground plane (z = 0 is the bark): the engine turns
the whole animal onto the trunk, nose up to climb, nose down to come down.
"""
import bpy, math, os, sys, copy
from mathutils import Vector, Quaternion, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
WORK = os.path.join(HERE, "work")
FPS = 30
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "rig.blend"))
sc = bpy.context.scene
sc.render.fps = FPS
rig = bpy.data.objects["squirrel"]
P = rig.pose.bones
B = rig.data.bones
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)

LEGS = ("FL", "FR", "BL", "BR")
NT = spec.NT


def V(*a):
    return Vector(a)


def rest_head(n):
    return B[n].head_local.copy()


def rest_tail(n):
    return B[n].tail_local.copy()


def dir_bone(leg):           # the bone we point; its tail is the foot tip we place
    return f"leg.{leg}.3" if leg[0] == "F" else f"leg.{leg}.2"


REST_FOOT = {l: rest_tail(dir_bone(l)) for l in LEGS}
REST_DIR = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).normalized() for l in LEGS}
DIR_LEN = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).length for l in LEGS}
# the tail's rest direction per bone: degrees in the YZ plane from +Y (back) toward +Z (up)
TAIL_REST = []
for i in range(NT):
    d = rest_tail(f"tail.{i}") - rest_head(f"tail.{i}")
    TAIL_REST.append(math.degrees(math.atan2(d.z, d.y)))


class State:
    def __init__(self):
        self.hip = V(0, 0, 0)        # move of spine.0 (world)
        self.hp = 0.0                # hip pitch, nose up (deg), about the rump
        self.hr = 0.0                # hip roll
        self.hy = 0.0                # hip yaw (to the left)
        self.s1 = [0.0, 0.0, 0.0]    # spine.1 pitch up, yaw left, roll
        self.s2 = [0.0, 0.0, 0.0]
        self.neck = [0.0, 0.0, 0.0]
        self.head = [0.0, 0.0, 0.0]
        self.jaw = 0.0               # open (deg)
        self.ears = [0.0, 0.0]       # back (deg) L, R
        self.ear_out = [0.0, 0.0]
        self.tail = list(TAIL_REST)  # direction of each tail bone in the hips' frame (deg, 0 = straight back, 90 = up)
        self.tside = [0.0] * NT      # swing per bone (deg, to the left)
        self.scap = [0.0, 0.0]       # shoulder roll L, R (deg, blade up)
        self.foot = {l: REST_FOOT[l].copy() for l in LEGS}
        self.fdir = {l: REST_DIR[l].copy() for l in LEGS}
        self.toe = {l: 0.0 for l in LEGS}
        self.hold = {"FL": 0.0, "FR": 0.0}                 # 1: the fore paw is held in the head's frame
        self.hand = {"FL": V(0.013, -0.160, 0.087), "FR": V(-0.013, -0.160, 0.087)}   # tip, rest coordinates of the head
        self.hdir = {"FL": V(-0.1, -0.35, 1).normalized(), "FR": V(0.1, -0.35, 1).normalized()}

    def copy(self):
        return copy.deepcopy(self)


REST = State()


def mix(a, b, t):
    out = a.copy()
    for k, va in vars(a).items():
        vb = getattr(b, k)
        if isinstance(va, Vector):
            setattr(out, k, va.lerp(vb, t))
        elif isinstance(va, (int, float)):
            setattr(out, k, float(va + (vb - va) * t))
        elif isinstance(va, list):
            setattr(out, k, [x + (y - x) * t for x, y in zip(va, vb)])
        elif isinstance(va, dict):
            d = {}
            for l in va:
                x, y = va[l], vb[l]
                if isinstance(x, Vector):
                    d[l] = x.lerp(y, t)
                    if k in ("fdir", "hdir"):
                        d[l] = d[l].normalized()
                else:
                    d[l] = x + (y - x) * t
            setattr(out, k, d)
    return out


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def ease(t):
    t = max(0.0, min(1.0, t))
    return 0.5 - 0.5 * math.cos(math.pi * t)


def bump(t, a, b):
    """0 outside [a, b], a smooth hump inside."""
    if t <= a or t >= b:
        return 0.0
    return math.sin(math.pi * (t - a) / (b - a)) ** 2


# ------------------------------------------------------------ applying a state to the rig
AX_X, AX_Y, AX_Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)


def rotq(pb, q):
    R = pb.bone.matrix_local.to_quaternion()
    pb.rotation_quaternion = R.inverted() @ q @ R


def rot(pb, pitch_up=0.0, yaw_left=0.0, roll=0.0):
    """Turn a forward-pointing bone about armature axes through its rest frame: nose up, to the left, roll."""
    rotq(pb, Quaternion(AX_Z, math.radians(yaw_left)) @ Quaternion(AX_X, math.radians(-pitch_up)) @ Quaternion(AX_Y, math.radians(roll)))


def put_loc(pb, world_delta):
    pb.location = pb.bone.matrix_local.to_3x3().inverted() @ world_delta


def apply(s):
    for pb in P:
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.location = (0, 0, 0)
    put_loc(P["spine.0"], s.hip)
    rot(P["spine.0"], s.hp, s.hy, s.hr)
    rot(P["spine.1"], *s.s1)
    rot(P["spine.2"], *s.s2)
    rot(P["neck"], *s.neck)
    rot(P["head"], *s.head)
    rot(P["jaw"], -s.jaw)
    for i, side in enumerate("LR"):
        sx = 1 if side == "L" else -1
        q = Quaternion(AX_X, math.radians(-s.ears[i])) @ Quaternion(AX_Y, math.radians(sx * s.ear_out[i]))
        rotq(P[f"ear.{side}"], q)
        rot(P[f"leg.F{side}.0"], pitch_up=s.scap[i])
    prev = 0.0
    for i in range(NT):
        # in-plane: the change of direction from the bone before, less the rest change; plus a side swing
        rel = (s.tail[i] - (s.tail[i - 1] if i else 0.0)) - (TAIL_REST[i] - (TAIL_REST[i - 1] if i else 0.0))
        rotq(P[f"tail.{i}"], Quaternion(AX_Z, math.radians(-s.tside[i])) @ Quaternion(AX_X, math.radians(rel)))
    bpy.context.view_layer.update()
    # held fore paws: from the head's frame to the armature
    Mh = P["head"].matrix @ B["head"].matrix_local.inverted()
    feet, dirs = {}, {}
    for l in LEGS:
        f, d = s.foot[l], s.fdir[l]
        if l in s.hold and s.hold[l] > 0:
            k = s.hold[l]
            f = f.lerp(Mh @ s.hand[l], k)
            d = d.lerp(Mh.to_3x3() @ s.hdir[l], k).normalized()
        feet[l], dirs[l] = f, d
    for l in LEGS:
        ik = P[f"ik.{l}"]
        put_loc(ik, feet[l] - dirs[l] * DIR_LEN[l] - ik.bone.head_local)
    bpy.context.view_layer.update()
    for l in LEGS:
        pb = P[dir_bone(l)]
        q = REST_DIR[l].rotation_difference(dirs[l])
        Mr = (q.to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
        Mr.translation = pb.matrix.translation
        pb.matrix = Mr
    bpy.context.view_layer.update()
    for l in LEGS:
        if l[0] == "B":                           # hind toes: as the foot, plus curl
            pb = P[f"leg.{l}.3"]
            q = REST_DIR[l].rotation_difference(dirs[l])
            Mr = (Quaternion(AX_X, math.radians(s.toe[l])).to_matrix() @ q.to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
            Mr.translation = pb.matrix.translation
            pb.matrix = Mr
    bpy.context.view_layer.update()


KEYED = [pb for pb in P if pb.bone.use_deform or pb.name.startswith("ik.")]


def key(frame):
    for pb in KEYED:
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        pb.keyframe_insert("location", frame=frame)


def iter_fcurves(act):
    if hasattr(act, "fcurves") and len(getattr(act, "fcurves", [])):
        return list(act.fcurves)
    out = []
    for layer in act.layers:
        for strip in layer.strips:
            for cb in strip.channelbags:
                out += list(cb.fcurves)
    return out


CLIPS = {}


def clip(name, seconds, fn, loop=False, speed=None):
    """Key fn(t) for t in [0, seconds] at FPS. A loop's last key equals its first."""
    act = bpy.data.actions.new(name)
    rig.animation_data_create()
    rig.animation_data.action = act
    n = int(round(seconds * FPS))
    for f in range(n + 1):
        t = f / FPS
        apply(fn(t if not (loop and f == n) else 0.0))
        key(f)
    for fc in iter_fcurves(act):
        for kp in fc.keyframe_points:
            kp.interpolation = 'LINEAR'
    act.use_frame_range = True
    act.frame_start, act.frame_end = 0, n
    act.use_fake_user = True
    extras = {"loop": bool(loop)}
    if speed is not None:
        extras["speed"] = float(speed)
    CLIPS[name] = extras
    rig.animation_data.action = None
    print("CLIP", name, n, "frames", extras)


# ------------------------------------------------------------ small motions
def breathe(s, t, amp=1.0, rate=0.9):
    b = math.sin(2 * math.pi * rate * t)
    s.s1[0] += 1.2 * amp * b
    s.s2[0] -= 0.8 * amp * b
    return s


def tail_sway(s, t, sway=4.0, rate=0.35, tip=6.0):
    for i in range(NT):
        s.tside[i] += sway * (0.2 + 0.12 * i) * math.sin(2 * math.pi * rate * t - 0.45 * i)
    s.tail[NT - 1] += tip * math.sin(2 * math.pi * rate * 2.1 * t)
    return s


def flick(s, k, amp=1.0):
    """One tail flick, k in 0..1: a wave runs up the tail, the plume snaps forward and back."""
    for i in range(NT):
        ph = k * 1.6 - 0.08 * i
        w = math.sin(math.pi * max(0.0, min(1.0, ph))) if 0 < ph < 1 else 0.0
        s.tail[i] += amp * (6 + 5 * i) * w
    return s


def look(s, yaw, pitch=0.0):
    s.neck[1] += 0.45 * yaw; s.head[1] += 0.55 * yaw
    s.neck[0] += 0.4 * pitch; s.head[0] += 0.6 * pitch
    return s


# ------------------------------------------------------------ the poses
# SIT: upright on the haunches, the hind feet flat in front of the rump, fore paws up at the chin, tail up the back
SIT = State()
SIT.hip = V(0, 0.0, -0.046)
SIT.hp = 66
SIT.s1 = [-9, 0, 0]
SIT.s2 = [-10, 0, 0]
SIT.neck = [-16, 0, 0]
SIT.head = [-28, 0, 0]
for l, sx in (("BL", 1), ("BR", -1)):
    SIT.foot[l] = V(0.034 * sx, 0.034, 0.007)
    SIT.fdir[l] = V(0.06 * sx, -1, -0.03).normalized()
for l in ("FL", "FR"):
    SIT.hold[l] = 1.0
    SIT.foot[l] = REST_FOOT[l] + V(0, 0.03, 0.05)
# world: flat on the ground behind, then up the back, the tip curled back (the hips are turned 66 deg nose up)
SIT.tail = [w + 66 for w in (-12, -2, 30, 72, 96, 108, 102, 70)]
SIT.ears = [-4, -4]

# LIE: flat on the belly (on the ground or a branch), fore paws out in front, hind feet tucked, tail out behind
LIE = State()
LIE.hip = V(0, 0.0, -0.031)
LIE.hp = -1
LIE.s1 = [1, 0, 0]
LIE.s2 = [2, 0, 0]
LIE.neck = [-10, 0, 0]
LIE.head = [6, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    LIE.foot[l] = V(0.034 * sx, -0.122, 0.003)
    LIE.fdir[l] = V(0.10 * sx, -1, -0.04).normalized()
for l, sx in (("BL", 1), ("BR", -1)):
    LIE.foot[l] = V(0.056 * sx, 0.060, 0.006)
    LIE.fdir[l] = V(0.55 * sx, -1, -0.02).normalized()
LIE.tail = [-6, -4, 0, 4, 8, 12, 16, 22]
LIE.ears = [6, 6]

# ALERT: frozen, a little taller, head up, ears up and forward, tail high behind
ALERT = State()
ALERT.hip = V(0, 0.003, 0.004)
ALERT.hp = 2
ALERT.s2 = [5, 0, 0]
ALERT.neck = [16, 0, 0]
ALERT.head = [-10, 0, 0]
ALERT.ears = [-10, -10]
for l in LEGS:
    ALERT.foot[l] = REST_FOOT[l].copy()
ALERT.tail = [t - 8 for t in TAIL_REST]

# PERCH: crouched on a branch along the body, feet gathered under it
PERCH = State()
PERCH.hip = V(0, 0.0, -0.012)
PERCH.hp = 4
PERCH.s1 = [-3, 0, 0]
PERCH.s2 = [-2, 0, 0]
PERCH.neck = [6, 0, 0]
PERCH.head = [-6, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    PERCH.foot[l] = V(0.011 * sx, -0.084, 0.004)
    PERCH.fdir[l] = V(-0.25 * sx, -1, -0.15).normalized()
for l, sx in (("BL", 1), ("BR", -1)):
    PERCH.foot[l] = V(0.014 * sx, 0.048, 0.004)
    PERCH.fdir[l] = V(-0.35 * sx, -1, -0.05).normalized()
PERCH.tail = [TAIL_REST[i] - 14 + 4 * i for i in range(NT)]


# ------------------------------------------------------------ the clips
def idle(t):
    s = breathe(REST.copy(), t)
    s = look(s, 14 * math.sin(2 * math.pi * t / 5.0) + 10 * bump(t, 2.0, 3.0), 4 * math.sin(2 * math.pi * t / 2.5))
    s.ears[0] += 14 * bump(t, 3.6, 3.8)
    s = tail_sway(s, t, sway=3, rate=0.2, tip=5)
    s = flick(s, (t - 4.0) / 0.5, 0.7) if 4.0 < t < 4.5 else s
    return s


def gait(t, T, duty, offsets, sweep, lift, base, fdirs, body):
    """Feet: stance slides back at the speed, swing lifts and reaches forward. body(s, u) moves the rest."""
    s = REST.copy()
    u0 = (t / T) % 1.0
    for l in LEGS:
        u = (u0 + offsets[l]) % 1.0
        b = base[l]
        if u < duty:
            k = u / duty
            y = b.y - sweep / 2 + sweep * k
            z = b.z
            heel = 25 * smooth((k - 0.55) / 0.45) if l[0] == "B" else 0.0
            curl = 0.0
        else:
            k = (u - duty) / (1 - duty)
            y = b.y + sweep / 2 - sweep * ease(k)
            z = b.z + lift[l[0]] * math.sin(math.pi * k) ** 1.2
            heel = 25 * (1 - smooth(k / 0.4)) if l[0] == "B" else 0.0
            curl = 60 * math.sin(math.pi * min(1, k * 1.1))
        s.foot[l] = V(b.x, y, z)
        d = fdirs[l]
        if l[0] == "F":
            s.fdir[l] = (Quaternion(AX_X, math.radians(curl)) @ d).normalized()
        else:
            s.fdir[l] = (Quaternion(AX_X, math.radians(heel + 0.3 * curl)) @ d).normalized()
            s.toe[l] = 0.5 * curl
    body(s, u0)
    return s


WALK_T, WALK_V, WALK_DUTY = 0.40, 0.70, 0.24
BOUND = {"FL": 0.0, "FR": -0.06, "BL": -0.46, "BR": -0.52}      # the fore feet land, then the hind feet together


def walk_body(s, u):
    ph = 2 * math.pi * u
    s.hp = 5 * math.cos(ph - 2 * math.pi * 0.55)                # nose up as the hind feet push
    s.hip = V(0, 0.006 * math.cos(ph - 2 * math.pi * 0.25), 0.005 + 0.007 * math.sin(ph - 2 * math.pi * 0.62))
    arch = math.cos(ph - 2 * math.pi * 0.30)                    # the back arches as the hind feet swing up
    s.s1[0] = -7 * arch; s.s2[0] = -5 * arch
    s.neck[0] = 6 + 5 * arch; s.head[0] = -6 - 3 * arch
    s.scap = [6 * math.sin(ph), 6 * math.sin(ph - 0.4)]
    for i in range(NT):
        s.tail[i] = [8, 16, 26, 38, 50, 60, 62, 58][i] + (3 + 1.2 * i) * math.sin(ph - 0.5 * i)
        s.tside[i] = 1.5 * math.sin(ph * 0.5 * 0 + ph - 0.6 * i)
    s.ears = [6, 6]
    return s


WALK_BASE = {l: REST_FOOT[l].copy() for l in LEGS}
WALK_BASE["BL"] = REST_FOOT["BL"] + V(0.004, -0.004, 0); WALK_BASE["BR"] = REST_FOOT["BR"] + V(-0.004, -0.004, 0)
WALK_DIRS = {l: REST_DIR[l].copy() for l in LEGS}


def walk(t):
    return gait(t, WALK_T, WALK_DUTY, BOUND, WALK_V * WALK_DUTY * WALK_T, {"F": 0.022, "B": 0.026},
                WALK_BASE, WALK_DIRS, walk_body)


CLIMB_T, CLIMB_V, CLIMB_DUTY = 0.40, 0.60, 0.30
CLIMB_BASE = {"FL": V(0.044, -0.086, 0.004), "FR": V(-0.044, -0.086, 0.004),
              "BL": V(0.050, 0.064, 0.004), "BR": V(-0.050, 0.064, 0.004)}
CLIMB_DIRS = {"FL": V(0.55, -1, -0.15).normalized(), "FR": V(-0.55, -1, -0.15).normalized(),
              "BL": V(0.45, -1, -0.05).normalized(), "BR": V(-0.45, -1, -0.05).normalized()}


def climb_body(s, u):
    ph = 2 * math.pi * u
    s.hip = V(0, 0.004 * math.cos(ph - 2 * math.pi * 0.25), -0.013 + 0.004 * math.sin(ph - 2 * math.pi * 0.6))
    s.hp = -2 + 3 * math.cos(ph - 2 * math.pi * 0.55)
    arch = math.cos(ph - 2 * math.pi * 0.30)
    s.s1[0] = -5 * arch; s.s2[0] = -3 * arch
    s.neck[0] = 4 + 4 * arch; s.head[0] = -2 - 2 * arch
    s.hr = 2 * math.sin(ph)
    s.scap = [10 + 5 * math.sin(ph), 10 + 5 * math.sin(ph - 0.4)]
    for i in range(NT):
        s.tail[i] = [4, 8, 12, 16, 20, 24, 26, 26][i] + (2 + 0.8 * i) * math.sin(ph - 0.5 * i)
    s.ears = [10, 10]
    return s


def climb(t):
    return gait(t, CLIMB_T, CLIMB_DUTY, BOUND, CLIMB_V * CLIMB_DUTY * CLIMB_T, {"F": 0.018, "B": 0.020},
                CLIMB_BASE, CLIMB_DIRS, climb_body)


def turn(sign):
    T = 0.8

    def f(t):
        k = t / T
        bend = math.sin(math.pi * k)
        s = REST.copy()
        s.hy = sign * 6 * bend
        s.s1[1] = sign * 7 * bend
        s.s2[1] = sign * 9 * bend
        s.neck[1] = sign * 16 * bend
        s.head[1] = sign * 12 * bend
        s.hr = -sign * 3 * bend
        for l, t0 in (("FL", 0.05), ("FR", 0.2), ("BR", 0.4), ("BL", 0.55)):
            kk = max(0.0, min(1.0, (k - t0) / 0.35))
            out = (sign * 0.030 if l[0] == "F" else -sign * 0.014) * math.sin(math.pi * kk)
            s.foot[l] = REST_FOOT[l] + V(out, 0, 0.018 * math.sin(math.pi * kk))
        for i in range(NT):
            s.tside[i] = -sign * (4 + 2 * i) * bend
        return s
    return f


def blend_clip(a, b, T, extra=None):
    def f(t):
        k = smooth(t / T)
        s = mix(a, b, k)
        if extra:
            s = extra(s, t, k)
        return s
    return f


def sit_extra(s, t, k):
    # the fore paws come off the ground and up: lift them clear on the way
    for l in ("FL", "FR"):
        s.foot[l] = s.foot[l] + V(0, 0, 0.02 * math.sin(math.pi * k))
    return s


def sit_idle(t):
    """Holding a cone at the mouth and stripping it: the paws turn it, the head bites and tears."""
    s = breathe(SIT.copy(), t, 0.6)
    turn_ = 2 * math.pi * t / 1.0
    for l, sx in (("FL", 1), ("FR", -1)):
        s.hand[l] = s.hand[l] + V(0.003 * math.cos(turn_) * sx, 0.002 * math.sin(turn_), 0.004 * math.sin(turn_ + sx))
    tear = max(0.0, math.sin(2 * math.pi * t / 0.5)) ** 3          # a bite and a tug, twice a second
    s.head[0] += -6 * tear
    s.neck[0] += -2 * tear
    s.head[1] += 8 * math.sin(2 * math.pi * t / 4.0)
    s.head[2] += 6 * math.sin(2 * math.pi * t / 2.0)
    s.jaw = 4 + 8 * max(0.0, math.sin(2 * math.pi * t * 6))
    s = tail_sway(s, t, sway=2, rate=0.25, tip=8)
    s = flick(s, (t - 2.6) / 0.5, 0.5) if 2.6 < t < 3.1 else s
    return s


def lie_extra(s, t, k):
    for l, t0 in (("FL", 0.2), ("FR", 0.35)):
        kk = (k - t0) / 0.35
        if 0 < kk < 1:
            s.foot[l] = s.foot[l] + V(0, 0, 0.015 * math.sin(math.pi * kk))
    return s


def held(pose, amp=1.0, lk=10.0, rate=1.0):
    def f(t):
        s = breathe(pose.copy(), t, amp, 0.7 * rate)
        s = look(s, lk * math.sin(2 * math.pi * t / 5.0), 3 * math.sin(2 * math.pi * t / 3.3))
        s.ears[1] += 12 * bump(t, 3.0, 3.25)
        s = tail_sway(s, t, sway=2, rate=0.2, tip=6)
        return s
    return f


def perch_idle(t):
    s = held(PERCH, 1.0, 22)(t)
    s.tail = [x + 6 * math.sin(2 * math.pi * t / 6.0 - 0.3 * i) for i, x in enumerate(s.tail)]
    s = flick(s, (t - 4.2) / 0.5, 0.6) if 4.2 < t < 4.7 else s
    return s


# leap: crouch, push off, stretched in the air, reach, land (in place; the engine moves the body on its arc)
CROUCH = State()
CROUCH.hip = V(0, 0.006, -0.008)
CROUCH.hp = 2
CROUCH.s1 = [-8, 0, 0]; CROUCH.s2 = [-6, 0, 0]
CROUCH.neck = [8, 0, 0]; CROUCH.head = [-4, 0, 0]
for l in LEGS:
    CROUCH.foot[l] = REST_FOOT[l].copy()
CROUCH.foot["BL"] = REST_FOOT["BL"] + V(0.004, -0.010, 0); CROUCH.foot["BR"] = REST_FOOT["BR"] + V(-0.004, -0.010, 0)
CROUCH.tail = [t + 10 for t in TAIL_REST]
CROUCH.ears = [8, 8]
STRETCH = State()
STRETCH.hip = V(0, 0.0, 0.020)
STRETCH.hp = 8
STRETCH.s1 = [6, 0, 0]; STRETCH.s2 = [4, 0, 0]
STRETCH.neck = [2, 0, 0]; STRETCH.head = [-6, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    STRETCH.foot[l] = V(0.024 * sx, -0.104, 0.050)
    STRETCH.fdir[l] = V(0, -0.6, -1).normalized()
for l, sx in (("BL", 1), ("BR", -1)):
    STRETCH.foot[l] = V(0.030 * sx, 0.132, 0.044)
    STRETCH.fdir[l] = V(0, 1, -0.25).normalized()
STRETCH.tail = [12, 14, 18, 22, 26, 30, 32, 32]
STRETCH.ears = [22, 22]
REACH = STRETCH.copy()
REACH.hp = -6
REACH.s1 = [0, 0, 0]; REACH.s2 = [-2, 0, 0]
REACH.neck = [4, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    REACH.foot[l] = V(0.026 * sx, -0.112, 0.018)
    REACH.fdir[l] = V(0, -0.8, -1).normalized()
for l, sx in (("BL", 1), ("BR", -1)):
    REACH.foot[l] = V(0.034 * sx, 0.110, 0.034)
    REACH.fdir[l] = V(0, -0.2, -1).normalized()
REACH.tail = [16, 20, 28, 36, 44, 52, 54, 50]
LEAP_KEYS = [(0.0, REST), (0.22, CROUCH), (0.34, STRETCH), (0.62, STRETCH), (0.76, REACH), (0.86, CROUCH), (1.0, REST)]


def leap(t):
    for (t0, a), (t1, b) in zip(LEAP_KEYS, LEAP_KEYS[1:]):
        if t <= t1:
            return mix(a, b, smooth((t - t0) / (t1 - t0)))
    return REST.copy()


def groom(t):
    """Sit up, wash the face with both fore paws (strokes from the ears down over the eyes to the nose), drop back."""
    up = smooth(t / 0.45) * (1 - smooth((t - 2.75) / 0.45))
    s = mix(REST, SIT, up)
    s = sit_extra(s, t, up) if t < 0.45 else s
    k = max(0.0, min(1.0, (t - 0.45) / 2.3))
    stroke = 0.5 - 0.5 * math.cos(2 * math.pi * 4 * k)          # four strokes
    on = smooth(k / 0.08) * (1 - smooth((k - 0.92) / 0.08))
    for l, sx in (("FL", 1), ("FR", -1)):
        top = V(0.016 * sx, -0.150, 0.121)                         # beside the eye
        low = V(0.007 * sx, -0.168, 0.099)                         # at the nose
        s.hand[l] = s.hand[l].lerp(top.lerp(low, stroke), on)
        s.hdir[l] = s.hdir[l].lerp(V(-0.3 * sx, -0.2, 1).normalized(), on).normalized()
    s.head[0] += -16 * on - 4 * on * stroke
    s.head[2] += 8 * on * math.sin(2 * math.pi * 2 * k)
    s.ears = [e + 18 * on for e in s.ears]
    s.jaw = 3 * on
    s = tail_sway(s, t, sway=2)
    return s


def alarm(t):
    """Freeze: snap still and tall, hold dead still; then three sharp tail flicks. Ends frozen (alert)."""
    k = smooth(t / 0.18)
    s = mix(REST, ALERT, k)
    for j, t0 in enumerate((1.25, 1.70, 2.15)):
        if t0 < t < t0 + 0.42:
            s = flick(s, (t - t0) / 0.42, 1.4)
            for i in range(NT):
                s.tside[i] += (1 if j % 2 else -1) * 3 * bump(t, t0, t0 + 0.42) * (0.3 + 0.1 * i)
    return s


clip("idle", 5.0, idle, loop=True)
clip("walk", WALK_T, walk, loop=True, speed=WALK_V)
clip("turn.L", 0.8, turn(1))
clip("turn.R", 0.8, turn(-1))
clip("sit", 0.6, blend_clip(REST, SIT, 0.6, sit_extra))
clip("sit.idle", 4.0, sit_idle, loop=True)
clip("stand", 0.5, blend_clip(SIT, REST, 0.5, sit_extra))
clip("lie", 0.9, blend_clip(REST, LIE, 0.9, lie_extra))
clip("lie.idle", 5.0, held(LIE, 1.2, 12, 0.8), loop=True)
clip("rise", 0.7, blend_clip(LIE, REST, 0.7))
clip("climb", CLIMB_T, climb, loop=True, speed=CLIMB_V)
clip("perch.idle", 6.0, perch_idle, loop=True)
clip("leap", 0.9, lambda t: leap(t / 0.9), speed=1.8)
clip("groom", 3.2, groom)
clip("alarm", 2.6, alarm)

rig.animation_data_create()
for tr in list(rig.animation_data.nla_tracks):
    rig.animation_data.nla_tracks.remove(tr)
for name in CLIPS:
    act = bpy.data.actions[name]
    tr = rig.animation_data.nla_tracks.new()
    tr.name = name
    tr.strips.new(name, 0, act)
    tr.mute = True
# ------------------------------------------------------------ prop.cone: a ponderosa cone held in the fore paws
# Modelled in the sit.idle pose (crosswise in the paws, eaten like a cob), then moved back to rest space through
# the left fore paw's pose, and skinned 100% to that paw. The engine shows it only when the behaviour wants it.
CONE_BONE = "leg.FL.3"
CONE_L, CONE_R = 0.076, 0.021                      # length, largest radius (m)
apply(sit_idle(0.0))
tipL, tipR = P["leg.FL.3"].tail.copy(), P["leg.FR.3"].tail.copy()
Mh = P["head"].matrix @ B["head"].matrix_local.inverted()
fwd = (Mh.to_3x3() @ V(0, -1, 0)).normalized()
up = (Mh.to_3x3() @ V(0, 0, 1)).normalized()
ctr = (tipL + tipR) / 2 + fwd * 0.016 + up * 0.004
axis = (tipL - tipR).normalized()                   # across the body, left to right
side2 = axis.cross(fwd).normalized(); fwd2 = side2.cross(axis).normalized()
verts, faces = [], []
NR, NS = 14, 16
for i in range(NR + 1):
    u = -1 + 2 * i / NR                             # -1 base, +1 tip
    r = CONE_R * math.sqrt(max(0.0, 1 - u * u)) * (1 - 0.22 * max(0.0, u)) * (1 + 0.15 * (1 - abs(u)))
    for j in range(NS):
        a_ = 2 * math.pi * j / NS
        bump = 1 + 0.10 * (0.5 + 0.5 * math.cos(4 * a_ + 9 * u + (i % 2) * math.pi))   # rows of scales
        rr = r * bump if 0 < i < NR else 0.0
        verts.append(ctr + axis * (u * CONE_L / 2) + (fwd2 * math.cos(a_) + side2 * math.sin(a_)) * rr)
for i in range(NR):
    for j in range(NS):
        a0, a1 = i * NS + j, i * NS + (j + 1) % NS
        b0, b1 = a0 + NS, a1 + NS
        faces += [(a0, a1, b1), (a0, b1, b0)]
Mp = P[CONE_BONE].matrix @ B[CONE_BONE].matrix_local.inverted()      # rest -> posed for the paw
Mi = Mp.inverted()
cme = bpy.data.meshes.new("prop.cone")
cme.from_pydata([tuple(Mi @ v) for v in verts], [], faces)
cme.validate(); cme.update()
import bmesh as _bm
bm_ = _bm.new(); bm_.from_mesh(cme); _bm.ops.remove_doubles(bm_, verts=bm_.verts, dist=1e-6)
_bm.ops.recalc_face_normals(bm_, faces=bm_.faces); bm_.to_mesh(cme); bm_.free()
for p_ in cme.polygons:
    p_.use_smooth = True
cone = bpy.data.objects.new("prop.cone", cme); sc.collection.objects.link(cone)
cone.vertex_groups.new(name=CONE_BONE).add(list(range(len(cme.vertices))), 1.0, 'REPLACE')
cone.parent = rig
m_ = cone.modifiers.new("Armature", 'ARMATURE'); m_.object = rig
print("CONE tris", len(cme.polygons), "centre (sit.idle)", [round(x, 3) for x in ctr], "paw gap", round((tipL - tipR).length, 3))

apply(REST)
rig["galley_clips"] = str(CLIPS)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "anim.blend"))
print("SAVED anim.blend")
