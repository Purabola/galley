"""Step 5 of the jay: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Same State system as the tiger (tiger/anim.py): a pose is a State, clips are functions of time that return States,
keyed every frame at 30 fps with linear keys. Every clip is in place: the root never moves. Feet are placed with IK,
then the toes are turned flat (or curled round a perch). Wings: `spread` 0 (folded) to 1 (open; wing.0 is also
scaled 1.7 across the chord and 1.2 along it, which the children inherit), `flap` (degrees, up +) about the body's
long axis at the shoulder, and `sweep` (degrees) bending the hand and the tip back in the wing's own plane.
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
rig = bpy.data.objects["jay"]
P = rig.pose.bones
B = rig.data.bones
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)
SIDES = (("L", 1), ("R", -1))


def V(*a):
    return Vector(a)


def rest_head(n):
    return B[n].head_local.copy()


def rest_tail(n):
    return B[n].tail_local.copy()


REST_FOOT = {s: rest_tail(f"leg.B{s}.1") for s, _ in SIDES}
CHORD, SPAN = 0.70, 0.20

# the wings' rest and open frames: axis (shoulder to tip), dorsal normal, chord
WING = {}
for s, sx in SIDES:
    sh = rest_head(f"wing.{s}.0"); tip = rest_tail(f"wing.{s}.2")
    a0 = (tip - sh).normalized()
    n0 = V(sx, 0, 0); n0 = (n0 - a0 * n0.dot(a0)).normalized()
    a1 = V(sx, 0.22, -0.04).normalized()
    n1 = V(0, 0, 1); n1 = (n1 - a1 * n1.dot(a1)).normalized()
    F0 = Matrix((a0, n0, a0.cross(n0))).transposed()
    F1 = Matrix((a1, n1, a1.cross(n1))).transposed()
    WING[s] = dict(n0=n0, q=(F1 @ F0.transposed()).to_quaternion())


class State:
    def __init__(self):
        self.hip = V(0, 0, 0)         # move of spine.0 (world)
        self.hp = 0.0                 # body pitch about the rump, nose up (deg)
        self.hr = 0.0                 # body roll
        self.hy = 0.0                 # body yaw, to the left
        self.s1 = [0.0, 0.0, 0.0]     # spine.1: pitch up, yaw left, roll
        self.neck = [0.0, 0.0, 0.0]
        self.head = [0.0, 0.0, 0.0]
        self.jaw = 0.0                # open (deg)
        self.crest = [0.0, 0.0]       # raise, forward (deg): crest.0, crest.1
        self.tail = [0.0, 0.0, 0.0]   # lift per bone (deg, tip up)
        self.tside = [0.0, 0.0, 0.0]  # swing per bone (deg, to the left)
        self.spread = [0.0, 0.0]      # L, R: 0 folded .. 1 open
        self.flap = [0.0, 0.0]        # deg, up +
        self.sweep = [[0.0, 0.0], [0.0, 0.0]]   # hand, tip (deg, back)
        self.foot = {s: REST_FOOT[s].copy() for s, _ in SIDES}
        self.toe = {s: 0.0 for s, _ in SIDES}   # toe curl (deg, down)
        self.tuck = 0.0               # 0: feet where `foot` says; 1: feet tucked under the belly (flight)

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
            setattr(out, k, [[x + (y - x) * t for x, y in zip(xa, xb)] if isinstance(xa, list) else xa + (xb - xa) * t
                             for xa, xb in zip(va, vb)])
        elif isinstance(va, dict):
            setattr(out, k, {l: (va[l].lerp(vb[l], t) if isinstance(va[l], Vector) else va[l] + (vb[l] - va[l]) * t)
                             for l in va})
    return out


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def ease(t):
    t = max(0.0, min(1.0, t))
    return 0.5 - 0.5 * math.cos(math.pi * t)


def pulse(t, t0, rise, hold, fall):
    """0 before t0, up over `rise`, held, down over `fall`."""
    if t < t0 or t > t0 + rise + hold + fall:
        return 0.0
    if t < t0 + rise:
        return smooth((t - t0) / rise)
    if t < t0 + rise + hold:
        return 1.0
    return 1 - smooth((t - t0 - rise - hold) / fall)


def snaps(t, keys, dur=0.09):
    """A bird's head: holds, then snaps to the next value. keys: [(time, value), ...], first time 0."""
    v = keys[0][1]
    for (t0, a), (t1, b) in zip(keys, keys[1:]):
        if t >= t1:
            v = b
        elif t >= t1 - dur:
            v = a + (b - a) * smooth((t - (t1 - dur)) / dur)
            break
        else:
            v = a
            break
    return v


# ------------------------------------------------------------ applying a state to the rig
AX_X, AX_Y, AX_Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)


def conj(pb, q):
    R = pb.bone.matrix_local.to_quaternion()
    return R.inverted() @ q @ R


def rot(pb, pitch_up=0.0, yaw_left=0.0, roll=0.0):
    """Turn a bone about armature axes through its head: pitch up (a forward-pointing bone's tip up), yaw left, roll."""
    q = Quaternion(AX_Z, math.radians(yaw_left)) @ Quaternion(AX_X, math.radians(-pitch_up)) @ Quaternion(AX_Y, math.radians(roll))
    pb.rotation_quaternion = conj(pb, q)


def put_loc(pb, world_delta):
    pb.location = pb.bone.matrix_local.to_3x3().inverted() @ world_delta


TUCK = {s: V(0.016 * sx, -0.008, 0.074) for s, sx in SIDES}    # tucked feet, in rest body space


def apply(s):
    for pb in P:
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.location = (0, 0, 0)
        pb.scale = (1, 1, 1)
    put_loc(P["spine.0"], s.hip)
    rot(P["spine.0"], s.hp, s.hy, s.hr)
    rot(P["spine.1"], *s.s1)
    rot(P["neck"], *s.neck)
    rot(P["head"], *s.head)
    rot(P["jaw"], -s.jaw)
    rot(P["crest.0"], -s.crest[0])
    rot(P["crest.1"], -s.crest[1])
    k = [1.0, 0.55, 0.3]
    for i in range(3):
        rot(P[f"tail.{i}"], -s.tail[i], s.tside[i])
    for i, (side, sx) in enumerate(SIDES):
        w = WING[side]
        q = Quaternion(AX_Y, math.radians(-sx * s.flap[i])) @ Quaternion().slerp(w["q"], s.spread[i])
        P[f"wing.{side}.0"].rotation_quaternion = conj(P[f"wing.{side}.0"], q)
        P[f"wing.{side}.0"].scale = (1, 1 + SPAN * s.spread[i], 1 + CHORD * s.spread[i])
        for j in (1, 2):
            P[f"wing.{side}.{j}"].rotation_quaternion = conj(P[f"wing.{side}.{j}"],
                                                              Quaternion(w["n0"], math.radians(sx * s.sweep[i][j - 1])))
    bpy.context.view_layer.update()
    # feet: IK targets, blended toward the tucked place (carried by the body) in flight
    body = P["spine.0"].matrix @ P["spine.0"].bone.matrix_local.inverted()
    for side, sx in SIDES:
        # tucked: the pole drops below the belly, so the ankle folds down and back, not up through the back
        P[f"pole.B{side}"].location = P[f"pole.B{side}"].bone.matrix_local.to_3x3().inverted() @ (V(0, 0.02, -0.08) * s.tuck)
    bpy.context.view_layer.update()
    for side, sx in SIDES:
        f = s.foot[side].lerp(body @ TUCK[side], s.tuck)
        ik = P[f"ik.B{side}"]
        put_loc(ik, f - ik.bone.head_local)
    bpy.context.view_layer.update()
    # toes: flat to the ground plus curl, whatever the tarsus does (tucked: folded along the tarsus)
    for side, sx in SIDES:
        for j, sign in ((2, 1), (3, -1)):          # front toes curl down forward, the hind toe down backward
            pb = P[f"leg.B{side}.{j}"]
            flat = Quaternion(AX_X, math.radians(sign * s.toe[side])).to_matrix() @ pb.bone.matrix_local.to_3x3()
            along = P[f"leg.B{side}.1"].matrix.to_3x3() @ (P[f"leg.B{side}.1"].bone.matrix_local.to_3x3().inverted() @ pb.bone.matrix_local.to_3x3())
            along = Quaternion(along.col[0], math.radians(sign * s.toe[side])).to_matrix() @ along
            R = flat.to_quaternion().slerp(along.to_quaternion(), s.tuck).to_matrix()
            M = R.to_4x4()
            M.translation = pb.matrix.translation
            pb.matrix = M
            bpy.context.view_layer.update()
    bpy.context.view_layer.update()


KEYED = [pb for pb in P if pb.bone.use_deform or pb.name.startswith(("ik.", "pole."))]


def key(frame):
    for pb in KEYED:
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        pb.keyframe_insert("location", frame=frame)
        pb.keyframe_insert("scale", frame=frame)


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


def clip(name, seconds, fn, loop=False, speed=None, **extra):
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
    extras.update(extra)
    CLIPS[name] = extras
    rig.animation_data.action = None
    print("CLIP", name, n, "frames", extras)


# ------------------------------------------------------------ poses and motions
def breathe(s, t, amp=1.0, rate=0.5):
    b = math.sin(2 * math.pi * rate * t)
    s.s1[0] += 0.9 * amp * b
    s.neck[0] -= 0.5 * amp * b
    return s


def look(s, t, keys_yaw, keys_pitch=None, keys_roll=None):
    yaw = snaps(t, keys_yaw)
    s.neck[1] += 0.4 * yaw; s.head[1] += 0.6 * yaw
    if keys_pitch:
        p = snaps(t, keys_pitch); s.head[0] += p
    if keys_roll:
        s.head[2] += snaps(t, keys_roll)
    return s


def tail_flick(s, t, t0, amp=22.0):
    p = pulse(t, t0, 0.07, 0.03, 0.35)
    s.tail[0] += amp * p; s.tail[1] += 0.4 * amp * pulse(t, t0 + 0.03, 0.07, 0.03, 0.35)
    s.hip.z -= 0.0015 * p
    return s


def wing_flick(s, t, t0, amp=0.12):
    p = pulse(t, t0, 0.06, 0.04, 0.18)
    s.spread = [x + amp * p for x in s.spread]
    return s


def idle(t):
    s = breathe(REST.copy(), t)
    s = look(s, t, [(0, 0), (0.6, 26), (1.5, -12), (2.6, -34), (3.4, 6), (4.5, 22), (5.4, 0), (6.0, 0)],
             [(0, 0), (1.5, -8), (2.6, 4), (3.4, 0), (6.0, 0)], [(0, 0), (2.6, 14), (3.4, 0), (6.0, 0)])
    s.crest[0] += 7 * pulse(t, 2.5, 0.25, 0.7, 0.5)
    s = tail_flick(s, t, 4.0)
    s = wing_flick(s, t, 1.0, 0.09)
    return s


PERCH = State()
PERCH.hip = V(0, 0.002, -0.007)
PERCH.hp = 7
PERCH.neck = [-4, 0, 0]
PERCH.head = [-3, 0, 0]
PERCH.tail = [-16, -6, -2]
PERCH.toe = {"L": 48.0, "R": 48.0}


def perch_idle(t):
    s = breathe(PERCH.copy(), t, 1.1)
    s = look(s, t, [(0, 0), (0.9, -24), (2.0, 14), (2.9, 30), (3.9, -6), (5.1, 0), (6.0, 0)],
             [(0, 0), (2.0, -10), (2.9, 0), (6.0, 0)], [(0, 0), (2.9, -12), (3.9, 0), (6.0, 0)])
    s.crest[0] += 9 * math.sin(math.pi * t / 6.0) ** 2
    s = tail_flick(s, t, 2.3, 16)
    s = tail_flick(s, t, 4.7, 12)
    s = wing_flick(s, t, 3.6, 0.10)
    return s


FLY = State()
FLY.hp = -27
FLY.hip = V(0, 0.0, 0.034)
FLY.neck = [18, 0, 0]
FLY.head = [10, 0, 0]
FLY.crest = [-26, -6]
FLY.tail = [-8, 0, 0]
FLY.tuck = 1.0
FLY.toe = {"L": 70.0, "R": 70.0}          # feet clenched
FLY.spread = [1.0, 1.0]


def fly(t):
    T = 0.3                                   # two beats, then a short glide: a jay's flap and glide
    s = FLY.copy()
    if t < 2 * T:
        u = (t / T) % 1.0
        a = 5 + 50 * math.cos(2 * math.pi * u)
        up = math.sin(2 * math.pi * (u - 0.5)) if u > 0.5 else 0.0
        sw = [30 * up, 36 * up]
        k = 1.0 - 0.18 * up
        s.hip.z += 0.004 * math.sin(2 * math.pi * u)
        s.tail[0] += 3 * math.sin(2 * math.pi * u + 1)
    else:
        g = (t - 2 * T) / T
        a = 55 - 47 * math.sin(math.pi * g)
        sw = [0.0, 0.0]; k = 1.0
    s.flap = [a, a]
    s.sweep = [list(sw), list(sw)]
    s.spread = [k, k]
    return s


HOP_T, HOP_V, HOP_DUTY = 0.40, 0.30, 0.55


def hop(t):
    s = REST.copy()
    u = (t / HOP_T) % 1.0
    D = HOP_V * HOP_DUTY * HOP_T
    if u < HOP_DUTY:
        k = u / HOP_DUTY
        dy = -D / 2 + D * k; dz = 0.0
        s.hip.z = -0.013 * math.sin(math.pi * k)
        s.hp = -7 * math.sin(math.pi * k)
        toe = 0.0
    else:
        k = (u - HOP_DUTY) / (1 - HOP_DUTY)
        dy = D / 2 - D * ease(k); dz = 0.016 * math.sin(math.pi * k)
        s.hip.z = 0.016 * math.sin(math.pi * k)
        s.hp = 3 * math.sin(math.pi * k)
        toe = 25 * math.sin(math.pi * k)
        s = wing_flick(s, k * 0.5, 0.0, 0.10)
    for side, sx in SIDES:
        s.foot[side] = REST_FOOT[side] + V(0, dy, dz)
        s.toe[side] = toe
    s.neck[0] -= 0.8 * s.hp
    s.tail[0] = -1.6 * s.hp + 6 * math.sin(2 * math.pi * u - 0.6)
    return s


SCOLD = State()
SCOLD.crest = [34, -10]
SCOLD.hip = V(0, -0.002, -0.005)
SCOLD.hp = -4
SCOLD.neck = [8, 0, 0]
SCOLD.head = [4, 0, 0]
SCOLD.tail = [10, 2, 0]
CALLS = (0.10, 0.38, 0.66)


def scold(t):
    s = breathe(SCOLD.copy(), t, 1.4, rate=2 / 1.5)
    p = max(pulse(t, c, 0.05, 0.08, 0.10) for c in CALLS)
    p2 = max(pulse(t, c + 0.03, 0.05, 0.08, 0.14) for c in CALLS)
    s.jaw = 26 * p
    s.head[0] += 7 * p
    s.neck[0] -= 4 * p
    s.hip.z -= 0.004 * p
    s.hp -= 3 * p
    s.crest[0] += 6 * p
    s.tail[0] += 16 * p2; s.tail[1] += 6 * p2
    s.spread = [0.16 * p2, 0.16 * p2]
    s.flap = [6 * p2, 6 * p2]
    s = look(s, t, [(0, 0), (1.05, 22), (1.4, 0), (1.5, 0)], [(0, 0), (1.05, -6), (1.4, 0), (1.5, 0)])
    return s


def turn(sign):
    def f(t):
        T = 0.55
        s = REST.copy()
        lead = math.sin(math.pi * smooth(t / (0.7 * T)))     # the head leads
        bend = math.sin(math.pi * t / T)
        s.hy = sign * 20 * bend
        s.s1[1] = sign * 8 * bend
        s.neck[1] = sign * 16 * lead
        s.head[1] = sign * 18 * lead
        s.hr = -sign * 4 * bend
        crouch = pulse(t, 0.0, 0.10, 0.02, 0.08)
        air = math.sin(math.pi * min(1.0, max(0.0, (t - 0.12) / 0.28)))
        land = pulse(t, 0.38, 0.06, 0.0, 0.11)
        s.hip.z = -0.009 * crouch + 0.012 * air - 0.006 * land
        for side, sx in SIDES:
            s.foot[side] = REST_FOOT[side] + V(-sign * 0.006 * sx * air, 0, 0.012 * air)
            s.toe[side] = 20 * air
        s.tside = [-sign * 14 * bend, -sign * 6 * bend, 0]
        s.tail[0] = 8 * air
        s.spread = [0.10 * air, 0.10 * air]
        return s
    return f


DIG = State()
DIG.hp = -24
DIG.hip = V(0, -0.004, -0.010)
DIG.s1 = [-12, 0, 0]
DIG.neck = [-38, 0, 0]
DIG.head = [-30, 0, 0]
DIG.tail = [30, 6, 0]
DIG.crest = [-8, 0]
PECKS = (0.25, 0.62, 0.98)
TIP_REST = min((v.co for v in bpy.data.objects["head"].data.vertices), key=lambda c: c.y).copy()


def bill_tip(st):
    apply(st)
    return (P["head"].matrix @ B["head"].matrix_local.inverted()) @ TIP_REST


lo_, hi_ = -70.0, 40.0                                       # neck pitch: bill tip 8 mm off the ground at rest
for _ in range(30):
    mid = (lo_ + hi_) / 2
    DIG.neck[0] = mid
    if bill_tip(DIG).z > 0.008:
        hi_ = mid
    else:
        lo_ = mid
print("DIG neck pitch", round(DIG.neck[0], 2), "bill tip", tuple(round(c, 4) for c in bill_tip(DIG)))


def dig(t):
    s = DIG.copy()
    for c in PECKS:
        p = pulse(t, c, 0.06, 0.03, 0.12)
        s.head[0] -= 6 * p; s.neck[0] -= 3 * p
        s.hip.z -= 0.002 * p
    up = pulse(t, 1.35, 0.15, 0.5, 0.25)                    # looks up, round, and back down
    s.neck[0] += 34 * up; s.head[0] += 20 * up
    s.neck[1] += 18 * up * math.sin(math.pi * min(1, max(0, (t - 1.35) / 0.9)))
    s.crest[0] += 12 * up
    s.tail[0] += 6 * math.sin(2 * math.pi * t / 2.4)
    return s


# ------------------------------------------------------------ the clips
clip("idle", 6.0, idle, loop=True)
clip("perch.idle", 6.0, perch_idle, loop=True)
clip("fly", 0.9, fly, loop=True, speed=5.0)
clip("hop", HOP_T, hop, loop=True, speed=HOP_V)
clip("scold", 1.5, scold, loop=True)
clip("turn.L", 0.55, turn(1), fadeIn=0.1, fadeOut=0.15)
clip("turn.R", 0.55, turn(-1), fadeIn=0.1, fadeOut=0.15)
clip("dig", 2.4, dig, loop=True)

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
