"""Step 4 of the flycatcher: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Every clip is in place: the root never moves. The engine moves the body; in the air it flies it along its path.
A pose is a State: the body (spine.0) lift, pitch, yaw and roll, spine.1, neck and head, the jaw, each wing
(spread 0..1, flap, sweep, and the elbow and wrist folds and flexes), the tail and ribbon bones (lift and swing
per bone), and the feet: on the perch (fixed in the clip's space) or carried by the body (tucked in flight).

Wings: spread turns the folded wing out about the shoulder: a roll of 90 deg about its own length (the outer face
comes up) and a yaw of 78 deg (the tip swings out). Flap then turns the spread wing about the body's long axis.
"""
import bpy, math, os, sys, copy
from mathutils import Vector, Quaternion, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
WORK = os.path.join(HERE, "work")
FPS = 30
NT = len(spec.TAIL_BONES)
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "rig.blend"))
sc = bpy.context.scene
sc.render.fps = FPS
rig = bpy.data.objects["flycatcher"]
P = rig.pose.bones
B = rig.data.bones
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)
SIDES = (("L", 1), ("R", -1))


def V(*a):
    return Vector(a)


REST_FOOT = {s: B[f"leg.B{s}.1"].tail_local.copy() for s, _ in SIDES}
REST_TOE = {s: (B[f"leg.B{s}.2"].tail_local - B[f"leg.B{s}.2"].head_local).normalized() for s, _ in SIDES}


def wing0():
    return dict(spread=0.0, flap=0.0, sweep=0.0, fold1=0.0, flex1=0.0, fold2=0.0, flex2=0.0)


class State:
    def __init__(self):
        self.lift = V(0, 0, 0)       # move of the body (spine.0), metres
        self.pitch = 0.0             # body nose up (deg), about the pivot over the feet
        self.yaw = 0.0               # body to the left
        self.roll = 0.0              # body bank, left side down
        self.s1 = [0.0, 0.0, 0.0]    # spine.1 pitch up, yaw left, roll
        self.neck = [0.0, 0.0, 0.0]
        self.head = [0.0, 0.0, 0.0]
        self.jaw = 0.0               # bill open (deg)
        self.wing = {"L": wing0(), "R": wing0()}
        self.tail = [0.0] * NT       # lift per bone (deg, up)
        self.tside = [0.0] * NT      # swing per bone (deg, to the left)
        self.foot = {s: V(0, 0, 0) for s, _ in SIDES}   # foot offset on the perch
        self.carry = 0.0             # 0 feet on the perch, 1 feet carried by the body
        self.tuck = 0.0              # carried feet: 0 hanging, 1 tucked up and back under the belly

    def copy(self):
        return copy.deepcopy(self)


def lerp(a, b, t):
    return a + (b - a) * t


def mix(a, b, t):
    out = a.copy()
    for k, va in vars(a).items():
        vb = getattr(b, k)
        if isinstance(va, Vector):
            setattr(out, k, va.lerp(vb, t))
        elif isinstance(va, (int, float)):
            setattr(out, k, float(lerp(va, vb, t)))
        elif isinstance(va, list):
            setattr(out, k, [lerp(x, y, t) for x, y in zip(va, vb)])
        elif k == "wing":
            setattr(out, k, {s: {q: lerp(va[s][q], vb[s][q], t) for q in va[s]} for s in va})
        elif k == "foot":
            setattr(out, k, {s: va[s].lerp(vb[s], t) for s in va})
    return out


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def ramp(t, t0, t1):
    return smooth((t - t0) / (t1 - t0)) if t1 > t0 else float(t >= t0)


def bump(t, t0, t1, t2, t3):
    """0 before t0, up to 1 by t1, held, down to 0 by t3 (from t2)."""
    return ramp(t, t0, t1) * (1 - ramp(t, t2, t3))


# ------------------------------------------------------------ applying a state to the rig
AX_X, AX_Y, AX_Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)


def Q(axis, deg):
    return Quaternion(axis, math.radians(deg))


def set_rot(pb, q):
    """A rotation q given in armature axes (as carried by the parent), about the bone's head."""
    R = pb.bone.matrix_local.to_quaternion()
    pb.rotation_quaternion = R.inverted() @ q @ R


def rot(pb, pitch_up=0.0, yaw_left=0.0, roll=0.0):
    set_rot(pb, Q(AX_Z, yaw_left) @ Q(AX_X, -pitch_up) @ Q(AX_Y, roll))


def put_loc(pb, world_delta):
    pb.location = pb.bone.matrix_local.to_3x3().inverted() @ world_delta


def apply(s):
    for pb in P:
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.location = (0, 0, 0)
    put_loc(P["spine.0"], s.lift)
    rot(P["spine.0"], s.pitch, s.yaw, s.roll)
    rot(P["spine.1"], *s.s1)
    rot(P["neck"], *s.neck)
    rot(P["head"], *s.head)
    rot(P["jaw"], -s.jaw)
    for side, sx in SIDES:
        w = s.wing[side]
        set_rot(P[f"wing.{side}.0"], Q(AX_Y, -sx * w["flap"]) @ Q(AX_Z, sx * (w["sweep"] - 78 * w["spread"]))
                @ Q(AX_Y, -sx * 90 * w["spread"]))
        set_rot(P[f"wing.{side}.1"], Q(AX_X, w["fold1"]) @ Q(AX_Z, -sx * w["flex1"]))
        set_rot(P[f"wing.{side}.2"], Q(AX_X, w["fold2"]) @ Q(AX_Z, -sx * w["flex2"]))
    for i, n in enumerate(spec.TAIL_BONES):
        rot(P[n], -s.tail[i], -s.tside[i])        # the tail bones point back: up and left turn the other way
    bpy.context.view_layer.update()
    # feet: on the perch, or carried by the body (hanging, or tucked up and back)
    Mb = P["spine.0"].matrix @ B["spine.0"].matrix_local.inverted()
    for side, sx in SIDES:
        perch = REST_FOOT[side] + s.foot[side]
        carried = Mb @ (REST_FOOT[side] + V(0, 0.004, 0.004) + V(0, 0.026, 0.036) * s.tuck)
        target = perch.lerp(carried, s.carry)
        ik = P[f"ik.B{side}"]
        put_loc(ik, target - ik.bone.head_local)
    bpy.context.view_layer.update()
    for side, sx in SIDES:
        pb = P[f"leg.B{side}.2"]
        perch_dir = REST_TOE[side]
        curl = Q(AX_X, -(35 + 45 * s.tuck)) @ REST_TOE[side]           # toes hang down, or curl back tucked
        body_dir = Mb.to_quaternion() @ curl
        d = perch_dir.lerp(body_dir, s.carry).normalized()
        q = REST_TOE[side].rotation_difference(d)
        Mr = (q.to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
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


def clip(name, seconds, fn, loop=False, speed=None, extra=None):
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
    ex = {"loop": bool(loop)}
    if speed is not None:
        ex["speed"] = float(speed)
    if extra:
        ex.update(extra)
    CLIPS[name] = ex
    rig.animation_data.action = None
    print("CLIP", name, n, "frames", ex)


# ------------------------------------------------------------ poses
REST = State()

# perched: body tilted up, head level, tail down, the ribbons hanging in a long curve below the perch
PERCH = State()
PERCH.pitch = 20
PERCH.lift = V(0, 0, -0.004)              # sitting down a little onto the perch
PERCH.s1 = [4, 0, 0]
PERCH.neck = [-6, 0, 0]
PERCH.head = [-16, 0, 0]
PERCH.tail = [-14, -4, -10, -12, -12, -10, -6, -2]
# upright and slack: perch.idle
SLACK = PERCH.copy()
SLACK.pitch = 28
SLACK.lift = V(0, 0, -0.008)
SLACK.neck = [-10, 0, 0]
SLACK.head = [-18, 0, 0]
SLACK.tail = [-10, -4, -14, -16, -14, -10, -6, -2]
# flying: level body, head out, feet tucked, ribbons trailing straight back
FLY = State()
FLY.pitch = 0
FLY.neck = [-8, 0, 0]
FLY.head = [6, 0, 0]
FLY.carry = 1.0
FLY.tuck = 1.0
FLY.tail = [2, 0, 3, 3, 3, 3, 3, 3]
for s_ in "LR":
    FLY.wing[s_].update(spread=1.0)


def breathe(s, t, amp=1.0, rate=0.9):
    b = math.sin(2 * math.pi * rate * t)
    s.s1[0] += 0.8 * amp * b
    s.lift = s.lift + V(0, 0, 0.0004 * amp * b)
    return s


def ribbon_wave(s, t, period, amp_lift=2.5, amp_side=4.0, waves=1, grow=0.25, phase=0.0):
    """A wave running down the tail and ribbons: whole cycles per period, so loops close."""
    w = 2 * math.pi * waves / period
    for i in range(NT):
        k = 0.25 + grow * i
        s.tail[i] += amp_lift * k * math.sin(w * t - 0.9 * i + phase)
        s.tside[i] += amp_side * k * math.sin(w * t - 0.7 * i + 1.3 + phase)
    return s


def flap_wings(s, ph, depth=1.0):
    """One wingbeat per unit of phase ph: top at 0, bottom at 0.5. Downstroke spread and flexed up at the tip,
    upstroke swept back and folded at the wrist."""
    c = math.cos(2 * math.pi * ph)
    sn = math.sin(2 * math.pi * ph)
    for s_ in "LR":
        w = s.wing[s_]
        w["flap"] += depth * (12 + 48 * c)
        up = max(0.0, -sn)                       # upstroke weight
        w["fold1"] += depth * 22 * up
        w["fold2"] += depth * 38 * up
        w["sweep"] += depth * 14 * up
        w["flex1"] += depth * 10 * sn
        w["flex2"] += depth * 16 * sn
    s.lift = s.lift + V(0, 0, 0.003 * depth * -sn)
    s.pitch += 2.0 * depth * sn
    return s


def glide_wings(s, depth=1.0):
    for s_ in "LR":
        w = s.wing[s_]
        w["flap"] += depth * 6
        w["flex2"] += depth * 8
        w["sweep"] += depth * 6
    return s


# ------------------------------------------------------------ the clips
def idle(t):
    T = 4.0
    s = breathe(PERCH.copy(), t)
    # quick head turns, held between: birds look in snaps
    looks = [(0.0, 0, 0), (0.55, 32, 0), (1.45, -18, 0), (2.25, -10, 16), (3.15, 12, -6), (3.75, 0, 0)]
    yaw = roll = 0.0
    for (t0, y0, r0), (t1, y1, r1) in zip(looks, looks[1:]):
        if t >= t1 - 0.09:
            yaw, roll = y1, r1
            k = ramp(t, t1 - 0.09, t1)
            yaw, roll = lerp(y0, y1, k), lerp(r0, r1, k)
    s.neck[1] += 0.45 * yaw
    s.head[1] += 0.55 * yaw
    s.head[2] += roll
    # a little tail wag
    s.tail[0] += 4 * math.sin(2 * math.pi * t / 2.0)
    s = ribbon_wave(s, t, T, amp_lift=2.0, amp_side=4.0, waves=1)
    return s


def perch_idle(t):
    T = 6.0
    s = breathe(SLACK.copy(), t, amp=0.8)
    s.neck[1] += 14 * math.sin(2 * math.pi * t / T)
    s.head[1] += 12 * math.sin(2 * math.pi * t / T)
    s.head[0] += 10 * bump(t, 4.6, 4.8, 5.3, 5.5)          # glances up
    # tail flick: the tail snaps up and fans the ribbons, which whip after it
    fl = bump(t, 1.8, 1.92, 2.0, 2.5)
    for i in range(NT):
        lag = ramp(t, 1.8 + 0.05 * i, 1.95 + 0.05 * i) * (1 - ramp(t, 2.05 + 0.07 * i, 2.7 + 0.08 * i))
        s.tail[i] += (22 if i == 0 else 8) * (fl if i == 0 else lag)
    # wings shuffle
    sh = bump(t, 3.8, 3.95, 4.05, 4.3)
    for s_ in "LR":
        s.wing[s_]["spread"] += 0.10 * sh
        s.wing[s_]["flap"] += 10 * sh
    s = ribbon_wave(s, t, T, amp_lift=1.5, amp_side=5.0, waves=1)
    return s


FLY_T = 0.8


def fly(t):
    s = FLY.copy()
    beat = 0.2
    if t < 2 * beat:
        s = flap_wings(s, t / beat)
    else:
        # a short bound: from the top of the stroke the wings glide half closed, then open for the next downstroke
        k = bump(t, 2 * beat, 2 * beat + 0.12, FLY_T - 0.12, FLY_T)
        s = flap_wings(s, 0.0)
        for s_ in "LR":
            w = s.wing[s_]
            w["flap"] = lerp(w["flap"], 10, k)
            w["spread"] = lerp(1.0, 0.6, k)
            w["fold2"] += 30 * k
            w["sweep"] += 18 * k
        s.lift = s.lift + V(0, 0, -0.002 * math.sin(math.pi * (t - 2 * beat) / (FLY_T - 2 * beat)))
    s = ribbon_wave(s, t, FLY_T, amp_lift=4.0, amp_side=3.0, waves=1, grow=0.3)
    return s


HOP_T = 0.5


def hop(t):
    s = PERCH.copy()
    s.pitch = 14
    crouch = bump(t, 0.0, 0.08, 0.10, 0.16) * 0.5 + bump(t, 0.40, 0.45, 0.47, HOP_T) * 0.5
    air = bump(t, 0.12, 0.24, 0.30, 0.42)
    h = 0.03 * math.sin(math.pi * max(0.0, min(1.0, (t - 0.13) / 0.28)))
    s.lift = V(0, 0, h - 0.006 * crouch)
    s.pitch += -6 * crouch + 4 * air
    s.carry = smooth((t - 0.14) / 0.06) * (1 - smooth((t - 0.36) / 0.06))
    s.tuck = 0.0
    for s_ in "LR":
        s.wing[s_]["spread"] = 0.22 * air
        s.wing[s_]["flap"] = 22 * air
    s.tail[0] += 14 * bump(t, 0.38, 0.44, 0.46, HOP_T)          # tail flick on landing
    s.neck[0] -= 6 * crouch
    s = ribbon_wave(s, t, HOP_T, amp_lift=3.0, amp_side=2.0, waves=1)
    return s


def turn(sign):
    T = 0.7

    def f(t):
        s = breathe(PERCH.copy(), t)
        k = math.sin(math.pi * t / T)
        air = bump(t, 0.12, 0.22, 0.36, 0.48)
        s.lift = V(0, 0, 0.012 * air - 0.004 * bump(t, 0.0, 0.1, 0.1, 0.15) - 0.004 * bump(t, 0.45, 0.52, 0.55, T))
        s.yaw = sign * 16 * k
        s.roll = -sign * 6 * air
        s.neck[1] += sign * 28 * k
        s.head[1] += sign * 18 * k
        s.carry = air
        for s_ in "LR":
            s.wing[s_]["spread"] = 0.18 * air
            s.wing[s_]["flap"] = 18 * air
        for i in range(NT):
            s.tside[i] -= sign * (10 if i < 2 else 6) * math.sin(math.pi * max(0.0, min(1.0, (t - 0.04 * i) / T)))
        return s
    return f


SALLY_T = 2.6


def sally(t):
    # phases: perched and spotting | launch | flutter and snap | glide back | land
    perch = PERCH.copy()
    spot = bump(t, 0.0, 0.18, 0.3, 0.42)
    perch.neck[0] += 10 * spot
    perch.head[0] += 6 * spot
    perch.lift = V(0, 0, -0.005 * bump(t, 0.18, 0.30, 0.32, 0.40))      # crouch before the leap
    perch = ribbon_wave(perch, t, 2.6, amp_lift=1.5, amp_side=3.0)

    # in the air: the hover (pitched up, tail down to brake), then the glide (level, banking round)
    air = FLY.copy()
    hover = bump(t, 0.45, 0.65, 1.15, 1.40)
    air.pitch = 24 * hover
    air.tail = [lerp(a, b, hover) for a, b in zip(FLY.tail, [-18, -6, -4, -2, 0, 0, 0, 0])]
    air.neck = [lerp(-8, 16, hover), 0, 0]
    air.head = [lerp(6, -18, hover), 0, 0]
    # the snap: head jabs, bill opens and shuts
    jab = bump(t, 0.86, 0.94, 0.98, 1.08)
    air.neck[0] += 10 * jab
    air.head[0] += 8 * jab
    air.jaw = 32 * bump(t, 0.84, 0.93, 0.95, 0.99)
    # wings: flutter from the launch to the end of the hover, glide after, flare before landing
    flutter = 1 - ramp(t, 1.30, 1.42)
    flare = bump(t, 2.05, 2.18, 2.30, 2.48)
    air = flap_wings(air, (t - 0.30) / 0.18, depth=flutter)
    air = glide_wings(air, depth=1 - flutter)
    bank = bump(t, 1.35, 1.6, 1.8, 2.05)
    air.roll = 22 * bank
    air.yaw = 8 * bank
    air.pitch += 32 * flare
    for s_ in "LR":
        air.wing[s_]["flap"] += 40 * flare
        air.wing[s_]["fold2"] += 10 * flare
    air.tail[0] -= 16 * flare
    air.carry = 1.0
    air.tuck = 1.0 - ramp(t, 1.9, 2.2)                     # feet come down for the landing
    air = ribbon_wave(air, t, 2.6, amp_lift=5.0, amp_side=4.0, waves=3, grow=0.3)
    up = ramp(t, 0.30, 0.48) * (1 - ramp(t, 2.30, 2.48))
    s = mix(perch, air, up)
    # the wings fold last on landing; the ribbons swing down after the body and settle
    settle = ramp(t, 2.30, SALLY_T)
    for i in range(2, NT):
        s.tail[i] += 10 * math.sin(math.pi * settle * 1.5) * (1 - settle) * (0.5 + 0.1 * i)
    return s


clip("idle", 4.0, idle, loop=True)
clip("perch.idle", 6.0, perch_idle, loop=True)
clip("fly", FLY_T, fly, loop=True, speed=round(6.0 * spec.EXPORT_SCALE, 3))        # speeds in real-size metres
clip("hop", HOP_T, hop, loop=True, speed=round(0.24 * spec.EXPORT_SCALE, 3))
clip("sally", SALLY_T, sally, extra={"fadeIn": 0.2, "fadeOut": 0.3})
clip("turn.L", 0.7, turn(1))
clip("turn.R", 0.7, turn(-1))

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
