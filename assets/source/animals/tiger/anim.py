"""Step 4 of the tiger: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Every clip is in place: the root never moves; the ground slides back under the feet in a gait. A pose is a State:
hips and spine, neck and head, jaw, ears, tail, shoulder roll, and for each foot where its toe stands and which way
its paw (front) or hock-to-ball bone (hind) points. Feet are placed with IK, then the paw/hock is turned to point.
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
rig = bpy.data.objects["tiger"]
P = rig.pose.bones
B = rig.data.bones
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)

LEGS = ("FL", "FR", "BL", "BR")


def V(*a):
    return Vector(a)


def rest_head(n):
    return B[n].head_local.copy()


def rest_tail(n):
    return B[n].tail_local.copy()


def end_bone(leg):           # the bone whose tail is the toe/ball we place
    return f"leg.{leg}.3" if leg[0] == "F" else f"leg.{leg}.2"


def dir_bone(leg):           # the bone we point: front paw, hind hock-to-ball
    return f"leg.{leg}.3" if leg[0] == "F" else f"leg.{leg}.2"


REST_FOOT = {l: rest_tail(end_bone(l)) for l in LEGS}
REST_DIR = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).normalized() for l in LEGS}
DIR_LEN = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).length for l in LEGS}


class State:
    def __init__(self):
        self.hip = V(0, 0, 0)        # move of spine.0 (world)
        self.hp = 0.0                # hip pitch, nose up (deg)
        self.hr = 0.0                # hip roll
        self.hy = 0.0                # hip yaw (to the left)
        self.s1 = [0.0, 0.0, 0.0]    # spine.1 pitch up, yaw left, roll
        self.s2 = [0.0, 0.0, 0.0]
        self.neck = [0.0, 0.0, 0.0]  # pitch up, yaw left, roll
        self.head = [0.0, 0.0, 0.0]
        self.jaw = 0.0               # open (deg)
        self.ears = [0.0, 0.0]       # back (deg) L, R
        self.ear_out = [0.0, 0.0]
        self.tail = [0.0] * 6        # lift per bone (deg, up)
        self.tside = [0.0] * 6       # swing per bone (deg, to the left)
        self.scap = [0.0, 0.0]       # shoulder roll L, R (deg, blade up)
        self.foot = {l: REST_FOOT[l].copy() for l in LEGS}
        self.fdir = {l: REST_DIR[l].copy() for l in LEGS}
        self.toe = {l: 0.0 for l in LEGS}   # hind toes / front paw curl (deg)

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
                    if k == "fdir":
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


# ------------------------------------------------------------ applying a state to the rig
AX_X, AX_Y, AX_Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)


def rot(pb, pitch_up=0.0, yaw_left=0.0, roll=0.0):
    """Turn a bone about armature axes through its rest frame: pitch up (nose up), yaw to the left, roll."""
    R = pb.bone.matrix_local.to_quaternion()
    q = Quaternion(AX_Z, math.radians(yaw_left)) @ Quaternion(AX_X, math.radians(-pitch_up)) @ Quaternion(AX_Y, math.radians(roll))
    pb.rotation_quaternion = R.inverted() @ q @ R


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
    rot(P["jaw"], -s.jaw)       # positive opens: the jaw swings down
    for i, side in enumerate("LR"):
        sx = 1 if side == "L" else -1
        R = P[f"ear.{side}"].bone.matrix_local.to_quaternion()
        q = Quaternion(AX_X, math.radians(-s.ears[i])) @ Quaternion(AX_Y, math.radians(sx * s.ear_out[i]))
        P[f"ear.{side}"].rotation_quaternion = R.inverted() @ q @ R
        rot(P[f"leg.F{side}.0"], pitch_up=s.scap[i])
    for i in range(6):
        rot(P[f"tail.{i}"], s.tail[i], s.tside[i])
    bpy.context.view_layer.update()
    # feet: put each IK target where the chain must end so the pointed bone lands on the toe
    for l in LEGS:
        db = dir_bone(l)
        chain_end = s.foot[l] - s.fdir[l] * DIR_LEN[l]
        ik = P[f"ik.{l}"]
        put_loc(ik, chain_end - ik.bone.head_local)
    bpy.context.view_layer.update()
    for l in LEGS:
        pb = P[dir_bone(l)]
        q = REST_DIR[l].rotation_difference(s.fdir[l])
        Mr = (q.to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
        Mr.translation = pb.matrix.translation
        pb.matrix = Mr
    bpy.context.view_layer.update()
    for l in LEGS:
        if l[0] == "B":                           # hind toes: flat to the ground, plus curl
            pb = P[f"leg.{l}.3"]
            Mr = (Quaternion(AX_X, math.radians(s.toe[l])).to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
            Mr.translation = pb.matrix.translation
            pb.matrix = Mr
    bpy.context.view_layer.update()


KEYED = [pb for pb in P if pb.bone.use_deform or pb.name.startswith("ik.")]


def key(frame):
    for pb in KEYED:
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        pb.keyframe_insert("location", frame=frame)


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


def iter_fcurves(act):
    if hasattr(act, "fcurves") and len(getattr(act, "fcurves", [])):
        return list(act.fcurves)
    out = []
    for layer in act.layers:
        for strip in layer.strips:
            for cb in strip.channelbags:
                out += list(cb.fcurves)
    return out


# ------------------------------------------------------------ the poses
def breathe(s, t, amp=1.0, rate=0.32):
    b = math.sin(2 * math.pi * rate * t)
    s.s1[0] += 0.6 * amp * b
    s.s2[0] -= 0.4 * amp * b
    return s


def tail_hang(s, t, sway=4.0, rate=0.23, tip=6.0):
    for i in range(6):
        s.tside[i] += sway * (0.3 + 0.15 * i) * math.sin(2 * math.pi * rate * t - 0.5 * i)
    s.tside[5] += tip * math.sin(2 * math.pi * rate * 2.3 * t)
    return s


# SIT: rump down onto the hocks, chest up on straight fore legs, head level
SIT = State()
SIT.hip = V(0, 0.02, -0.46)
SIT.hp = 30
SIT.s1 = [-4, 0, 0]
SIT.s2 = [-8, 0, 0]
SIT.neck = [-4, 0, 0]
SIT.head = [-10, 0, 0]
for l, sx in (("BL", 1), ("BR", -1)):
    SIT.foot[l] = REST_FOOT[l] + V(0.02 * sx, -0.06, 0)
    SIT.fdir[l] = V(0.05 * sx, -1, -0.03).normalized()      # hock bone flat on the ground, pointing forward
    SIT.toe[l] = 0
for l in ("FL", "FR"):
    SIT.foot[l] = REST_FOOT[l] + V(0, 0.04, 0)
SIT.tail = [-55, -30, -10, 0, 8, 14]
SIT.tside = [0, 10, 25, 30, 30, 25]

# LIE: the sphinx: belly down, fore arms flat out in front, hind legs folded under the hips, head up
LIE = State()
LIE.hip = V(0, 0.0, -0.38)
LIE.hp = 2
LIE.s1 = [2, 0, 0]
LIE.s2 = [8, 0, 0]
LIE.neck = [10, 0, 0]
LIE.head = [-14, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    LIE.foot[l] = V(0.15 * sx, -0.78, 0.03)
    LIE.fdir[l] = V(0.03 * sx, -1, -0.12).normalized()
for l, sx in (("BL", 1), ("BR", -1)):
    LIE.foot[l] = V(0.20 * sx, 0.40, 0.03)
    LIE.fdir[l] = V(0.25 * sx, -1, -0.05).normalized()
LIE.tail = [-60, -25, -5, 0, 5, 10]
LIE.tside = [5, 15, 25, 25, 20, 15]

# SOAK: in the pool: lower, chin up, so only head and shoulders stand out of the water
SOAK = LIE.copy()
SOAK.hip = V(0, 0.0, -0.47)
SOAK.s2 = [9, 0, 0]
SOAK.neck = [16, 0, 0]
SOAK.head = [-12, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    SOAK.foot[l] = V(0.16 * sx, -0.66, 0.03)
SOAK.tail = [-70, -10, 0, 0, 0, 0]
SOAK.tside = [0, 10, 15, 15, 15, 10]

WALK_HEAD = dict(neck=[-12, 0, 0], head=[9, 0, 0])


def gait(t, T, duty, offsets, sweep, lift, bob, roll, hind_lift=None, head=None):
    s = REST.copy()
    u0 = (t / T) % 1.0
    for l in LEGS:
        u = (u0 + offsets[l]) % 1.0
        base = REST_FOOT[l].copy()
        if l[0] == "B":
            base.y -= 0.03
        if u < duty:                                  # stance: the foot slides back at the speed
            k = u / duty
            y = base.y - sweep / 2 + sweep * k       # forward is -y: from front (-) to back (+)
            z = base.z
            heel = 0.0
            if l[0] == "B":
                heel = 22 * smooth((k - 0.65) / 0.35)  # the hock rises before the foot lifts
            curl = 0.0
        else:                                         # swing: up and forward
            k = (u - duty) / (1 - duty)
            e = ease(k)
            y = base.y + sweep / 2 - sweep * e
            z = base.z + (lift if l[0] == "F" else (hind_lift or lift)) * math.sin(math.pi * k) ** 1.2
            heel = 22 * (1 - smooth(k / 0.5))
            curl = 75 * math.sin(math.pi * min(1, k * 1.15))
        s.foot[l] = V(base.x, y, z)
        if l[0] == "F":
            d = REST_DIR[l].copy()
            q = Quaternion(AX_X, math.radians(curl))       # paw curls back under in the swing
            s.fdir[l] = (q @ d).normalized()
        else:
            q = Quaternion(AX_X, math.radians(heel + 0.4 * curl))
            s.fdir[l] = (q @ REST_DIR[l]).normalized()
            s.toe[l] = 0.5 * curl
    # body: a small rise twice a cycle, the shoulders roll with the fore legs, the hips sway
    ph = 2 * math.pi * u0
    s.hip = V(0, 0, -0.012 + bob * math.cos(2 * ph))
    s.hr = roll * math.sin(ph + offsets["BL"] * 2 * math.pi)
    s.s2[2] = -roll * 0.8 * math.sin(ph + offsets["FL"] * 2 * math.pi)
    for i, l in enumerate(("FL", "FR")):
        uu = (u0 + offsets[l]) % 1.0
        s.scap[i] = 7 * math.sin(2 * math.pi * uu)
    s.s1[1] = 1.5 * math.sin(ph)
    hd = head or WALK_HEAD
    s.neck = [hd["neck"][0] + 1.5 * math.cos(2 * ph), 1.2 * math.sin(ph), 0]
    s.head = [hd["head"][0] - 1.5 * math.cos(2 * ph), -1.2 * math.sin(ph), 0]
    for i in range(6):
        s.tail[i] = [-8, 4, 6, 6, 8, 10][i]
        s.tside[i] = 3 * (0.4 + 0.2 * i) * math.sin(ph - 0.6 * i)
    s.ears = [6, 6]
    return s


def idle(t):
    s = breathe(REST.copy(), t)
    look = 9 * math.sin(2 * math.pi * t / 4.0)
    s.neck[1] = look * 0.6
    s.head[1] = look * 0.5
    s.head[0] = 2 * math.sin(2 * math.pi * t / 4.0 * 2)
    flick = max(0.0, math.sin(2 * math.pi * (t - 2.6) / 0.5)) if 2.6 < t < 2.85 else 0.0
    s.ears = [25 * flick, 0]
    s = tail_hang(s, t, rate=0.25, tip=8)
    return s


def turn(sign):
    def f(t):
        T = 1.2
        k = t / T
        bend = math.sin(math.pi * k)                    # the body curves into the turn and out again
        s = REST.copy()
        s.hy = sign * 6 * bend
        s.s1[1] = sign * 9 * bend
        s.s2[1] = sign * 11 * bend
        s.neck[1] = sign * 18 * bend
        s.head[1] = sign * 12 * bend
        s.hr = -sign * 3 * bend
        # the fore feet step to the side of the turn, one after the other; the hind feet shuffle the other way
        for l, t0 in (("FL", 0.1), ("FR", 0.3), ("BR", 0.45), ("BL", 0.65)):
            kk = smooth((k - t0) / 0.3)
            sx = 1 if l[1] == "L" else -1
            out = (sign * 0.16 if l[0] == "F" else -sign * 0.10) * math.sin(math.pi * kk)
            lift = 0.08 * math.sin(math.pi * min(1, max(0, (k - t0) / 0.3)))
            s.foot[l] = REST_FOOT[l] + V(out, 0, lift)
        s = tail_hang(s, t)
        for i in range(6):
            s.tside[i] -= sign * 8 * bend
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
    # the fore feet do not move; the hind toes stay; the tail sweeps round as the rump goes down
    return s


def lie_extra(s, t, k):
    # the fore paws walk out: lift them on the way so they do not drag
    for l, t0 in (("FL", 0.2), ("FR", 0.4)):
        kk = (t / 1.6 - t0) / 0.35
        if 0 < kk < 1:
            s.foot[l] = s.foot[l] + V(0, 0, 0.06 * math.sin(math.pi * kk))
    return s


def held(pose, amp=1.0, look=8.0, ears=True):
    def f(t):
        s = breathe(pose.copy(), t, amp)
        lk = look * math.sin(2 * math.pi * t / 5.0)
        s.neck[1] += 0.5 * lk
        s.head[1] += 0.6 * lk
        if ears and 3.1 < t < 3.4:
            s.ears[1] = 22 * math.sin(math.pi * (t - 3.1) / 0.3)
        s = tail_hang(s, t, sway=2.5, rate=0.2, tip=10)
        return s
    return f


def sniff(t):
    # head down to something at nose height in front (a trunk, a scent), little sniffs, then up
    T = 2.6
    down = smooth(t / 0.6) * (1 - smooth((t - 2.0) / 0.6))
    s = REST.copy()
    s.neck = [-38 * down, 0, 0]
    s.head = [-8 * down + 3 * down * max(0, math.sin(2 * math.pi * 3.2 * t)) * (0.6 < t < 2.0), 0, 0]
    s.s2[0] = -4 * down
    s.ears = [-10 * down, -10 * down]
    s = tail_hang(s, t, sway=3, rate=0.4)
    return s


def yawn(t):
    # head lifts, the jaw drops wide, ears go back, hold, then close and settle
    open_ = smooth((t - 0.35) / 0.55) * (1 - smooth((t - 1.6) / 0.5))
    up = smooth(t / 0.6) * (1 - smooth((t - 1.8) / 0.6))
    s = breathe(REST.copy(), t)
    s.neck = [10 * up, 0, 0]
    s.head = [22 * up, 0, -6 * open_]
    s.jaw = 36 * open_
    s.ears = [30 * open_, 30 * open_]
    s.ear_out = [15 * open_, 15 * open_]
    s = tail_hang(s, t, sway=2)
    return s


def soak_in(t):
    k = smooth(t / 2.0)
    s = mix(REST, SOAK, k)
    for l, t0 in (("FL", 0.25), ("FR", 0.45)):
        kk = (t / 2.0 - t0) / 0.3
        if 0 < kk < 1:
            s.foot[l] = s.foot[l] + V(0, 0, 0.06 * math.sin(math.pi * kk))
    return s


# ------------------------------------------------------------ the clips
WALK = dict(T=1.1, duty=0.62, sweep=1.1 * 0.62 * 1.1)
TROT = dict(T=19 / 30, duty=0.45, sweep=2.4 * 0.45 * 19 / 30)
clip("idle", 6.0, idle, loop=True)
clip("walk", WALK["T"], lambda t: gait(t, WALK["T"], WALK["duty"], {"BL": 0.0, "FL": 0.25, "BR": 0.5, "FR": 0.75},
                                        WALK["sweep"], 0.11, 0.012, 3.0, hind_lift=0.10), loop=True, speed=1.1)
clip("trot", TROT["T"], lambda t: gait(t, TROT["T"], TROT["duty"], {"BL": 0.0, "FR": 0.04, "BR": 0.5, "FL": 0.54},
                                        TROT["sweep"], 0.15, 0.02, 2.0, hind_lift=0.13,
                                        head=dict(neck=[-6, 0, 0], head=[5, 0, 0])), loop=True, speed=2.4)
clip("turn.L", 1.2, turn(1))
clip("turn.R", 1.2, turn(-1))
clip("sit", 1.3, blend_clip(REST, SIT, 1.3, sit_extra))
clip("sit.idle", 5.0, held(SIT), loop=True)
clip("stand", 1.0, blend_clip(SIT, REST, 1.0))
clip("lie", 1.6, blend_clip(REST, LIE, 1.6, lie_extra))
clip("lie.idle", 6.0, held(LIE, amp=1.3, look=12), loop=True)
clip("rise", 1.4, blend_clip(LIE, REST, 1.4))
clip("sniff", 2.6, sniff)
clip("yawn", 2.4, yawn)
clip("soak.in", 2.0, soak_in)
clip("soak.idle", 6.0, held(SOAK, amp=0.8, look=14), loop=True)
clip("soak.out", 1.6, blend_clip(SOAK, REST, 1.6))

# every action on its own NLA track so the exporter writes each one as an animation
rig.animation_data_create()
for tr in list(rig.animation_data.nla_tracks):
    rig.animation_data.nla_tracks.remove(tr)
for name in CLIPS:
    act = bpy.data.actions[name]
    tr = rig.animation_data.nla_tracks.new()
    tr.name = name
    st = tr.strips.new(name, 0, act)
    tr.mute = True
apply(REST)
rig["galley_clips"] = str(CLIPS)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "anim.blend"))
print("SAVED anim.blend")
