"""Step 4 of the langur: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Every clip is in place: the root never moves. A pose is a State: hips and spine, neck and head, jaw, ears, tail,
and for each hand and foot where its tip stands, which way the hand / the foot (heel to ball) points, and where the
elbow or knee points (a pole). Hands and feet are placed with IK, then the hand / foot is turned to point.

Frames of reference for the clips that are not on the ground (contract questions, see README):
- perch.idle, groom: a branch running left-right (glTF X), its top at the origin, about 5 cm in radius. The rump sits
  on the top; the feet grip the front of the branch; the tail hangs behind it.
- climb: made in the body's own frame with the trunk as the ground plane (z = 0, glTF y = 0), facing up the trunk
  (glTF +Z); the engine pitches the animal onto the trunk (docs/ASSETS.md). Speed is along the trunk.
- leap: one jump in place. The body stays over the origin; the engine moves it along the arc.

blender -b --factory-startup --python anim.py [-- poses <outdir>]   (poses: renders the key poses only)
"""
import bpy, math, os, sys, copy
import numpy as np
from mathutils import Vector, Quaternion
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
WORK = os.path.join(HERE, "work")
FPS = 30
NT = spec.TAIL_N
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "rig.blend"))
sc = bpy.context.scene
sc.render.fps = FPS
rig = bpy.data.objects["langur"]
P = rig.pose.bones
B = rig.data.bones
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)

LEGS = ("FL", "FR", "BL", "BR")
SX = {"FL": 1, "BL": 1, "FR": -1, "BR": -1}


def V(*a):
    return Vector(a)


def rest_head(n):
    return B[n].head_local.copy()


def rest_tail(n):
    return B[n].tail_local.copy()


def end_bone(leg):           # the bone whose tail is the tip we place: finger tips, ball of the foot
    return f"leg.{leg}.3" if leg[0] == "F" else f"leg.{leg}.2"


dir_bone = end_bone
REST_FOOT = {l: rest_tail(end_bone(l)) for l in LEGS}
REST_DIR = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).normalized() for l in LEGS}
DIR_LEN = {l: (rest_tail(dir_bone(l)) - rest_head(dir_bone(l))).length for l in LEGS}
REST_POLE = {l: P[f"pole.{l}"].bone.head_local.copy() for l in LEGS}
# the tail's rest elevation per bone (degrees above the horizontal, pointing back)
TAIL_EL = []
for i in range(NT):
    d = rest_tail(f"tail.{i}") - rest_head(f"tail.{i}")
    TAIL_EL.append(math.degrees(math.atan2(d.z, d.y)))


class State:
    def __init__(self):
        self.hip = V(0, 0, 0)        # move of spine.0 (world)
        self.hp = 0.0                # hip pitch, nose up (deg)
        self.hr = 0.0                # hip roll
        self.hy = 0.0                # hip yaw (to the left)
        self.s1 = [0.0, 0.0, 0.0]    # spine.1 pitch up, yaw left, roll
        self.s2 = [0.0, 0.0, 0.0]
        self.neck = [0.0, 0.0, 0.0]
        self.head = [0.0, 0.0, 0.0]
        self.jaw = 0.0               # open (deg)
        self.ears = [0.0, 0.0]       # back (deg) L, R
        self.tail = [0.0] * NT       # per bone, as rot() pitch: positive lowers a bone that points back
        self.tside = [0.0] * NT      # swing per bone (deg, to the left)
        self.scap = [0.0, 0.0]       # shoulder blade, raised (deg)
        self.foot = {l: REST_FOOT[l].copy() for l in LEGS}
        self.fdir = {l: REST_DIR[l].copy() for l in LEGS}
        self.toe = {l: 0.0 for l in LEGS}   # hind toes curl (deg)
        self.pole = {l: REST_POLE[l].copy() for l in LEGS}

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


def bump(t, a, b):
    """0 outside [a, b], a smooth hump inside."""
    if t <= a or t >= b:
        return 0.0
    return math.sin(math.pi * (t - a) / (b - a)) ** 2


# ------------------------------------------------------------ applying a state to the rig
AX_X, AX_Y, AX_Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)


def rot(pb, pitch_up=0.0, yaw_left=0.0, roll=0.0, bank=0.0):
    """Turn a bone about armature axes through its rest frame: pitch up (nose up), yaw to the left, roll."""
    R = pb.bone.matrix_local.to_quaternion()
    q = Quaternion(AX_Z, math.radians(yaw_left)) @ Quaternion(AX_X, math.radians(-pitch_up)) @ Quaternion(AX_Y, math.radians(roll))
    # A lateral swing rotates about the world Y axis, independent of torso pitch.
    if bank:
        q = Quaternion(AX_Y, bank) @ q
    pb.rotation_quaternion = R.inverted() @ q @ R


def put_loc(pb, world_delta):
    pb.location = pb.bone.matrix_local.to_3x3().inverted() @ world_delta


def apply(s):
    for pb in P:
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.location = (0, 0, 0)
    put_loc(P["spine.0"], s.hip)
    rot(P["spine.0"], s.hp, s.hy, s.hr, getattr(s, "bank", 0.0))
    rot(P["spine.1"], *s.s1)
    rot(P["spine.2"], *s.s2)
    rot(P["neck"], *s.neck)
    rot(P["head"], *s.head)
    rot(P["jaw"], -s.jaw)
    for i, side in enumerate("LR"):
        sx = 1 if side == "L" else -1
        R = P[f"ear.{side}"].bone.matrix_local.to_quaternion()
        P[f"ear.{side}"].rotation_quaternion = R.inverted() @ Quaternion(AX_Y, math.radians(-sx * s.ears[i])) @ R
        rot(P[f"leg.F{side}.0"], pitch_up=s.scap[i])
    for i in range(NT):
        pb = P[f"tail.{i}"]
        if hasattr(s, "tail_bank"):
            # tail_to supplies relative pitches, measured down from the hip.
            if i == 0:
                total = s.hp
                prev = Quaternion(AX_Y, s.bank) @ Quaternion(AX_X, -math.radians(total))
            total += s.tail[i]
            absolute = Quaternion(AX_Y, s.tail_bank[i]) @ Quaternion(AX_X, -math.radians(total))
            R = pb.bone.matrix_local.to_quaternion()
            pb.rotation_quaternion = R.inverted() @ prev.inverted() @ absolute @ R
            prev = absolute
        else:
            rot(pb, s.tail[i], s.tside[i])
    for l in LEGS:
        put_loc(P[f"pole.{l}"], s.pole[l] - REST_POLE[l])
    bpy.context.view_layer.update()
    for l in LEGS:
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
    for l in ("BL", "BR"):
        pb = P[f"leg.{l}.3"]
        q = REST_DIR[l].rotation_difference(s.fdir[l])       # the toes follow the foot, then curl
        Mr = (Quaternion(AX_X, math.radians(-s.toe[l])).to_matrix() @ q.to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
        Mr.translation = pb.matrix.translation
        pb.matrix = Mr
    bpy.context.view_layer.update()


KEYED = [pb for pb in P if pb.bone.use_deform or pb.name.startswith("ik.") or pb.name.startswith("pole.")]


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


# ------------------------------------------------------------ helpers
def tail_to(s, elev, side=None):
    """Set the tail so bone i points at world elevation elev[i] (deg above the horizontal, pointing back; 90 up,
    -90 down, 180 forward), given the hip pitch. Spine bends do not carry the tail (it hangs from spine.0)."""
    acc = 0.0
    for i in range(NT):
        want = TAIL_EL[i] - s.hp - elev[i]        # total pitch needed down to this bone
        s.tail[i] = want - acc
        acc = want
    if side is not None:
        s.tside = list(side)
    return s


def tail_curve(a0, a1, bend=0.0):
    """Elevations along the tail from a0 at the root to a1 at the tip, with an extra bow in the middle."""
    return [a0 + (a1 - a0) * (i / (NT - 1)) + bend * math.sin(math.pi * i / (NT - 1)) for i in range(NT)]


def breathe(s, t, amp=1.0, rate=0.35):
    b = math.sin(2 * math.pi * rate * t)
    s.s1[0] += 0.8 * amp * b
    s.s2[0] -= 0.5 * amp * b
    return s


def tail_sway(s, t, sway=4.0, rate=0.23, tip=8.0):
    for i in range(NT):
        s.tside[i] += sway * (0.2 + 0.1 * i) * math.sin(2 * math.pi * rate * t - 0.45 * i)
    s.tside[NT - 1] += tip * math.sin(2 * math.pi * rate * 2.3 * t)
    s.tside[NT - 2] += 0.5 * tip * math.sin(2 * math.pi * rate * 2.3 * t - 0.6)
    return s


def tail_swing_hang(s, t, amp=5.0, rate=0.21):
    """A hanging tail swings like a pendulum, side to side, the tip lagging."""
    for i in range(NT):
        s.tside[i] += amp * (0.15 + 0.08 * i) * math.sin(2 * math.pi * rate * t - 0.25 * i)
    return s


def bone_world(n, tail=False):
    pb = P[n]
    return (rig.matrix_world @ (pb.tail if tail else pb.head)).copy()


def body_low(s, parts=("body",)):
    apply(s)
    dg = bpy.context.evaluated_depsgraph_get()
    lo = 9.0
    for n in parts:
        ob = bpy.data.objects[n].evaluated_get(dg)
        co = np.zeros(len(ob.data.vertices) * 3); ob.data.vertices.foreach_get("co", co)
        lo = min(lo, co.reshape(-1, 3)[:, 2].min())
    return lo


def settle(s, z=0.0, parts=("body",)):
    """Move the hips up or down so the lowest point of the given parts sits at height z."""
    for _ in range(3):
        s.hip.z += z - body_low(s, parts)
    return s


# ------------------------------------------------------------ the poses
WALK_HEAD = dict(neck=[-6, 0, 0], head=[4, 0, 0])

# SIT: on the ground, on the rump; torso upright, knees up, forearms on the knees, head level
SIT = State()
SIT.hp = 62
SIT.s1 = [9, 0, 0]
SIT.s2 = [9, 0, 0]
SIT.neck = [-48, 0, 0]
SIT.head = [-30, 0, 0]
SIT.hip = V(0, -0.03, -0.37)
for l in ("BL", "BR"):
    SIT.foot[l] = V(0.095 * SX[l], -0.22, 0.014)
    SIT.fdir[l] = V(0.05 * SX[l], -1, -0.12).normalized()
    SIT.pole[l] = V(0.16 * SX[l], -0.5, 0.55)
for l in ("FL", "FR"):
    SIT.foot[l] = V(0.07 * SX[l], -0.27, 0.215)
    SIT.fdir[l] = V(0.0, -0.55, -0.83).normalized()
    SIT.pole[l] = V(0.22 * SX[l], 0.35, 0.10)
tail_to(SIT, [-22, -6, -1, 0, 0, 0, 2, 4, 8, 14], side=[0, 4, 8, 9, 8, 7, 6, 5, 4, 3])

# PERCH: the same seat on a branch (top at the origin): feet curl round its front, the tail hangs behind it
PERCH = SIT.copy()
for l in ("BL", "BR"):
    PERCH.foot[l] = V(0.085 * SX[l], -0.075, -0.035)
    PERCH.fdir[l] = V(0.0, -0.75, -0.66).normalized()
    PERCH.toe[l] = 55
    PERCH.pole[l] = V(0.22 * SX[l], -0.5, 0.45)
for l in ("FL", "FR"):
    PERCH.foot[l] = V(0.075 * SX[l], -0.20, 0.17)
    PERCH.fdir[l] = V(0.0, -0.45, -0.89).normalized()
tail_to(PERCH, [-55, -78, -88, -90, -90, -90, -89, -87, -84, -80], side=[0] * NT)

# LIE: on the belly, chin on the folded fore arms, hind legs folded at the sides, tail out behind on the ground
LIE = State()
LIE.hp = 6
LIE.s1 = [0, 0, 0]
LIE.s2 = [0, 0, 0]
LIE.neck = [-6, 0, 0]
LIE.head = [-4, 0, 0]
LIE.hip = V(0, 0.0, -0.33)
for l in ("FL", "FR"):
    LIE.foot[l] = V(0.05 * SX[l], -0.53, 0.012)
    LIE.fdir[l] = V(-0.35 * SX[l], -1, -0.08).normalized()
    LIE.pole[l] = V(0.35 * SX[l], 0.0, 0.0)
for l in ("BL", "BR"):
    LIE.foot[l] = V(0.12 * SX[l], 0.10, 0.012)
    LIE.fdir[l] = V(0.15 * SX[l], -1, -0.05).normalized()
    LIE.pole[l] = V(0.30 * SX[l], -0.45, 0.05)
tail_to(LIE, [-30, -12, -3, 0, 0, 0, 0, 0, 0, 0], side=[0, 3, 5, 6, 6, 6, 5, 5, 4, 4])

# CLIMB: in the body's own frame, the bark is the ground plane (z = 0) and "forward" (-y, glTF +Z) is up the trunk;
# the engine pitches the whole animal onto the trunk (docs/ASSETS.md). Body low to the bark, hands and feet wide,
# elbows and knees out to the sides, head raised to look up the trunk, the tail trailing down it.
CLIMB = State()
CLIMB.hp = 2
CLIMB.neck = [10, 0, 0]
CLIMB.head = [6, 0, 0]
CLIMB.hip = V(0, 0.0, -0.25)
for l in ("FL", "FR"):
    CLIMB.foot[l] = V(0.15 * SX[l], -0.42, 0.006)
    CLIMB.fdir[l] = V(0.35 * SX[l], -1, -0.08).normalized()
    CLIMB.pole[l] = V(0.45 * SX[l], 0.05, 0.25)
for l in ("BL", "BR"):
    CLIMB.foot[l] = V(0.16 * SX[l], -0.02, 0.010)
    CLIMB.fdir[l] = V(0.40 * SX[l], -1, -0.05).normalized()
    CLIMB.pole[l] = V(0.50 * SX[l], -0.15, 0.30)
tail_to(CLIMB, [-18, -8, -3, -1, 0, 0, 0, 0, 0, 0])

# ALARM stance: on all fours, legs braced, head up, tail raised in a high arc over the back
ALARM = State()
ALARM.neck = [16, 0, 0]
ALARM.head = [8, 0, 0]
ALARM_TAIL = [40, 65, 90, 115, 138, 160, 178, 192, 202, 208]
tail_to(ALARM, ALARM_TAIL)


# ------------------------------------------------------------ the clips
def gait(t, T, duty, offsets, sweep, lift, bob, roll, head=None, tail=None):
    s = REST.copy()
    u0 = (t / T) % 1.0
    for l in LEGS:
        u = (u0 + offsets[l]) % 1.0
        base = REST_FOOT[l].copy()
        if u < duty:                                  # stance: the hand / foot slides back at the speed
            k = u / duty
            y = base.y - sweep / 2 + sweep * k
            z = base.z
            heel = 25 * smooth((k - 0.6) / 0.4)      # the heel / wrist rises before the lift
            curl = 0.0
        else:                                         # swing: up and forward
            k = (u - duty) / (1 - duty)
            e = ease(k)
            y = base.y + sweep / 2 - sweep * e
            z = base.z + lift * math.sin(math.pi * k) ** 1.2
            heel = 25 * (1 - smooth(k / 0.5))
            curl = 60 * math.sin(math.pi * min(1, k * 1.15))
        s.foot[l] = V(base.x, y, z)
        q = Quaternion(AX_X, math.radians(heel + curl))
        s.fdir[l] = (q @ REST_DIR[l]).normalized()
        if l[0] == "B":
            s.toe[l] = 0.5 * curl + heel          # toes stay flat while the heel rises
    ph = 2 * math.pi * u0
    s.hip = V(0, 0, -0.008 + bob * math.cos(2 * ph))
    s.hr = roll * math.sin(ph + offsets["BL"] * 2 * math.pi)
    s.s2[2] = -roll * 0.8 * math.sin(ph + offsets["FL"] * 2 * math.pi)
    for i, l in enumerate(("FL", "FR")):
        uu = (u0 + offsets[l]) % 1.0
        s.scap[i] = 6 * math.sin(2 * math.pi * uu)
    s.s1[1] = 2.0 * math.sin(ph)
    hd = head or WALK_HEAD
    s.neck = [hd["neck"][0] + 1.5 * math.cos(2 * ph), 1.5 * math.sin(ph), 0]
    s.head = [hd["head"][0] - 1.5 * math.cos(2 * ph), -1.5 * math.sin(ph), 0]
    tail_to(s, tail or WALK_TAIL)
    for i in range(NT):
        s.tside[i] = 3 * (0.3 + 0.15 * i) * math.sin(ph - 0.5 * i)
    return s


# the walking tail: up from the rump, arching over and back, the end hanging
WALK_TAIL = [55, 40, 25, 10, -5, -18, -30, -42, -52, -60]


def idle(t):
    s = breathe(REST.copy(), t)
    look = 10 * math.sin(2 * math.pi * t / 6.0) + 6 * math.sin(2 * math.pi * t / 3.0 + 1)
    s.neck[1] = look * 0.6
    s.head[1] = look * 0.5
    s.head[0] = 3 * math.sin(2 * math.pi * t / 3.0)
    tail_to(s, WALK_TAIL)
    s = tail_sway(s, t, sway=3, rate=1 / 6.0, tip=6)
    return s


def turn(sign):
    def f(t):
        T = 1.2
        k = t / T
        bend = math.sin(math.pi * k)
        s = REST.copy()
        s.hy = sign * 6 * bend
        s.s1[1] = sign * 10 * bend
        s.s2[1] = sign * 12 * bend
        s.neck[1] = sign * 20 * bend
        s.head[1] = sign * 14 * bend
        s.hr = -sign * 3 * bend
        for l, t0 in (("FL", 0.1), ("FR", 0.3), ("BR", 0.45), ("BL", 0.65)):
            kk = smooth((k - t0) / 0.3)
            out = (sign * 0.12 if l[0] == "F" else -sign * 0.07) * math.sin(math.pi * kk)
            lift = 0.06 * math.sin(math.pi * min(1, max(0, (k - t0) / 0.3)))
            s.foot[l] = REST_FOOT[l] + V(out, 0, lift)
        tail_to(s, WALK_TAIL)
        for i in range(NT):
            s.tside[i] -= sign * 6 * bend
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


def step_hands(order, T, h=0.05):
    """While blending: lift the hands / feet named, one after another, so they do not drag."""
    def extra(s, t, k):
        for l, t0, t1 in order:
            kk = (t / T - t0) / (t1 - t0)
            if 0 < kk < 1:
                s.foot[l] = s.foot[l] + V(0, 0, h * math.sin(math.pi * kk))
        return s
    return extra


def held(pose, amp=1.0, look=8.0, ears=True, hang=False):
    def f(t):
        s = breathe(pose.copy(), t, amp)
        lk = look * math.sin(2 * math.pi * t / 5.0) + 0.4 * look * math.sin(2 * math.pi * t / 2.5 + 0.7)
        s.neck[1] += 0.5 * lk
        s.head[1] += 0.6 * lk
        s.head[0] += 3 * math.sin(2 * math.pi * t / 5.0 * 2 + 0.3)
        if hang:
            s = tail_swing_hang(s, t, amp=5, rate=0.2)
        else:
            s = tail_sway(s, t, sway=2.5, rate=0.2, tip=10)
        return s
    return f


def perch_idle(t):
    # 6 s: looks about; at 3.4 s a quick scratch of the left flank with the right hand
    # Settle on one haunch before scratching. Keep the feet on the wood
    # and end the breath and the tail wave on the same six-second loop.
    s = breathe(PERCH.copy(), t, rate=1/3)
    lean = bump(t, 0.28, 2.6) - 0.66 * bump(t, 3.0, 5.65)
    s.hip.x += 0.014 * lean
    s.hr += 3 * lean
    s.s2[2] -= 4 * lean
    s.neck[1] += 11 * (smooth((t - 0.58) / 0.23) - smooth((t - 1.84) / 0.40))
    s.head[0] += 5 * bump(t, 0.35, 1.36) - 8 * bump(t, 2.05, 2.92)
    for i in range(NT):
        s.tside[i] = 1.6 * math.sin(math.pi * t / 3) * math.sin(math.pi * t - 0.37 * i)
    s.ears[0] += 13 * bump(t, 1.5, 1.76)
    s.ears[1] += 9 * bump(t, 1.61, 1.89)
    k = bump(t, 3.2, 4.8)
    if k > 0:
        tgt = V(0.06, -0.06, 0.30)
        scr = 0.015 * math.sin(2 * math.pi * 7 * t)
        s.foot["FR"] = s.foot["FR"].lerp(tgt + V(0, 0, scr), k)
        s.fdir["FR"] = s.fdir["FR"].lerp(V(0.9, 0.1, -0.4).normalized(), k).normalized()
        s.pole["FR"] = s.pole["FR"].lerp(V(-0.3, 0.1, 0.5), k)
        s.neck[1] += 18 * k; s.head[0] -= 10 * k
    return s


def groom(t):
    # 6 s loop on the branch: the right hand picks through the fur of the left fore arm, held up across the chest;
    # head down, looking at it; small picks; at 3 s the hand moves to the chest
    s = PERCH.copy()
    s = breathe(s, t, 0.8)
    s.neck[0] -= 6; s.head[0] -= 22; s.neck[1] += 6
    # the left arm held across, forearm up
    s.foot["FL"] = V(0.0, -0.24, 0.26)
    s.fdir["FL"] = V(-0.85, -0.2, 0.45).normalized()
    s.pole["FL"] = V(0.35, 0.0, 0.0)
    a = 0.5 + 0.5 * math.cos(2 * math.pi * t / 6.0)       # 1 at the arm, 0 at the chest
    pick = 0.012 * max(0.0, math.sin(2 * math.pi * 1.5 * t)) ** 2
    on_arm = V(0.035, -0.24, 0.235) + V(0, 0.0, pick)
    on_chest = V(0.02, -0.17, 0.32) + V(0, 0.0, pick)
    s.foot["FR"] = on_chest.lerp(on_arm, a)
    s.fdir["FR"] = V(0.7, -0.4, -0.6).normalized()
    s.pole["FR"] = V(-0.35, 0.15, 0.1)
    s.head[1] = 10 * a - 4
    s = tail_swing_hang(s, t, amp=4, rate=1 / 6.0)
    return s


def alarm(t):
    # 2.4 s loop: three bounces on stiff legs, a bark at each (jaw open), tail high, head up and turning
    s = ALARM.copy()
    ph = (t / 0.8) % 1.0
    up = math.sin(2 * math.pi * ph)
    s.hip = V(0, 0, -0.035 + 0.03 * max(0.0, up) - 0.02 * max(0.0, -up))
    s.hp = 4 * up
    s.s2[0] = -3 * up
    for l in LEGS:
        s.foot[l] = REST_FOOT[l].copy()
        if l[0] == "F":
            s.foot[l] = s.foot[l] + V(0, -0.02, 0.0)
    s.jaw = 30 * bump(ph, 0.05, 0.55)
    s.neck[0] += 6 * up
    s.head[0] += 10 * bump(ph, 0.05, 0.55)
    s.neck[1] = 12 * math.sin(2 * math.pi * t / 2.4)
    s.head[1] = 8 * math.sin(2 * math.pi * t / 2.4)
    s.ears = [10 * bump(ph, 0, 0.5)] * 2
    for i in range(NT):
        s.tside[i] = 3 * (0.2 + 0.1 * i) * math.sin(2 * math.pi * ph - 0.4 * i)
    el = [e + 8 * up * (i / NT) for i, e in enumerate(ALARM_TAIL)]
    tail_to(s, el, side=s.tside)
    return s


# ALARM on the branch: from the seat of perch.idle, the langur leans forward onto its hands on the branch, raises the
# tail, and bounces on the branch three times, barking (mouth open) at each; then it settles back into the seat.
# Starts and ends exactly on perch.idle's first frame, so it loops and cuts in and out of perch.idle cleanly.
APERCH_T = 3.0
APERCH = PERCH.copy()
APERCH.hp = PERCH.hp - 14              # lean forward over the branch
APERCH.s2[0] -= 4
APERCH.neck[0] += 22                   # head up, out
APERCH.head[0] += 4
for l in ("FL", "FR"):
    APERCH.foot[l] = V(0.07 * SX[l], -0.10, 0.012)
    APERCH.fdir[l] = V(0.1 * SX[l], -0.6, -0.8).normalized()
    APERCH.pole[l] = V(0.30 * SX[l], 0.25, 0.25)
ALARM_TOP = [25, 45, 62, 76, 86, 92, 96, 99, 101, 103]
tail_to(APERCH, ALARM_TOP, side=[0] * NT)


def alarm_perch(t):
    env = smooth(t / 0.45) * (1 - smooth((t - (APERCH_T - 0.5)) / 0.5))
    # A paired call, a listening pause, then a longer last call.
    def beats(time):
        return (bump(time, 0.42, 0.83) + 0.69 * bump(time, 0.90, 1.24)
                + 0.87 * bump(time, 1.85, 2.43))

    up = beats(t)
    gather = beats(t + 0.19)
    bark = beats(t - 0.055)
    s = APERCH.copy()
    s.hip += V(0.012 * bump(t, 1.13, 1.88), 0, 0.038 * up - 0.013 * gather)
    s.hp += 4 * up - 3 * gather
    s.jaw = 33 * bark
    s.head[0] += 13 * bark - 8 * bump(t, 1.23, 1.81)
    s.ears = [12 * bark, 10 * beats(t - 0.1)]
    s.neck[1] = 11 * bump(t, 1.13, 1.88)
    el = [e + 10 * beats(t - i * 0.032) - 9 * bump(t - i * 0.04, 1.24, 1.85)
          for i, e in enumerate(ALARM_TOP)]
    tail_to(s, el, side=[2.4 * math.sin(6 * t - 0.41 * i) for i in range(NT)])
    return mix(perch_idle(0.0), s, env)


# Swing under the sal limb. The branch runs along X, its top through
# (0,0,0). The hips leave the seat on the far side, tail first. The
# fingertips stay on the crown as the wrists turn around the wood.
SWING_T = 5.6


def swing(t):
    # Pull up faster than the descent, with a pause to look down beforehand.
    u = min(t, (SWING_T - t) * 1.13)
    reach = smooth((u - 0.50) / 0.44)
    drop = smooth((u - 1.10) / 0.82)
    hang = smooth((u - 1.52) / 0.49)
    look = bump(t, 0.03, 1.10)
    # Damped pendulum. The pelvis leads the legs into the first arc.
    def angle(time):
        beat = time - 1.63
        return 0.78 * math.sin(4.05 * beat) * math.exp(-0.26 * max(0, beat))

    a = angle(t) * smooth((u - 1.36) / 0.66)
    s = perch_idle(0)
    s.s1[0] *= 1 - reach
    s.s2[0] *= 1 - reach
    brace = smooth((u - 0.83) / 0.38)
    s.hp = 62 - 12 * look - 9 * reach + 14 * brace + 22 * drop
    s.scap = [24 * drop + 18 * hang] * 2
    s.bank = -a
    # Guide the shoulders round the back of the branch. The chest must
    # pass behind the bark before the head can come out underneath.
    q = Quaternion(AX_Y, s.bank) @ Quaternion(AX_X, -math.radians(s.hp))
    axis = V(0, -0.365, -0.040)
    arc = math.pi * drop
    shoulder = V(0.14 * math.sin(a),
                 -0.103 + 0.213 * brace + 0.16 * math.sin(arc) + 0.177 * drop - 0.109 * hang,
                 0.312 - 0.034 * brace - 0.648 * drop - 0.016 * hang + 0.245 * (1 - math.cos(a)))
    pelvis = shoulder - q @ axis
    s.hip = s.hip.lerp(pelvis - rest_head("spine.0"), reach)
    s.neck = [-48 - 5 * look - 7 * drop - 34 * hang, 16 * look - 18 * hang, 0]
    s.head = [-30 - 14 * look + 4 * drop + 28 * hang + 14 * bump(t, 3.28, 4.35),
              (1 - reach) * s.head[1] + 21 * hang * math.sin(4.05 * (t - 1.42)),
              0]
    s.jaw = 6 * bump(t, 3.82, 4.41)
    s.ears = [8 * bump(t, 1.35, 2.08), 6 * bump(t, 1.45, 2.18)]
    for l in LEGS:
        sign = SX[l]
        if l[0] == "F":
            # One hand catches before the other. Stay square to the branch
            # through the pull, then let go after the feet are supporting it.
            catch = smooth((u - (0.42 if sign > 0 else 0.51)) / 0.39)
            grip = V(0.14 * sign, 0.048, 0.003 + sign * 0.0125)
            s.foot[l] = s.foot[l].lerp(grip, catch)
            s.fdir[l] = s.fdir[l].lerp(V(0, -1, -0.94 + 2.27 * drop).normalized(), catch).normalized()
            s.pole[l] = s.pole[l].lerp(V(0.49 * sign, 0.18, shoulder.z - 0.15), catch)
        else:
            # Peel the feet up and over the branch one at a time. Tuck one
            # knee and extend the other, changing the lead at the apex.
            release = smooth((u - (0.825 if sign > 0 else 0.92)) / 0.70)
            kick = angle(t - 0.14) * hang
            tuck = 0.5 + 0.5 * sign * math.sin(4.05 * (t - 1.86))
            leg = V(sign * 0.109 + 0.22 * kick,
                    -0.16 - 0.12 * tuck * hang,
                    -0.19 - 0.16 * hang + 0.18 * tuck * hang + 0.08 * bump(t, 3.62, 4.34))
            s.foot[l] = s.foot[l].lerp(pelvis + leg, release)
            fold = math.sin(math.pi * release)
            s.foot[l].z += 0.202 * fold
            s.foot[l].y += 0.085 * bump(release, 0.15, 0.90) - 0.105 * bump(u, 1.21, 1.92)
            s.foot[l].x -= sign * 0.032 * fold
            # Fold the ankle as the toes clear the crown.
            s.fdir[l] = V(sign * (0.18 * release + 0.15 * fold), -0.75 + 0.63 * fold - 0.10 * release,
                          -0.66 + 0.08 * release).normalized()
            s.pole[l] = s.pole[l].lerp(pelvis + V(0.33 * sign, -0.56, 0.14), release)
            s.pole[l].x += sign * 0.57 * bump(u, 0.55, 1.68)
            s.toe[l] *= 1 - release
    # The tail follows in a travelling wave. Its tip is still moving as
    # the hips settle. It never carries the weight of the animal.
    curve = [-55, -78, -88, -90, -90, -90, -89, -87, -84, -80]
    tail_to(s, [e + (12 + i * 3) * bump(u, 0.68, 2.38) for i, e in enumerate(curve)])
    s.tail_bank = [-angle(t - 0.075 * (i + 1)) * (0.62 + 0.08 * i)
                   * smooth((t - 1.39 - i * 0.03) / 0.46)
                   * smooth((SWING_T - t) / (1.45 - 0.06 * i)) for i in range(NT)]
    return s


def climb_gait(t):
    # a diagonal-sequence clamber on the bark plane: each hand and foot grips and slides back (down the trunk) at
    # the speed, then lifts off the bark and reaches forward (up); the body rolls and the spine waves a little
    T, duty = CLIMB_T, 0.62
    sweep = CLIMB_SPEED * duty * T
    s = CLIMB.copy()
    u0 = (t / T) % 1.0
    offs = {"BL": 0.0, "FR": 0.25, "BR": 0.5, "FL": 0.75}
    for l in LEGS:
        u = (u0 + offs[l]) % 1.0
        base = CLIMB.foot[l].copy()
        if u < duty:
            k = u / duty
            y = base.y - sweep / 2 + sweep * k
            z = base.z
            curl = 0.0
        else:
            k = (u - duty) / (1 - duty)
            y = base.y + sweep / 2 - sweep * ease(k)
            z = base.z + 0.06 * math.sin(math.pi * k)
            curl = 45 * math.sin(math.pi * k)
        s.foot[l] = V(base.x, y, z)
        s.fdir[l] = (Quaternion(AX_X, math.radians(curl)) @ CLIMB.fdir[l]).normalized()
        if l[0] == "B":
            s.toe[l] = 0.6 * curl
    ph = 2 * math.pi * u0
    s.hip = CLIMB.hip + V(0, 0, 0.008 * math.cos(2 * ph))
    s.hr = 4 * math.sin(ph)
    s.hy = 3 * math.sin(ph)
    s.s1[1] = -4 * math.sin(ph)
    s.s2[1] = -3 * math.sin(ph)
    s.s2[2] = -4 * math.sin(ph)
    s.neck[1] = 3 * math.sin(ph)
    s.head[1] = 2 * math.sin(ph)
    for i in range(NT):
        s.tside[i] = 3 * (0.3 + 0.1 * i) * math.sin(ph - 0.45 * i)
    return s


CLIMB_T, CLIMB_SPEED = 0.7, 0.6


def leap(t):
    # 1.5 s: crouch (0-0.3), push off (0.3-0.45), flight stretched (0.45-0.95), catch with the hands (0.95-1.15),
    # settle (1.15-1.5). In place: the engine carries the body along the arc.
    s = REST.copy()
    crouch = smooth(t / 0.3) * (1 - smooth((t - 0.32) / 0.12))
    fly = smooth((t - 0.32) / 0.15) * (1 - smooth((t - 0.95) / 0.2))
    land = bump(t, 0.95, 1.5)
    s.hip = V(0, 0, -0.10 * crouch - 0.07 * land + 0.02 * fly)
    s.hp = 6 * crouch + 10 * fly - 8 * land
    s.s1[0] = -4 * crouch - 8 * fly
    s.s2[0] = -2 * crouch - 8 * fly + 6 * land
    s.neck = [-8 * crouch + 6 * fly, 0, 0]
    s.head = [10 * crouch + 2 * fly, 0, 0]
    for l in LEGS:
        sx = SX[l]
        if l[0] == "F":
            flight_tip = V(0.10 * sx, -0.66, 0.42)              # arms reach forward
            flight_dir = V(0, -1, -0.15).normalized()
            pole_f = V(0.4 * sx, 0.1, 0.0)
        else:
            flight_tip = V(0.09 * sx, 0.40, 0.20)               # legs trail back, stretched
            flight_dir = V(0, 1, -0.6).normalized()
            pole_f = V(0.2 * sx, -0.4, 0.0)
        s.foot[l] = REST_FOOT[l].lerp(flight_tip, fly)
        s.fdir[l] = REST_DIR[l].lerp(flight_dir, fly).normalized()
        s.pole[l] = REST_POLE[l].lerp(pole_f, fly)
        if l[0] == "F":       # the hands come down first to catch the landing
            s.foot[l] = s.foot[l] + V(0, -0.06 * land, 0)
    tail_to(s, [a * (1 - fly) + b * fly for a, b in zip(WALK_TAIL, [20, 15, 10, 8, 6, 5, 8, 12, 18, 24])])
    for i in range(NT):
        s.tside[i] = 2 * math.sin(2 * math.pi * t / 1.5 - 0.4 * i)
    return s


POSES = {"rest": REST, "sit": SIT, "perch": PERCH, "lie": LIE, "climb": CLIMB, "alarm": ALARM}
settle(SIT, 0.004)
settle(PERCH, 0.004)
settle(LIE, 0.004, parts=("body", "head", "jaw"))
settle(CLIMB, 0.03, parts=("body", "head", "jaw"))

if ARGS and ARGS[0] == "poses":
    out = ARGS[1]; os.makedirs(out, exist_ok=True)
    extra = {"climb.0.2": lambda: climb_gait(0.2), "leap.0.3": lambda: leap(0.3), "leap.0.7": lambda: leap(0.7),
             "groom.1": lambda: groom(1.0), "aperch.0.6": lambda: alarm_perch(0.6), "aperch.1.0": lambda: alarm_perch(1.0), "alarm.0.3": lambda: alarm(0.3), "walk.0.2": lambda: gait(0.2, 0.8, 0.6, WALK_OFFS, 0.384, 0.08, 0.01, 3)}
    WALK_OFFS = {"BL": 0.0, "FR": 0.25, "BR": 0.5, "FL": 0.75}
    sc.render.engine = 'BLENDER_WORKBENCH'
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
    base = bpy.data.images.load(os.path.join(WORK, "langur_base.png"))
    mat = bpy.data.materials.new("look"); mat.use_nodes = True
    tex = mat.node_tree.nodes.new("ShaderNodeTexImage"); tex.image = base
    mat.node_tree.links.new(tex.outputs[0], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
    mat.node_tree.nodes.active = tex
    for n in spec.PARTS:
        bpy.data.objects[n].data.materials.clear(); bpy.data.objects[n].data.materials.append(mat)
    import bmesh
    me = bpy.data.meshes.new("g"); bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=1.5); bm.to_mesh(me)
    g = bpy.data.objects.new("ground", me); sc.collection.objects.link(g)
    br = bpy.ops.mesh.primitive_cylinder_add(radius=0.05, depth=0.6, location=(0, 0, -0.05), rotation=(0, math.pi / 2, 0))
    branch = bpy.context.object
    tr = bpy.ops.mesh.primitive_cube_add(size=1, location=(0, -0.09, 0.2)); trunk = bpy.context.object
    trunk.scale = (0.3, 0.02, 1.4)
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.type = 'ORTHO'
    sc.view_settings.view_transform = 'Standard'
    for name, s in list(POSES.items()) + [(k, v()) for k, v in extra.items()]:
        apply(s)
        g.hide_render = name.startswith(("perch", "groom", "aperch"))
        branch.hide_render = not name.startswith(("perch", "groom", "aperch"))
        trunk.hide_render = True
        q3 = (-0.8, -0.9, 0.35)
        for vname, d, tgt in (("side", (1, 0, 0.05), (0, -0.05, 0.25)), ("q3", q3, (0, -0.1, 0.25))):
            d = Vector(d).normalized(); cam.location = Vector(tgt) + d * 4
            cam.rotation_euler = (Vector(tgt) - cam.location).to_track_quat('-Z', 'Y').to_euler()
            cam.data.ortho_scale = 1.6 if name.startswith(("perch", "aperch", "groom")) else 1.3
            sc.render.resolution_x, sc.render.resolution_y = 600, 600
            sc.render.filepath = os.path.join(out, f"pose_{name}_{vname}.png"); bpy.ops.render.render(write_still=True)
    sys.exit(0)

WALK_T, WALK_DUTY, WALK_SPEED = 0.8, 0.6, 0.8
WALK_OFFS = {"BL": 0.0, "FR": 0.25, "BR": 0.5, "FL": 0.75}       # diagonal sequence, as primates walk
clip("idle", 6.0, idle, loop=True)
clip("walk", WALK_T, lambda t: gait(t, WALK_T, WALK_DUTY, WALK_OFFS, WALK_SPEED * WALK_DUTY * WALK_T, 0.08, 0.01, 3.0),
     loop=True, speed=WALK_SPEED)
clip("turn.L", 1.2, turn(1))
clip("turn.R", 1.2, turn(-1))
clip("sit", 1.3, blend_clip(REST, SIT, 1.3, step_hands((("FL", 0.35, 0.75), ("FR", 0.45, 0.85)), 1.3, 0.06)))
clip("sit.idle", 6.0, held(SIT, look=12), loop=True)
clip("stand", 1.0, blend_clip(SIT, REST, 1.0, step_hands((("FL", 0.0, 0.5), ("FR", 0.1, 0.6)), 1.0, 0.04)))
clip("lie", 1.6, blend_clip(REST, LIE, 1.6, step_hands((("FL", 0.2, 0.55), ("FR", 0.4, 0.75), ("BL", 0.1, 0.5), ("BR", 0.3, 0.7)), 1.6, 0.05)))
clip("lie.idle", 6.0, held(LIE, amp=1.3, look=10), loop=True)
clip("rise", 1.4, blend_clip(LIE, REST, 1.4, step_hands((("FL", 0.3, 0.7), ("FR", 0.45, 0.85)), 1.4, 0.05)))
clip("climb", CLIMB_T, climb_gait, loop=True, speed=CLIMB_SPEED)
clip("perch.idle", 6.0, perch_idle, loop=True)
clip("swing", SWING_T, swing)
clip("leap", 1.5, leap, speed=1.3)   # the engine carries it along the arc; 1.3 m/s is a 2 m leap over the clip
clip("groom", 6.0, groom, loop=True)
clip("alarm", 2.4, alarm, loop=True)
clip("alarm.perch", APERCH_T, alarm_perch, loop=True)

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
