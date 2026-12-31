"""Step 4 of the tiger: the clips (docs/ASSETS.md), keyed on the rig in work/rig.blend. Writes work/anim.blend.

Every clip but the root-motion ones is in place: the root never moves; the ground slides back under the feet in a
gait. The root-motion clips (walk.start, walk.stop, walk.stop.half, walk.L/R, turn.L45 ... turn.R180) move the bone `root`. A pose is a State:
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
        self.blade = [0., 0.]         # vertical glide of the scapula over the ribs, metres
        self.foot = {l: REST_FOOT[l].copy() for l in LEGS}
        self.fdir = {l: REST_DIR[l].copy() for l in LEGS}
        self.toe = {l: 0.0 for l in LEGS}   # hind toes / front paw curl (deg)
        self.knee = {l: V(0, 0, 0) for l in LEGS if l[0] == "B"}   # the way the hind knee points out from the line hip-hock (0: as at rest)
        self.splay = {l: 0.0 for l in LEGS if l[0] == "B"}         # yaw of the whole hind leg below the hip (deg, to the left)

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


HIND = {l: (rest_head(f"leg.{l}.0"), rest_tail(f"leg.{l}.0"), rest_tail(f"leg.{l}.1")) for l in LEGS if l[0] == "B"}   # hip, knee, hock


def pelvis(s):
    """The pelvis's turn (as rot() makes it), and where a rest point that moves with it stands."""
    q = Quaternion(AX_Z, math.radians(s.hy)) @ Quaternion(AX_X, math.radians(-s.hp)) @ Quaternion(AX_Y, math.radians(s.hr))
    o = rest_head("spine.0")
    return q, lambda p: o + s.hip + q @ (p - o)


def beside(v, u):
    """The part of v square to u, as a direction."""
    return (v - u * v.dot(u)).normalized()


def pole_twist(l):
    # the rest pole stands a few degrees beside the plane of the rest leg: keep that angle, so an unmoved leg stays put
    h, k, a = HIND[l]
    u = (a - h).normalized()
    x, y = beside(k - h, u), beside(rest_head(f"pole.{l}") - h, u)
    return math.atan2(x.cross(y).dot(u), x.dot(y))


def pole_move(s, l):
    q, at = pelvis(s)
    hip = at(HIND[l][0])
    u = (s.foot[l] - s.fdir[l] * DIR_LEN[l] - hip).normalized()
    return q.inverted() @ (hip + Quaternion(u, pole_twist(l)) @ beside(s.knee[l], u) * 0.6 - at(rest_head(f"pole.{l}")))


def thigh(s, l):
    """The way the thigh points in a pose with its knee set: the IK's own triangle."""
    h, k, a = HIND[l]
    if s.knee[l].length == 0:
        return (k - h).normalized()
    line = s.foot[l] - s.fdir[l] * DIR_LEN[l] - pelvis(s)[1](h)
    d, u, up = line.length, line.normalized(), (k - h).length
    along = (up ** 2 - (a - k).length ** 2 + d * d) / (2 * d)
    return (u * along + beside(s.knee[l], u) * math.sqrt(max(0.0, up ** 2 - along ** 2))) / up


def splay(s, l):
    return Quaternion(AX_Z, math.radians(s.splay.get(l, 0.0)))


def fold(s, l, way):
    """Lay out a hind leg from its thigh: the knee where `way` points, the hock where shin and hock bone meet behind
    it. So the knee goes where the pose wants it, not where the feet and the IK happen to drive it."""
    h, k, a = HIND[l]
    hip = pelvis(s)[1](h)
    knee = hip + way.normalized() * (k - h).length
    shin, line = (a - k).length, s.foot[l] - knee
    u, d = line.normalized(), min(line.length, 0.998 * (shin + DIR_LEN[l]))
    along = (shin ** 2 - DIR_LEN[l] ** 2 + d * d) / (2 * d)
    hock = knee + u * along + beside(splay(s, l) @ AX_Y, u) * math.sqrt(max(0.0, shin ** 2 - along ** 2))
    s.fdir[l] = (s.foot[l] - hock).normalized()
    s.knee[l] = beside(knee - hip, (hock - hip).normalized())


def apply(s, root=None):
    """Pose the rig. root: (x, y, yaw left in radians) of the bone `root` in armature space (root-motion clips);
    the state itself is in the root's own frame."""
    for pb in P:
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.location = (0, 0, 0)
    ryaw = 0.0
    if root is not None:
        put_loc(P["root"], V(root[0], root[1], 0))
        rot(P["root"], yaw_left=math.degrees(root[2]))
        ryaw = root[2]
    RZ = Quaternion(AX_Z, ryaw).to_matrix()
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
        blade = P[f"leg.F{side}.0"]
        put_loc(blade, V(0, 0, s.blade[i]))
        rot(blade, pitch_up=s.scap[i])
    for i in range(6):
        rot(P[f"tail.{i}"], s.tail[i], s.tside[i])
    bpy.context.view_layer.update()
    # feet: put each IK target where the chain must end so the pointed bone lands on the toe
    for l in LEGS:
        db = dir_bone(l)
        chain_end = s.foot[l] - s.fdir[l] * DIR_LEN[l]
        ik = P[f"ik.{l}"]
        put_loc(ik, chain_end - ik.bone.head_local)
        if l in s.knee and s.knee[l].length > 0:
            put_loc(P[f"pole.{l}"], pole_move(s, l))
    bpy.context.view_layer.update()
    for l in LEGS:
        pb = P[dir_bone(l)]
        Z = splay(s, l)                           # yaw first, so the sole of a splayed paw stays level
        q = Z @ REST_DIR[l].rotation_difference(Z.inverted() @ s.fdir[l])
        Mr = (RZ @ q.to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
        Mr.translation = pb.matrix.translation
        pb.matrix = Mr
    bpy.context.view_layer.update()
    for l in LEGS:
        if l[0] == "B":                           # hind toes: flat to the ground, plus curl
            pb = P[f"leg.{l}.3"]
            Mr = (RZ @ (splay(s, l) @ Quaternion(AX_X, math.radians(s.toe[l]))).to_matrix() @ pb.bone.matrix_local.to_3x3()).to_4x4()
            Mr.translation = pb.matrix.translation
            pb.matrix = Mr
    bpy.context.view_layer.update()


KEYED = [pb for pb in P if pb.bone.use_deform or pb.name.startswith(("ik.", "pole.B"))]


def key(frame):
    for pb in KEYED:
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        pb.keyframe_insert("location", frame=frame)


CLIPS = {}


def windows_to_contacts(T, air):
    """Per foot stance ranges in [0, T] (seconds, galley.contacts format) from the windows each foot is in the air."""
    out = {}
    for l in LEGS:
        ranges, t = [], 0.0
        for (a, b) in sorted(air.get(l, [])):
            a, b = max(0.0, a), min(T, b)
            if b <= a:
                continue
            if a > t + 1e-6:
                ranges.append([round(t, 4), round(a, 4)])
            t = max(t, b)
        if t < T - 1e-6:
            ranges.append([round(t, 4), round(T, 4)])
        out[f"leg.{l}"] = ranges
    return out


def gait_air(T, duty, offsets):
    """A looping gait's swing windows in [0, T]: foot l is in the air while (t / T + offset) % 1 >= duty."""
    air = {}
    for l in LEGS:
        a = ((duty - offsets[l]) % 1.0) * T          # lift-off
        b = a + (1 - duty) * T                         # touch-down
        air[l] = [(a, b)] if b <= T else [(a, T), (0.0, b - T)]
    return air


def clip(name, seconds, fn, loop=False, speed=None, extras_more=None, contacts=None):
    """Key fn(t) for t in [0, seconds] at FPS. A loop's last key equals its first. fn may return (state, root)
    for a root-motion clip."""
    act = bpy.data.actions.new(name)
    rig.animation_data_create()
    rig.animation_data.action = act
    n = int(round(seconds * FPS))
    for f in range(n + 1):
        t = f / FPS
        r = fn(t if not (loop and f == n) else 0.0)
        if isinstance(r, tuple):
            apply(r[0], root=r[1])
        else:
            apply(r)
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
    if extras_more:
        extras.update(extras_more)
    # every clip says when each paw is planted (docs/ASSETS.md, contacts): the windows a foot is in the air come
    # from the clip itself; a clip with none holds all four paws down throughout
    if "contacts" not in extras:
        air = contacts if contacts is not None else getattr(fn, "air", {})
        extras["contacts"] = windows_to_contacts(seconds, air)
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


def tail_hang(s, t, sway=4.0, rate=0.23, tip=6.0, tip_rate=None):
    for i in range(6):
        s.tside[i] += sway * (0.3 + 0.15 * i) * math.sin(2 * math.pi * rate * t - 0.5 * i)
    s.tside[5] += tip * math.sin(2 * math.pi * (tip_rate or rate * 2.3) * t)
    return s


def sole(l, d):
    """How high the toe (fore) or the ball (hind) of a paw that points along d stands when its lowest skin touches the
    ground (measured on the skin). The flatter a paw lies, the more it rests on the pad behind that point."""
    p = math.degrees(math.asin(max(-1.0, min(1.0, -d.z))))
    if l[0] == "F":
        return max(REST_FOOT[l].z, 0.115 - 0.0026 * p)
    return REST_FOOT[l].z + 0.019 * math.sin(math.radians(90 * max(0.0, min(1.0, (42 - p) / 48))))


# SIT: rump on the ground behind the heels, hocks flat, knees up beside the belly, chest up on straight fore legs
SIT = State()
SIT.hip = V(0, -0.014, -0.595)
SIT.hp = 50
SIT.s1 = [-10, 0, 0]
SIT.s2 = [-20, 0, 0]
SIT.neck = [-3, 0, 0]
SIT.head = [-16, 0, 0]
for l, sx in (("BL", 1), ("BR", -1)):
    SIT.foot[l] = V(0.195 * sx, 0.482, 0.089)    # in the plane of the thigh, so knee and hock bend without a twist
    SIT.splay[l] = 18 * sx
    fold(SIT, l, V(0.199 * sx, -0.611, 0.766))   # the hocks then lie flat
    SIT.toe[l] = 10
for l in ("FL", "FR"):
    SIT.foot[l] = REST_FOOT[l] + V(0, 0.10, 0)
SIT.tail = [-89, -31, -21, -16, 3, 53]
SIT.tside = [-5, -16, -40, -33, -4, 14]

# LIE: the sphinx: belly and elbows down, fore arms flat out in front, hind legs folded beside the belly, head up
LIE = State()
LIE.hip = V(0, 0.053, -0.500)
LIE.hp = 14
LIE.s1 = [-11, 0, 0]
LIE.s2 = [1, 0, 0]
LIE.neck = [14, 0, 0]
LIE.head = [-15, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    LIE.fdir[l] = V(0.03 * sx, -1, -0.364).normalized()
    LIE.foot[l] = V(0.16 * sx, -0.69, sole(l, LIE.fdir[l]))
for l, sx in (("BL", 1), ("BR", -1)):
    LIE.foot[l] = V(0.227 * sx, 0.560, 0.089)
    LIE.splay[l] = 22 * sx
    fold(LIE, l, V(0.334 * sx, -0.826, 0.454))
    LIE.toe[l] = 10
LIE.tail = [-10, -29, -52, -14, 9, 50]
LIE.tside = [-3, -10, -25, -52, -14, 13]

# SOAK: in the pool: the same with the chest and chin up, so head and shoulders stand out of the water
SOAK = LIE.copy()
SOAK.s1 = [-9, 0, 0]
SOAK.s2 = [3, 0, 0]
SOAK.neck = [20, 0, 0]
SOAK.head = [-16, 0, 0]
for l, sx in (("FL", 1), ("FR", -1)):
    SOAK.foot[l] = V(0.16 * sx, -0.69, LIE.foot[l].z)

WALK_HEAD = dict(neck=[-25, 0, 0], head=[15, 0, 0])


def carry(k):
    """Toe height in flight. Pick it up early, reach low and settle onto the pad."""
    k = max(0., min(1., k))
    return (4*k*(1-k))**1.45 * (1.32 - .72*k)


def wrist(k):
    # Peel off the ground, fold the wrist, then open it before touchdown.
    return 43 * math.sin(math.pi * min(1., k*1.19))**1.55


def reach(k, duty):
    # Match the rearward velocity at both ends of stance, including the
    # instant the paw lands. The world-space trajectory has zero end speeds.
    return (smooth(k) - k*(1-duty)) / duty


# how far a fore paw rolls up onto its toes at the end of a stance (deg): the wrist rises, so the leg reaches a
# paw far behind it without the IK falling short (which lifts and slides the toe)
FRONT_ROLL = 40.0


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
            else:
                heel = FRONT_ROLL * smooth((k - 0.65) / 0.35)   # the fore paw rolls onto its toes: the wrist rises
            curl = 0.0
        else:                                         # swing: up and forward
            k = (u - duty) / (1 - duty)
            e = reach(k, duty)
            y = base.y + sweep / 2 - sweep * e
            z = base.z + (lift if l[0] == "F" else (hind_lift or lift)) * carry(k)
            heel = (22 if l[0] == "B" else FRONT_ROLL) * (1 - smooth(k / 0.5))
            curl = wrist(k)
        s.foot[l] = V(base.x, y, z)
        if l[0] == "F":
            d = REST_DIR[l].copy()
            q = Quaternion(AX_X, math.radians(curl + heel))   # paw rolls onto the toes, then curls back under in the swing
            s.fdir[l] = (q @ d).normalized()
        else:
            q = Quaternion(AX_X, math.radians(heel + 0.4 * curl))
            s.fdir[l] = (q @ REST_DIR[l]).normalized()
            s.toe[l] = 0.5 * curl
    # Weight travels from the pelvis to the planted foreleg. Each end of
    # the spine rises over its supporting foot at a different time.
    ph = 2 * math.pi * u0
    hind = ph + 2*math.pi*offsets["BL"]
    front = ph + 2*math.pi*offsets["FL"]
    sway = math.sin(hind-.24)
    high = -math.cos(2*hind-.28)
    chest = -math.cos(2*front-.46)
    s.hip = V(.021*sway, .005*math.sin(2*hind), -.019 + bob*high)
    s.hr = -roll * sway
    s.hy = 2.4 * math.cos(hind-.29)
    s.s1[1] = -s.hy - 2.7*sway
    s.s2[1] = 2.7*sway + 1.4*math.cos(front)
    s.s1[0] = 1.37 * (chest-high)
    s.s2[2] = -s.hr - roll * .84 * math.sin(front-.35)
    for i, l in enumerate(("FL", "FR")):
        f = 2*math.pi*(u0 + offsets[l])
        # Advance the blade with the reaching paw. It crests through the
        # coat as the chest hangs between the two scapulae at mid-stance.
        s.scap[i] = 11.5*math.cos(f-.28) + 2.2*math.sin(2*f)
        s.blade[i] = .023*math.sin(f-.30) - .006*math.cos(2*f)
    hd = head or WALK_HEAD
    nod = 1.7*math.sin(2*front-.35)
    s.neck = [hd["neck"][0] - .82*s.s1[0] + nod, -1.7*math.cos(front-.36), 0]
    s.head = [hd["head"][0] - .58*nod, .53*math.sin(front), 1.75*math.sin(front-.65)]
    for i in range(6):
        # The tip follows the pelvis with a delay that grows down the tail.
        s.tail[i] = [-13, -16, -6, -12, -23, -33][i] + (1.1+.38*i)*math.sin(hind-.81*i)
        s.tside[i] = (2.2+.48*i)*math.sin(hind-.72*i)
    s.ears = [5 + 2*math.sin(front-.8), 7 - 2*math.sin(front-.4)]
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
    f.air = {l: [(t0 * 1.2, (t0 + 0.3) * 1.2)] for l, t0 in (("FL", 0.1), ("FR", 0.3), ("BR", 0.45), ("BL", 0.65))}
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


def held(pose, T, amp=1.0, look=8.0, ears=True):
    """A pose held for a loop of T seconds. Breath, gaze and tail each swing a whole number of times in it, so
    nothing jumps where the loop starts again."""
    whole = lambda rate: max(1, round(rate * T)) / T

    def f(t):
        s = breathe(pose.copy(), t, amp, whole(0.32))
        lk = look * math.sin(2 * math.pi * whole(0.2) * t)
        s.neck[1] += 0.5 * lk
        s.head[1] += 0.6 * lk
        if ears and 3.1 < t < 3.4:
            s.ears[1] = 22 * math.sin(math.pi * (t - 3.1) / 0.3)
        s = tail_hang(s, t, sway=2.5, rate=whole(0.2), tip=10, tip_rate=whole(0.46))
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


def step_clip(a, b, T, steps, lift=(0.10, 0.10), body=None):
    """Pose a to pose b with the feet moved only by deliberate steps. steps = [(leg, t0, t1), ...] or
    [(leg, t0, t1, f0, f1), ...] (seconds; the step carries the foot from the fraction f0 of its way from a's place
    to b's to f1; a foot may step more than once). Between steps a foot stands still, so a planted paw never
    slides; its angle (paw flattening, hock folding) follows the body, rolling about the point on the ground, which
    keeps the height at which its sole touches. Its horizontal move is eased twice, so near
    the ground (lift-off and landing) it barely moves. body(t) is the body on its way from a to b (default: blended
    over the whole clip). The thigh turns from its way in a to its way in b by the share of the hip's height gone:
    so the knee goes straight from its height in a to its height in b, whatever the feet do meanwhile."""
    per = {l: [] for l in LEGS}
    for st in steps:
        l, t0, t1 = st[:3]
        f0, f1 = (st[3], st[4]) if len(st) > 3 else (0.0, 1.0)
        per[l].append((t0, t1, f0, f1))
    for l in LEGS:
        per[l].sort()
    way = {l: (thigh(a, l), thigh(b, l)) for l in HIND}
    hip_z = lambda s, l: pelvis(s)[1](HIND[l][0]).z

    def place(l, f):
        return a.foot[l].lerp(b.foot[l], f)

    def swing(s, l):
        w0, w1 = way[l]
        w = w0.lerp(w1, (hip_z(a, l) - hip_z(s, l)) / (hip_z(a, l) - hip_z(b, l)))
        w.y = -math.sqrt(max(0.0, 1 - w.x ** 2 - w.z ** 2))
        fold(s, l, w)

    def f(t):
        kb = smooth(t / T)
        s = body(t) if body else mix(a, b, kb)
        for l in LEGS:
            # the paw's angle follows the body all the time: a planted paw rolls about its ground point (the hind
            # ball, the fore toes), which does not move it, so the hocks fold and the fore paws flatten as the
            # body goes down
            d_body = a.fdir[l].lerp(b.fdir[l], kb).normalized()
            toe_body = a.toe[l] + (b.toe[l] - a.toe[l]) * kb
            frac, up, curl = 0.0, 0.0, 0.0
            for (t0, t1, f0, f1) in per[l]:
                if t >= t1:
                    frac = f1
                elif t > t0:
                    u = (t - t0) / (t1 - t0)
                    frac = f0 + (f1 - f0) * smooth(smooth(u))
                    up = (lift[0] if l[0] == "F" else lift[1]) * math.sin(math.pi * u) ** 0.6
                    curl = (FORE_CURL if l[0] == "F" else HIND_CURL) * math.sin(math.pi * u)      # the paw curls under in the air
                    break
                else:
                    break
            s.foot[l] = place(l, frac)
            s.fdir[l] = (Quaternion(AX_X, math.radians(curl)) @ d_body).normalized()
            s.toe[l] = toe_body + 0.5 * curl
            if l in HIND:
                s.splay[l] = a.splay[l] + (b.splay[l] - a.splay[l]) * frac      # the paw turns out in the air, not on the ground
                swing(s, l)
            s.foot[l].z = sole(l, s.fdir[l]) + up
            if l in HIND:
                swing(s, l)
        return s
    f.air = {l: [(t0, t1) for (t0, t1, _, _) in per[l]] for l in LEGS}
    return f


# how a paw steps while the body goes down or comes up: low and flat, since a high step folds a leg that is
# already bent into the chest or haunch (skin stretch)
HIND_CURL = 5.0
FORE_CURL = 14.0
FORE_LIFT = 0.06
HIND_LIFT = 0.05


def shift(a, b, T, fore, rear, dip):
    """The body's way from a to b: the rump moves over the share `rear` = (from, to) of the clip and the fore end over
    `fore`; while one is ahead of the other the back tilts, by up to dip degrees nose down as the fore end leads
    (dip < 0: nose up, for a fore end that leads on the way up)."""
    def body(t):
        kf, kr = (smooth((t / T - x) / (y - x)) for x, y in (fore, rear))
        s = mix(a, b, kr)
        s.hp -= dip * (kf - kr)
        s.neck[0] += 0.7 * dip * (kf - kr)      # the head stays about level
        return s
    return body


def down_clip(end, T):
    """Down in front first: the fore paws walk out and the elbows fold, then the hind feet step in under the hips and
    the rump follows."""
    return step_clip(REST, end, T, [("FL", 0.05 * T, 0.27 * T), ("FR", 0.2 * T, 0.42 * T), ("BL", 0.38 * T, 0.6 * T), ("BR", 0.54 * T, 0.76 * T)],
                     lift=(FORE_LIFT, HIND_LIFT), body=shift(REST, end, T, (0.0, 0.8), (0.12, 1.0), 20))


def up_clip(start, T):
    """The fore arms press up a beat before the rump leaves the ground; the hind feet step back out once the hips are
    half way up, so no thigh has to fold over its shin, then the fore feet back in. (The engine adds the small rock
    forward over the fore paws.)"""
    return step_clip(start, REST, T, [("BL", 0.34 * T, 0.56 * T), ("BR", 0.5 * T, 0.72 * T), ("FL", 0.6 * T, 0.8 * T), ("FR", 0.76 * T, 0.96 * T)],
                     lift=(FORE_LIFT, HIND_LIFT), body=shift(start, REST, T, (0.0, 0.82), (0.05, 0.95), -16))


# ------------------------------------------------------------ the clips
# Lateral sequence. Each hind paw lands a quarter cycle before the
# forepaw on its side. The straight walk, curves and transitions share it.
WALK_OFFS = {"BR": 0.0, "FR": 0.75, "BL": 0.5, "FL": 0.25}
WALK = dict(T=1.1, duty=0.62, sweep=1.1 * 0.62 * 1.1)
TROT = dict(T=19 / 30, duty=0.45, sweep=2.4 * 0.45 * 19 / 30)
clip("idle", 6.0, idle, loop=True)
clip("walk", WALK["T"], lambda t: gait(t, WALK["T"], WALK["duty"], WALK_OFFS,
                                        WALK["sweep"], 0.11, 0.012, 3.0, hind_lift=0.10), loop=True, speed=1.1,
     contacts=gait_air(WALK["T"], WALK["duty"], WALK_OFFS))
clip("trot", TROT["T"], lambda t: gait(t, TROT["T"], TROT["duty"], {"BL": 0.0, "FR": 0.04, "BR": 0.5, "FL": 0.54},
                                        TROT["sweep"], 0.15, 0.02, 2.0, hind_lift=0.13,
                                        head=dict(neck=[-6, 0, 0], head=[5, 0, 0])), loop=True, speed=2.4,
     contacts=gait_air(TROT["T"], TROT["duty"], {"BL": 0.0, "FR": 0.04, "BR": 0.5, "FL": 0.54}))
clip("turn.L", 1.2, turn(1))
clip("turn.R", 1.2, turn(-1))
clip("sit", 1.3, step_clip(REST, SIT, 1.3, [("BL", 0.15, 0.5), ("BR", 0.42, 0.77), ("FL", 0.72, 0.97), ("FR", 0.92, 1.17)], lift=(0.04, 0.06)))
clip("sit.idle", 5.0, held(SIT, 5.0), loop=True)
clip("stand", 1.0, step_clip(SIT, REST, 1.0, [("FL", 0.05, 0.25), ("FR", 0.2, 0.4), ("BL", 0.38, 0.7), ("BR", 0.63, 0.95)], lift=(0.04, 0.06)))
clip("lie", 2.2, down_clip(LIE, 2.2))
clip("lie.idle", 6.0, held(LIE, 6.0, amp=1.3, look=12), loop=True)
clip("rise", 2.0, up_clip(LIE, 2.0))
clip("sniff", 2.6, sniff)
clip("yawn", 2.4, yawn)
clip("soak.in", 2.4, down_clip(SOAK, 2.4))
clip("soak.idle", 6.0, held(SOAK, 6.0, amp=0.8, look=14), loop=True)
clip("soak.out", 2.0, up_clip(SOAK, 2.0))

# ------------------------------------------------------------ clips that move the body (root motion)
# docs/ASSETS.md, "Clips that move the body": the bone `root` carries the body's X/Z travel and yaw; a planted foot
# stays put in the clip's own (world) space. The state of the rig is in the root's frame; `apply(s, root=...)`.
WALK_BASE = {l: REST_FOOT[l] + (V(0, -0.03, 0) if l[0] == "B" else V(0, 0, 0)) for l in LEGS}
HIND_GAP = 0.28                                    # between the hind paws as one passes the other; at rest 0.31
HEEL_T = 0.35 * WALK["duty"] * WALK["T"]          # the hind heel rises over this long before lift-off (as in gait)


def to_world(pose, p):
    x, y, a = pose
    c, sn = math.cos(a), math.sin(a)
    return V(x + c * p.x - sn * p.y, y + sn * p.x + c * p.y, p.z)


def to_local(pose, p):
    x, y, a = pose
    c, sn = math.cos(a), math.sin(a)
    dx, dy = p.x - x, p.y - y
    return V(c * dx + sn * dy, -sn * dx + c * dy, p.z)


def walk_local(t_phase):
    """The walk's feet in the body frame at walk time t_phase (steady speed)."""
    g = gait(t_phase, WALK["T"], WALK["duty"], WALK_OFFS, WALK["sweep"], 0.11, 0.012, 3.0, hind_lift=0.10)
    return g


class Steps:
    """Footwork of one root-motion clip.
    path(t) -> (x, y, yaw) of the root; swings[l] = [(t_lift, t_down), ...] (may start before 0 or end after T);
    base[l]: a foot's place in the body frame at mid-stance; start[l] / end[l]: the foot in the body frame at t=0 / T
    (a foot in the air there: its place in the swing at that moment); lead(l, t) -> (sideways, yaw) moves the print
    of a stance in the middle of the clip, for a body that bends away from its root."""

    def __init__(self, T, path, swings, base, start, end, lift=(0.11, 0.10), roll=None, from_rest=True, lead=None):
        self.T, self.path, self.swings, self.base, self.start, self.end, self.lift = T, path, swings, base, start, end, lift
        self.walking = roll is None
        self.stepping = not self.walking or abs(path(T)[2]) < 1e-6     # separate steps, not the strides of a steady curve
        self.roll = FRONT_ROLL if roll is None else roll       # the fore paw's roll onto its toes before lift-off
        self.from_rest = from_rest   # False: the feet at t=0 are mid-walk, so a stance at 0 began before the clip
        self.seg = {}
        for l in LEGS:
            sw = sorted(swings[l])
            segs = []
            prev = None if (sw and sw[0][0] < 0) else 0.0      # a stance from 0 unless the foot is in the air at 0
            for (a, b) in sw:
                if prev is not None and a > prev:
                    segs.append(["stance", prev, a])
                segs.append(["swing", a, b])
                prev = b
            if prev is not None and prev < T:
                segs.append(["stance", prev, T])
            # plants: where each stance's foot stands in world space, and which way it points (yaw)
            for sg in segs:
                if sg[0] != "stance":
                    continue
                t0, t1 = sg[1], sg[2]
                side, yaw = 0.0, 0.0
                if t0 <= 1e-9:
                    pose = path(0.0); loc = start[l]
                elif t1 >= T - 1e-9:
                    pose = path(T); loc = end[l]
                else:
                    pose = path(0.5 * (t0 + t1)); loc = base[l]
                    if lead:
                        side, yaw = lead(l, 0.5 * (t0 + t1))
                w = to_world(pose, loc + V(side, 0, 0))
                sg += [V(w.x, w.y, base[l].z), pose[2] + yaw]
            self.seg[l] = segs

    def contacts(self):
        out = {}
        for l in LEGS:
            out[f"leg.{l}"] = [[round(max(sg[1], 0.0), 4), round(min(sg[2], self.T), 4)]
                               for sg in self.seg[l] if sg[0] == "stance" and sg[1] < self.T - 1e-6]
        return out

    def plant_of(self, l, t, after):
        """The plant before (after=False) or after (True) time t, or None."""
        best = None
        for sg in self.seg[l]:
            if sg[0] != "stance":
                continue
            if after and sg[1] >= t - 1e-9:
                return sg
            if not after and sg[2] <= t + 1e-9:
                best = sg
        return best

    def go_round(self, l, a, b, A, Bp):
        """How far sideways a hind foot swings out at mid-stride to pass the standing one, not go through it. A curve
        starts and ends on the straight walk's prints, so on one side of it the hind prints fall on one line."""
        t = 0.5 * (a + b)
        side = 1 if l[1] == "L" else -1
        for sg in self.seg["BR" if side > 0 else "BL"]:
            if sg[0] == "stance" and sg[1] <= t <= sg[2]:
                gap = side * (0.5 * (A.x + Bp.x) - to_local(self.path(t), sg[3]).x)
                return side * max(0.0, HIND_GAP - gap)
        return 0.0

    def feet(self, s, t):
        pose = self.path(t)
        out = {}
        for l in LEGS:
            for sg in self.seg[l]:
                if sg[1] - 1e-9 <= t <= sg[2] + 1e-9:
                    break
            if sg[0] == "stance":
                w = sg[3]
                loc = to_local(pose, w)
                yaw_rel = sg[4] - pose[2]
                hw = HEEL_T
                if self.from_rest or sg[1] > 1e-9:
                    # a short first stance rolls quicker, from flat; in a turn the paw stays flat as long as in the walk
                    hw = min(HEEL_T, (0.6 if self.walking or sg[1] <= 1e-9 else 0.35) * (sg[2] - max(sg[1], 0.0)))
                # a stance that ends at T exactly ends the clip on flat feet; one that runs on past T (a walk) rolls
                heel = (22 if l[0] == "B" else self.roll) * smooth((t - (sg[2] - hw)) / max(hw, 1e-3)) \
                    if abs(sg[2] - self.T) > 1e-6 else 0.0
                curl = 0.0
            else:
                a, b = sg[1], sg[2]
                k = (t - a) / (b - a)
                ka, kb = max(0.0, -a / (b - a)), min(1.0, (self.T - a) / (b - a))
                before = self.plant_of(l, a, after=False)
                after = self.plant_of(l, b, after=True)
                if a >= -1e-9 and before is not None:
                    A = to_local(self.path(a), before[3]); ya = before[4] - self.path(a)[2]
                else:
                    A = self.start[l].copy(); ya = 0.0
                if b <= self.T + 1e-9 and after is not None:
                    Bp = to_local(self.path(b), after[3]); yb = after[4] - self.path(b)[2]
                else:
                    Bp = self.end[l].copy(); yb = 0.0
                if self.walking:
                    ek, ea, eb = (reach(u, WALK["duty"]) for u in (k, ka, kb))
                else:
                    ek, ea, eb = ease(k), ease(ka), ease(kb)
                f = (ek - ea) / max(eb - ea, 1e-6)
                loc = A.lerp(Bp, f)
                yaw_rel = ya + (yb - ya) * f
                effort = 1.0
                if self.stepping and 0 <= a and b <= self.T and before is not None and after is not None:
                    # A short step is not a full stride. Ease between the two
                    # prints in world space so the paw has zero ground speed
                    # at both ends, even as the chest accelerates or brakes, or
                    # the body turns on over it.
                    loc = to_local(pose, before[3].lerp(after[3], smooth(k)))
                    yaw_rel = before[4] + (after[4] - before[4]) * smooth(k) - pose[2]
                    distance = (after[3] - before[3]).length
                    effort = min(1.0, math.sqrt(distance / WALK["sweep"]))
                elif self.walking and l[0] == "B" and a >= 0 and b <= self.T + 1e-9:
                    loc.x += self.go_round(l, a, b, A, Bp) * math.sin(math.pi * k) ** 2
                # in-progress ends are given with their own lift: take the lift from the gait's own profile
                lift = self.lift[0] if l[0] == "F" else self.lift[1]
                if a >= -1e-9 and b <= self.T + 1e-9:
                    loc.z = self.base[l].z + effort * lift * carry(k)
                else:
                    z0 = A.z if a < 0 else self.base[l].z
                    z1 = Bp.z if b > self.T else self.base[l].z
                    zl = self.base[l].z + lift * carry(k)
                    za = self.base[l].z + lift * carry(ka)
                    zb = self.base[l].z + lift * carry(kb)
                    loc.z = zl + (z0 - za) * (1 - f) + (z1 - zb) * f
                heel = (22 if l[0] == "B" else self.roll) * (1 - smooth(k / 0.5))
                curl = effort * wrist(k)
            s.foot[l] = loc
            qy = Quaternion(AX_Z, yaw_rel)
            if l[0] == "F":
                s.fdir[l] = (qy @ Quaternion(AX_X, math.radians(curl + heel)) @ REST_DIR[l]).normalized()
                s.toe[l] = 0.0
            else:
                s.fdir[l] = (qy @ Quaternion(AX_X, math.radians(heel + 0.4 * curl)) @ REST_DIR[l]).normalized()
                s.toe[l] = 0.5 * curl
        return s

    def max_reach(self, n=200):
        """The farthest a planted foot gets from its base place in the body frame (metres), per foot."""
        worst = {l: 0.0 for l in LEGS}
        for i in range(n + 1):
            t = self.T * i / n
            pose = self.path(t)
            for l in LEGS:
                for sg in self.seg[l]:
                    if sg[0] == "stance" and sg[1] <= t <= sg[2]:
                        d = to_local(pose, sg[3]) - self.base[l]
                        worst[l] = max(worst[l], math.hypot(d.x, d.y))
        return worst


def walk_swings(u_of_t, T, t_from=-9.0, t_to=99.0, drop_open_start=False, pad=2.0):
    """The walk's swings for each foot, at walk phase u_of_t(t) = t / walk T + c (linear), between t_from and t_to
    (by lift-off time). drop_open_start: no swing that is in the air at t = 0 (the clip starts from four feet down)."""
    Tw, duty = WALK["T"], WALK["duty"]
    c = u_of_t(0.0)
    out = {}
    for l in LEGS:
        lst = []
        for n in range(-4, 8):
            # lift-off at phase (u0 + off) % 1 == duty  ->  u0 = n + duty - off
            ua = n + duty - WALK_OFFS[l]
            ta = (ua - c) * Tw
            tb = ta + (1 - duty) * Tw
            if tb <= 0 or ta >= T + Tw:
                continue
            if ta < t_from or ta > t_to:
                continue
            if drop_open_start and ta < 0:
                continue
            lst.append((ta, tb))
        out[l] = lst
    return out


def walk_feet_local(t_phase):
    g = walk_local(t_phase)
    return {l: g.foot[l].copy() for l in LEGS}


def body_mix(a, b, w):
    """a and b blended by w, feet left to the stepper."""
    return mix(a, b, max(0.0, min(1.0, w)))


def integrate(vfun, T, n=600):
    """Distance travelled under speed vfun(t) from 0 to t, as a table lookup."""
    xs = [0.0]
    dt = T / n
    for i in range(n):
        t = (i + 0.5) * dt
        xs.append(xs[-1] + vfun(t) * dt)

    def d(t):
        f = max(0.0, min(n, t / dt))
        i = int(f)
        if i >= n:
            return xs[n]
        return xs[i] + (xs[i + 1] - xs[i]) * (f - i)
    return d


ROOT_CLIPS = {}
IDLE0 = idle(0.0)


def root_clip(name, steps, body):
    """A root-motion clip: body(t) gives the state (feet are set by the stepper), steps the path and the feet."""
    def fn(t):
        s = steps.feet(body(t), t)
        return s, steps.path(t)
    reach = steps.max_reach()
    print("STEPS", name, "max planted-foot reach from its place (m):", {l: round(v, 3) for l, v in reach.items()})
    clip(name, steps.T, fn, extras_more={"rootMotion": True, "contacts": steps.contacts()})
    ROOT_CLIPS[name] = steps


# --- walk.start: from idle into the walk at its speed, ending at walk phase 0
def make_walk_start():
    Tw, v = WALK["T"], 1.1
    # One accelerating stride leaves room for the stopping steps even on a
    # short crossing. At phase zero the right forepaw would already be in
    # flight. Roll it off the resting print first, then bring the diagonal
    # hind paw through. The other two feet use the normal lift-off beats.
    T = Tw
    ramp = 0.90
    vf = lambda t: v * smooth(t / ramp)
    d = integrate(vf, T)
    path = lambda t: (0.0, -d(t), 0.0)
    u_of_t = lambda t: (t - T) / Tw
    swings = walk_swings(u_of_t, T, drop_open_start=True)
    swings["FR"].insert(0, (0.09, 0.33))
    swings["BL"][0] = (0.20, 0.55)
    end = walk_feet_local(0.0)
    st = Steps(T, path, swings, WALK_BASE, {l: REST_FOOT[l].copy() for l in LEGS}, end)

    def body(t):
        w = vf(t) / v
        g = walk_local(t - T)
        s = body_mix(idle(t), g, smooth(w * 1.15))
        # Load the left shoulder before the first short right step.
        load = smooth(t / 0.14) * (1 - smooth((t - 0.14) / 0.24))
        s.s2[2] -= 1.6 * load
        s.blade[0] += 0.012 * load
        return s
    return T, st, body


# --- walk.stop: from walk phase 0 to idle, slowing over a few steps; walk.stop.half: the same from the middle of a
# stride, on the other feet (the walk's second half mirrors its first), so that a walk can end on every step
def make_walk_stop(u0=0.0):
    Tw, v = WALK["T"], 1.1
    T = 2.2
    vf = lambda t: v * (1 - smooth((t - 0.2) / 1.25))
    d = integrate(vf, T)
    path = lambda t: (0.0, -d(t), 0.0)
    u_of_t = lambda t: u0 + t / Tw
    # Land BL and FL directly on their resting prints. Another cycle
    # would pick them up to move only 7 cm and 1 cm with the body still.
    swings = walk_swings(u_of_t, T, t_to=1.0)
    start = walk_feet_local(u0 * Tw)
    st = Steps(T, path, swings, WALK_BASE, start, {l: REST_FOOT[l].copy() for l in LEGS}, from_rest=False)

    def body(t):
        w = vf(t) / v
        g = walk_local(t + u0 * Tw)
        b = body_mix(REST, g, smooth(w * 1.1 + 0.05 * (t < 0.6)))
        return mix(b, IDLE0, smooth((t - (T - 0.4)) / 0.4))     # settle into idle's first frame
    return T, st, body


# --- walk.L / walk.R: one walk cycle that curves 30 degrees
def make_walk_curve(sign):
    Tw, v = WALK["T"], 1.1
    T = Tw
    th = math.radians(30) * sign

    def path(t):
        a = th * t / T
        if abs(th) < 1e-9:
            return (0.0, -v * t, 0.0)
        R = v * T / abs(th)                      # turning radius
        # heading starts along -y; turning left (+) curves toward +x
        x = sign * R * (1 - math.cos(a))
        y = -R * math.sin(abs(a))
        return (x, y, a)
    u_of_t = lambda t: t / Tw
    swings = walk_swings(u_of_t, T)
    st = Steps(T, path, swings, WALK_BASE, walk_feet_local(0.0), walk_feet_local(0.0), from_rest=False)

    def body(t):
        g = walk_local(t)
        bend = math.sin(math.pi * t / T)           # 0 at both ends: it joins the straight walk
        g.s1[1] += sign * 4 * bend
        g.s2[1] += sign * 5 * bend
        g.neck[1] += sign * 8 * bend
        g.head[1] += sign * 5 * bend
        for i in range(6):
            g.tside[i] -= sign * 4 * bend
        return g
    return T, st, body


# --- turn on the spot: the body yaws about a point between the fore and hind feet; each foot steps n times
def make_turn(sign, deg, n, T, curve=1.0, pivot=0.20, roll=20.0, sw=0.36, wide=0.045, shy=(0.0, 0.0)):
    th = math.radians(deg) * sign
    piv = V(0, pivot, 0)
    ramp = 0.75          # the body gets under way during the first round of steps and comes to rest in the last
    gone = integrate(lambda t: smooth(t / ramp) * smooth((T - t) / ramp), T)
    ang = lambda t: th * gone(t) / gone(T)

    def path(t):
        a = ang(t)
        c, sn = math.cos(a), math.sin(a)
        p = V(-piv.x, -piv.y, 0)
        return (piv.x + c * p.x - sn * p.y, piv.y + sn * p.x + c * p.y, a)
    # The fore feet go round towards the turn and the hind feet away from it. In each pair the foot on the leading
    # side opens first and the other one closes up to it, so no foot has to pass through its neighbour. An even beat
    # of fore and hind keeps at least one foot of each pair on the ground.
    order = ("FL", "BR", "FR", "BL") if sign > 0 else ("FR", "BL", "FL", "BR")
    c0, c1 = 0.12 + sw / 2, T - 0.12 - sw / 2
    swings = {l: [] for l in LEGS}
    for i in range(n * 4):
        tc = c0 + (c1 - c0) * i / (n * 4 - 1)
        swings[order[i % 4]].append((tc - sw / 2, tc + sw / 2))
    rest = {l: REST_FOOT[l].copy() for l in LEGS}
    # between the first and the last prints the feet stand a little wider, as a cat braces when it swings round
    base = {l: REST_FOOT[l] + V(wide if l[1] == "L" else -wide, 0, 0) for l in LEGS}
    # the foot that closes up (the third fore, the fourth hind) lands shy of its neighbour, not in it: the body has
    # turned on since that one landed
    for l, w in zip(order[2:], shy):
        base[l].x += w if l[1] == "L" else -w
    bend = lambda t: curve * math.sin(math.pi * max(0.0, min(1.0, t / T)))     # the body curves into the turn and out again

    def lead(l, t):
        # The curve carries the chest up to 0.25 m towards the turn: the fore paws step under it, not under the root,
        # so the fore legs stay upright.
        return (sign * 0.19 * bend(t), sign * math.radians(12) * bend(t)) if l[0] == "F" else (0.0, 0.0)
    st = Steps(T, path, swings, base, rest, rest, roll=roll, lead=lead)

    def body(t):
        c = bend(t)
        look = bend(1.25 * t)          # the head leads
        s = breathe(REST.copy(), t, 0.5)
        s.hy = sign * 4.2 * c
        s.s1[1] = sign * 6.8 * c
        s.s2[1] = sign * 8.5 * c
        s.neck[1] = sign * 16 * look
        s.head[1] = sign * 12 * look
        s.hr = -sign * 2.5 * c
        s.hip = V(0, 0, -0.01 * c)
        s = tail_hang(s, t, sway=3)
        for i in range(6):
            s.tside[i] -= sign * 10 * c
        return mix(s, IDLE0, smooth((t - (T - 0.4)) / 0.4))     # settle into idle's first frame
    return T, st, body


for name, maker in (("walk.start", make_walk_start), ("walk.stop", make_walk_stop),
                    ("walk.stop.half", lambda: make_walk_stop(0.5)),
                    ("walk.L", lambda: make_walk_curve(1)), ("walk.R", lambda: make_walk_curve(-1)),
                    # 30 to 36 degrees a round, 22 in the short turn, which bends the body less
                    ("turn.L45", lambda: make_turn(1, 45, 2, 2.0, curve=0.7)),
                    ("turn.R45", lambda: make_turn(-1, 45, 2, 2.0, curve=0.7)),
                    ("turn.L90", lambda: make_turn(1, 90, 3, 2.9, shy=(0.07, 0.0))),
                    ("turn.R90", lambda: make_turn(-1, 90, 3, 2.9, shy=(0.07, 0.0))),
                    ("turn.L135", lambda: make_turn(1, 135, 4, 3.9, shy=(0.08, 0.012))),
                    ("turn.R135", lambda: make_turn(-1, 135, 4, 3.9, shy=(0.08, 0.012))),
                    ("turn.L180", lambda: make_turn(1, 180, 5, 4.9, shy=(0.085, 0.012))),
                    ("turn.R180", lambda: make_turn(-1, 180, 5, 4.9, shy=(0.085, 0.012)))):
    T, st, body = maker()
    root_clip(name, st, body)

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
