"""Step 4 of the bear: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Every clip is in place: the root never moves; in a gait the ground slides back under the feet at the clip's speed.
A pose is a State: hips (move and pitch/roll/yaw), spine, neck and head, jaw, ears, tail, shoulder-blade swing, and
for each foot where its toe stands and which way its paw (front) or heel-to-ball bone (hind) points. Feet are placed
with IK, then the paw / foot bone is turned to point. A fore foot can also hang from its shoulder (fw = 1): then it
goes to the posed shoulder joint plus `fhang` and points along `hdir` (the bear reared, sitting, or digging).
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
rig = bpy.data.objects["bear"]
P = rig.pose.bones
B = rig.data.bones
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)

LEGS = ("FL", "FR", "BL", "BR")
NT = 2                       # tail bones


def V(*a):
    return Vector(a)


def rest_head(n):
    return B[n].head_local.copy()


def rest_tail(n):
    return B[n].tail_local.copy()


def dir_bone(leg):           # the bone we point and whose tail is the toe/ball we place: fore paw, hind heel-to-ball
    return f"leg.{leg}.3" if leg[0] == "F" else f"leg.{leg}.2"


REST_FOOT = {l: rest_tail(dir_bone(l)) for l in LEGS}
REST_DIR = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).normalized() for l in LEGS}
DIR_LEN = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).length for l in LEGS}
HANG_DIR = V(0, -0.35, -1).normalized()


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
        self.tail = [0.0] * NT       # lift per bone (deg, up)
        self.tside = [0.0] * NT      # swing per bone (deg, to the left)
        self.scap = [0.0, 0.0]       # shoulder blade swing L, R (deg, shoulder joint forward)
        self.foot = {l: REST_FOOT[l].copy() for l in LEGS}
        self.fdir = {l: REST_DIR[l].copy() for l in LEGS}
        self.toe = {l: 0.0 for l in LEGS}   # hind toes curl (deg)
        self.fw = {l: 0.0 for l in ("FL", "FR")}                     # 1: the fore foot hangs from its shoulder
        self.fhang = {l: V(0, -0.10, -0.40) for l in ("FL", "FR")}    # where it hangs, from the shoulder joint
        self.hdir = {l: HANG_DIR.copy() for l in ("FL", "FR")}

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
    """0 outside [a, b], a smooth hump of 1 in the middle."""
    if t <= a or t >= b:
        return 0.0
    return math.sin(math.pi * (t - a) / (b - a)) ** 2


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
    for i in range(NT):
        rot(P[f"tail.{i}"], s.tail[i], s.tside[i])
    bpy.context.view_layer.update()
    # feet: put each IK target where the chain must end so the pointed bone lands on the toe
    foot, fdir = dict(s.foot), dict(s.fdir)
    for l in ("FL", "FR"):
        w = s.fw[l]
        if w > 1e-4:
            shoulder = P[f"leg.{l}.1"].head.copy()
            foot[l] = foot[l].lerp(shoulder + s.fhang[l], w)
            fdir[l] = fdir[l].lerp(s.hdir[l], w).normalized()
    for l in LEGS:
        chain_end = foot[l] - fdir[l] * DIR_LEN[l]
        ik = P[f"ik.{l}"]
        put_loc(ik, chain_end - ik.bone.head_local)
    bpy.context.view_layer.update()
    for l in LEGS:
        pb = P[dir_bone(l)]
        q = REST_DIR[l].rotation_difference(fdir[l])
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


def iter_fcurves(act):
    if hasattr(act, "fcurves") and len(getattr(act, "fcurves", [])):
        return list(act.fcurves)
    out = []
    for layer in act.layers:
        for strip in layer.strips:
            for cb in strip.channelbags:
                out += list(cb.fcurves)
    return out


def clip(name, seconds, fn, loop=False, speed=None, fade=None):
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
    if fade:
        extras["fadeIn"], extras["fadeOut"] = float(fade[0]), float(fade[1])
    CLIPS[name] = extras
    rig.animation_data.action = None
    print("CLIP", name, n, "frames", extras)


# ------------------------------------------------------------ small motions
def breathe(s, t, amp=1.0, rate=0.28):
    b = math.sin(2 * math.pi * rate * t)
    s.s1[0] += 0.7 * amp * b
    s.s2[0] -= 0.5 * amp * b
    return s


def tail_flick(s, t, amp=6.0, rate=0.3):
    for i in range(NT):
        s.tside[i] += amp * math.sin(2 * math.pi * rate * t - 0.6 * i)
    return s


def sniffs(t, t0, t1, rate=3.4, amp=3.0):
    """Quick small nose lifts (degrees of head pitch) between t0 and t1."""
    if t <= t0 or t >= t1:
        return 0.0
    env = smooth((t - t0) / 0.25) * (1 - smooth((t - t1 + 0.25) / 0.25))
    return amp * env * max(0.0, math.sin(2 * math.pi * rate * (t - t0)))


# ------------------------------------------------------------ poses
# SIT: back on the haunches like a person: rump on the ground, back upright, hind legs out in front with the soles
# forward, fore paws resting on the hind feet
SIT = State()
SIT.hip = V(0, 0.02, -0.395)
SIT.hp = 62
SIT.s1 = [-4, 0, 0]
SIT.s2 = [-4, 0, 0]
SIT.neck = [-16, 0, 0]
SIT.head = [-8, 0, 0]
for l, sx in (("BL", 1), ("BR", -1)):
    SIT.foot[l] = V(0.25 * sx, 0.12, 0.19)
    SIT.fdir[l] = V(0.25 * sx, -0.30, 1.0).normalized()       # heel down in front, toes up: the sole faces forward
    SIT.toe[l] = -10
for l, sx in (("FL", 1), ("FR", -1)):
    SIT.fw[l] = 1.0
    SIT.fhang[l] = V(0.02 * sx, -0.14, -0.40)
    SIT.hdir[l] = V(0, -0.55, -1).normalized()
SIT.tail = [-20, -10]

# LIE: belly down, fore arms flat out in front, hind legs folded to the sides, head up
LIE = State()
LIE.hip = V(0, 0.0, -0.26)
LIE.hp = 0
LIE.s1 = [1, 0, 0]
LIE.s2 = [3, 0, 0]
LIE.neck = [2, 0, 0]
LIE.head = [-4, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    LIE.foot[l] = V(0.17 * sx, -0.56, 0.045)
    LIE.fdir[l] = V(0.05 * sx, -1, -0.03).normalized()
for l, sx in (("BL", 1), ("BR", -1)):
    LIE.foot[l] = V(0.30 * sx, 0.36, 0.07)
    LIE.fdir[l] = V(0.35 * sx, -1, -0.05).normalized()
LIE.tail = [-10, -5]

# REAR: up on the hind legs, a little forward of upright, knees soft, fore paws hanging in front of the chest,
# head level with the nose lifted
REAR = State()
REAR.hip = V(0, 0.0, -0.05)
REAR.hp = 66
REAR.s1 = [6, 0, 0]
REAR.s2 = [4, 0, 0]
REAR.neck = [-30, 0, 0]
REAR.head = [-8, 0, 0]
REAR.ears = [-8, -8]
for l, sx in (("FL", 1), ("FR", -1)):
    REAR.fw[l] = 1.0
    REAR.fhang[l] = V(0.03 * sx, -0.26, -0.28)      # the fore arms held out in front of the chest, paws limp
    REAR.hdir[l] = V(0, -0.20, -1).normalized()
REAR.scap = [14, 14]
REAR.tail = [-25, -10]

# LEAN: reared with the back against a trunk behind it, leaning back onto it, knees bent
LEAN = REAR.copy()
LEAN.hip = V(0, 0.03, -0.10)
LEAN.hp = 80
LEAN.s1 = [7, 0, 0]
LEAN.s2 = [3, 0, 0]
LEAN.neck = [-40, 0, 0]
LEAN.head = [-6, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    LEAN.fhang[l] = V(0.05 * sx, -0.20, -0.32)
for l, sx in (("BL", 1), ("BR", -1)):
    LEAN.foot[l] = REST_FOOT[l] + V(0.03 * sx, -0.06, 0)
    LEAN.fdir[l] = (V(0.15 * sx, 0, 0) + REST_DIR[l]).normalized()   # toes out a little


# ------------------------------------------------------------ gaits
def gait(t, T, duty, offsets, sweep, lift, bob, roll, head, hind_lift=None, scap=12.0, shift=(0.02, 0.03),
         nod=2.0, sway=0.0):
    s = REST.copy()
    u0 = (t / T) % 1.0
    for l in LEGS:
        u = (u0 + offsets[l]) % 1.0
        base = REST_FOOT[l].copy()
        base.y += shift[0] if l[0] == "F" else shift[1]       # strides centred a little back: more reach in front
        if u < duty:                                  # stance: the foot slides back at the speed
            k = u / duty
            y = base.y - sweep / 2 + sweep * k       # forward is -y: from front (-) to back (+)
            z = base.z
            heel = 28 * smooth((k - 0.62) / 0.38)    # the heel (hind) / wrist (fore) rises before the foot lifts
            curl = 0.0
        else:                                         # swing: up and forward
            k = (u - duty) / (1 - duty)
            e = ease(k)
            y = base.y + sweep / 2 - sweep * e
            z = base.z + (lift if l[0] == "F" else (hind_lift or lift)) * math.sin(math.pi * k) ** 1.2
            heel = 28 * (1 - smooth(k / 0.45))
            curl = (70 if l[0] == "F" else 30) * math.sin(math.pi * min(1, k * 1.15))
        s.foot[l] = V(base.x, y, z)
        q = Quaternion(AX_X, math.radians(heel + curl))
        s.fdir[l] = (q @ REST_DIR[l]).normalized()
        if l[0] == "B":
            s.toe[l] = 0.8 * curl - 0.5 * heel
        else:
            i = 0 if l == "FL" else 1
            s.scap[i] = scap * (base.y - y) / (sweep / 2)    # the shoulder blade swings with the foot
    # body: a small dip at each foot fall, the rolling bear walk, a nod with the fore feet
    ph = 2 * math.pi * u0
    s.hip = V(sway * math.sin(ph + 2 * math.pi * offsets["BL"]), 0, -0.012 + bob * math.cos(2 * ph))
    s.hr = roll * math.sin(ph + offsets["BL"] * 2 * math.pi)
    s.s2[2] = -roll * 0.8 * math.sin(ph + offsets["FL"] * 2 * math.pi)
    s.s1[1] = 2.0 * math.sin(ph)
    s.hy = 1.5 * math.sin(ph + offsets["BL"] * 2 * math.pi)
    nd = nod * math.cos(2 * (ph + 2 * math.pi * offsets["FL"]))
    s.neck = [head["neck"][0] + nd, 2.0 * math.sin(ph), 0]
    s.head = [head["head"][0] - 0.6 * nd, -1.5 * math.sin(ph), 0]
    for i in range(NT):
        s.tail[i] = -5
        s.tside[i] = 4 * math.sin(ph - 0.6 * i)
    s.ears = [4, 4]
    return s


def idle(t):
    s = breathe(REST.copy(), t)
    look = 10 * math.sin(2 * math.pi * t / 6.0)
    s.neck[1] = look * 0.6
    s.head[1] = look * 0.5
    s.neck[0] = -3 + 2 * math.sin(2 * math.pi * t / 6.0 * 2)
    s.head[0] = sniffs(t, 1.6, 2.6, amp=4) + sniffs(t, 4.4, 5.2, amp=3)
    s.ears = [18 * bump(t, 2.9, 3.2), 14 * bump(t, 5.4, 5.65)]
    # a slow weight shift side to side
    s.hip = V(0.012 * math.sin(2 * math.pi * t / 6.0), 0, 0)
    s.hr = 1.5 * math.sin(2 * math.pi * t / 6.0)
    s = tail_flick(s, t, amp=4, rate=1 / 3)
    return s


def turn(sign):
    def f(t):
        T = 1.3
        k = t / T
        bend = math.sin(math.pi * k)                    # the body curves into the turn and out again
        s = REST.copy()
        s.hy = sign * 6 * bend
        s.s1[1] = sign * 9 * bend
        s.s2[1] = sign * 11 * bend
        s.neck[1] = sign * 18 * bend
        s.head[1] = sign * 10 * bend
        s.neck[0] = -6 * bend
        s.hr = -sign * 3 * bend
        # the fore feet step to the side of the turn, one after the other; the hind feet shuffle the other way
        for l, t0 in (("FL", 0.08), ("FR", 0.28), ("BR", 0.45), ("BL", 0.62)):
            kk = smooth((k - t0) / 0.3)
            out = (sign * 0.14 if l[0] == "F" else -sign * 0.09) * math.sin(math.pi * kk)
            lift = 0.08 * math.sin(math.pi * min(1, max(0, (k - t0) / 0.3)))
            s.foot[l] = REST_FOOT[l] + V(out, 0, lift)
        s = tail_flick(s, t, amp=4)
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


def lift_feet(legs_t0, T, h=0.07, w=0.35):
    """Lift the given feet in an arc on their way, so they do not drag: [(leg, start as a fraction of T)]."""
    def extra(s, t, k):
        for l, t0 in legs_t0:
            kk = (t / T - t0) / w
            if 0 < kk < 1:
                s.foot[l] = s.foot[l] + V(0, 0, h * math.sin(math.pi * kk))
        return s
    return extra


def held(pose, amp=1.0, look=8.0, ears=True, head_amp=0.0):
    def f(t):
        s = breathe(pose.copy(), t, amp)
        lk = look * math.sin(2 * math.pi * t / 5.0)
        s.neck[1] += 0.5 * lk
        s.head[1] += 0.6 * lk
        s.head[0] += head_amp * math.sin(2 * math.pi * t / 5.0 * 2)
        if ears:
            s.ears[1] += 18 * bump(t, 3.1, 3.4)
            s.ears[0] += 14 * bump(t, 1.2, 1.45)
        s = tail_flick(s, t, amp=3, rate=0.2)
        return s
    return f


# REAR: the body pitches up over the hips; the fore paws push off and hang
def rear(t):
    T = 1.5
    k = smooth(t / T)
    s = mix(REST, REAR, k)
    # the fore paws: push off early, then hang from the shoulders
    w = smooth((t - 0.15) / 0.55)
    for l in ("FL", "FR"):
        s.fw[l] = w
    # a little dip and push from the hind legs as the weight goes back
    s.hip = s.hip + V(0, 0.02 * bump(t, 0.0, 0.9), -0.04 * bump(t, 0.0, 0.8))
    s.neck[0] -= 6 * bump(t, 0.1, 0.9)
    return s


def rear_idle(t):
    s = REAR.copy()
    s = breathe(s, t, 1.2)
    # sniffing the air: the nose lifts in quick little pulls, the head swings slowly toward the scent and back
    lk = 12 * math.sin(2 * math.pi * t / 4.0)
    s.neck[1] += 0.5 * lk
    s.head[1] += 0.5 * lk
    up = 8 * bump(t, 0.6, 3.4)
    s.head[0] += up + sniffs(t, 0.6, 1.8, rate=3.6, amp=4) + sniffs(t, 2.3, 3.5, rate=3.6, amp=4)
    s.jaw = 4 * bump(t, 1.1, 1.5) + 4 * bump(t, 2.8, 3.2)
    # balance: the upright body sways a little, the hanging fore paws swing with it
    sw = math.sin(2 * math.pi * t / 4.0)
    s.hr += 2.0 * sw
    s.s1[2] -= 1.0 * sw
    s.hp += 1.5 * math.sin(2 * math.pi * t / 2.0)
    for l, sx in (("FL", 1), ("FR", -1)):
        s.fhang[l] = s.fhang[l] + V(0.02 * sw, 0.015 * math.sin(2 * math.pi * t / 2.0 + sx), 0)
    s.ears = [-8 + 10 * bump(t, 2.0, 2.3), -8]
    return s


def drop(t):
    T = 1.2
    k = smooth(t / T)
    s = mix(REAR, REST, k)
    w = 1 - smooth((t - 0.35) / 0.6)        # the fore paws reach for the ground and land
    for l in ("FL", "FR"):
        s.fw[l] = w
    s.hip = s.hip + V(0, 0, -0.03 * bump(t, 0.7, 1.2))   # the landing
    s.neck[0] += 4 * bump(t, 0.7, 1.2)
    return s


# DIG: one fore paw hooks a log or rock in front and flips it toward the bear, then the nose goes down after the
# ants: little sniffs and licks
DIG_PAW = "FL"


def dig(t):
    s = breathe(REST.copy(), t, 0.6)
    down = smooth(t / 0.5) * (1 - smooth((t - 1.45) / 0.3))          # head lowered to watch the paw
    nose = smooth((t - 1.45) / 0.4) * (1 - smooth((t - 3.0) / 0.55))  # nose right down to the spot
    s.s2[0] = -3 * down - 8 * nose
    s.neck = [-14 * down - 40 * nose, 0, 0]
    s.head = [6 * down + 2 * nose + sniffs(t, 1.9, 2.9, rate=3.0, amp=-4), 0, 0]
    s.jaw = 7 * (bump(t, 2.05, 2.35) + bump(t, 2.5, 2.8))
    s.ears = [-6 * down, -6 * down]
    # the weight goes back a little on the pull
    s.hip = V(0, 0.03 * bump(t, 0.9, 1.7), -0.015 * down)
    for l in ("FL", "FR"):
        s.foot[l] = s.foot[l] + V(0, 0, 0)
    l = DIG_PAW
    sx = 1 if l[1] == "L" else -1
    rest = REST_FOOT[l]
    # reach over the log (0.25 to 0.7 s), set the claws down on its far side (0.7 to 0.95 s),
    # hook and pull it over toward the chest (0.95 to 1.3 s), back down beside it (1.3 to 1.65 s)
    keys = [(0.0, rest, REST_DIR[l]),
            (0.25, rest + V(0.01 * sx, -0.01, 0.07), V(0, -0.5, -1)),
            (0.55, V(0.19 * sx, -0.40, 0.17), V(0, -0.8, -0.6)),
            (0.8, V(0.19 * sx, -0.42, 0.06), V(0, -0.3, -1)),
            (0.95, V(0.19 * sx, -0.40, 0.05), V(0, 0.2, -1)),
            (1.25, V(0.20 * sx, -0.26, 0.24), V(0, 0.9, -0.4)),
            (1.4, V(0.20 * sx, -0.24, 0.18), V(0, 0.4, -1)),
            (1.7, rest + V(0.02 * sx, -0.04, 0.0), REST_DIR[l]),
            (3.7, rest, REST_DIR[l])]
    for (ta, pa, da), (tb, pb, db) in zip(keys, keys[1:]):
        if ta <= t <= tb:
            kk = smooth((t - ta) / (tb - ta))
            s.foot[l] = pa.lerp(pb, kk)
            s.fdir[l] = da.normalized().lerp(db.normalized(), kk).normalized()
            break
    i = 0 if l == "FL" else 1
    s.scap[i] = 14 * bump(t, 0.3, 1.05) - 8 * bump(t, 1.0, 1.5)
    # the body leans onto the other fore leg while one paw works
    s.hr = -sx * 3 * bump(t, 0.2, 1.7)
    s.s2[2] = sx * 3 * bump(t, 0.2, 1.7)
    s = tail_flick(s, t, amp=3)
    return s


# SCRATCH: rear up, back against a trunk behind, rub up and down with the hips swinging, drop back down
def scratch(t):
    T_UP, T_RUB, T_DOWN = 1.5, 3.6, 1.4
    t1, t2 = T_UP, T_UP + T_RUB
    if t < t1:
        k = smooth(t / T_UP)
        s = mix(REST, LEAN, k)
        w = smooth((t - 0.15) / 0.55)
        for l in ("FL", "FR"):
            s.fw[l] = w
        rub = 0.0
    elif t < t2:
        s = LEAN.copy()
        rub = (t - t1) / T_RUB
    else:
        k = smooth((t - t2) / T_DOWN)
        s = mix(LEAN, REST, k)
        w = 1 - smooth((t - t2 - 0.35) / 0.6)
        for l in ("FL", "FR"):
            s.fw[l] = w
        rub = 0.0
    if 0 < rub < 1:
        env = smooth(rub / 0.12) * (1 - smooth((rub - 0.88) / 0.12))
        ph = 2 * math.pi * 3 * rub                    # three slow rubs: down and up the trunk
        dip = 0.5 - 0.5 * math.cos(ph)
        s.hip = s.hip + V(0, 0, -0.10 * dip * env)
        s.hr += 6 * math.sin(ph * 0.5) * env          # the hips swing side to side, one way per rub
        s.hy += 5 * math.sin(ph * 0.5) * env
        s.s1[2] -= 4 * math.sin(ph * 0.5) * env
        s.s2[1] -= 4 * math.sin(ph * 0.5) * env
        s.neck[2] += 8 * math.sin(ph * 0.5 + 0.6) * env   # the head rolls with it, eyes to the sky
        s.head[0] += 8 * env
        s.jaw = 5 * env * (0.5 + 0.5 * math.sin(ph))
        for l, sx in (("FL", 1), ("FR", -1)):
            s.fhang[l] = s.fhang[l] + V(0.03 * math.sin(ph * 0.5) * env, 0, 0.02 * dip * env)
    s = tail_flick(s, t, amp=4)
    return s


# ------------------------------------------------------------ the clips
WALK = dict(T=28 / FPS, duty=0.60, speed=0.85)          # periods a whole number of frames
AMBLE = dict(T=40 / FPS, duty=0.66, speed=0.50)
WALK_HEAD = dict(neck=[-6, 0, 0], head=[0, 0, 0])
AMBLE_HEAD = dict(neck=[-20, 0, 0], head=[6, 0, 0])
clip("idle", 6.0, idle, loop=True)
clip("walk", WALK["T"], lambda t: gait(t, WALK["T"], WALK["duty"], {"BL": 0.0, "FL": 0.22, "BR": 0.5, "FR": 0.72},
                                        WALK["speed"] * WALK["duty"] * WALK["T"], 0.10, 0.010, 3.5, WALK_HEAD,
                                        hind_lift=0.09), loop=True, speed=WALK["speed"])
# the amble: slow, near a pace (each hind foot followed soon by the fore foot of its side), a heavy roll, head low
clip("amble", AMBLE["T"], lambda t: gait(t, AMBLE["T"], AMBLE["duty"], {"BL": 0.0, "FL": 0.14, "BR": 0.5, "FR": 0.64},
                                          AMBLE["speed"] * AMBLE["duty"] * AMBLE["T"], 0.08, 0.008, 5.0, AMBLE_HEAD,
                                          hind_lift=0.07, scap=10.0, nod=3.0, sway=0.012), loop=True, speed=AMBLE["speed"])
clip("turn.L", 1.3, turn(1))
clip("turn.R", 1.3, turn(-1))
clip("sit", 1.6, blend_clip(REST, SIT, 1.6, lift_feet((("BL", 0.25), ("BR", 0.35)), 1.6, h=0.05)))
clip("sit.idle", 5.0, held(SIT, look=10), loop=True)
clip("stand", 1.3, blend_clip(SIT, REST, 1.3, lift_feet((("BL", 0.3), ("BR", 0.4)), 1.3, h=0.05)))
clip("lie", 2.0, blend_clip(REST, LIE, 2.0, lift_feet((("FL", 0.2), ("FR", 0.4)), 2.0)))
clip("lie.idle", 6.0, held(LIE, amp=1.3, look=14, head_amp=3), loop=True)
clip("rise", 1.6, blend_clip(LIE, REST, 1.6, lift_feet((("FL", 0.1), ("FR", 0.3)), 1.6)))
clip("rear", 1.5, rear, fade=(0.2, 0.2))
clip("rear.idle", 4.0, rear_idle, loop=True)
clip("drop", 1.2, drop, fade=(0.2, 0.25))
clip("dig", 3.7, dig, fade=(0.3, 0.35))
clip("scratch", 6.5, scratch, fade=(0.3, 0.35))

# every action on its own NLA track so the exporter writes each one as an animation
rig.animation_data_create()
for tr in list(rig.animation_data.nla_tracks):
    rig.animation_data.nla_tracks.remove(tr)
for name in CLIPS:
    act = bpy.data.actions[name]
    tr = rig.animation_data.nla_tracks.new()
    tr.name = name
    tr.strips.new(name, 0, act)
    tr.mute = True
apply(REST)
rig["galley_clips"] = str(CLIPS)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "anim.blend"))
print("SAVED anim.blend")
