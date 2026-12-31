"""Root-motion clips (docs/ASSETS.md): on the posed rig (after IK), in the clip's own (world) space with the root's
travel and yaw included, the speed of every planted foot (want < 2 cm/s), the IK miss, and how cleanly each clip's
ends join idle / walk (the pose in the root's frame, largest bone-head difference). Also the walk's own paw speed
against the body, for its declared `speed`.

blender -b work/anim.blend --python check_root_motion.py
"""
import bpy, ast, math
from mathutils import Vector
sc = bpy.context.scene; rig = bpy.data.objects["tiger"]; P = rig.pose.bones
clips = ast.literal_eval(rig["galley_clips"])
FPS = 30
LEGS = ("FL", "FR", "BL", "BR")
END = {l: (f"leg.{l}.3" if l[0] == "F" else f"leg.{l}.2") for l in LEGS}
DEFORM = [pb for pb in P if pb.bone.use_deform and pb.name != "root"]


def play(name, f, sub=0.0):
    rig.animation_data.action = bpy.data.actions[name]
    sc.frame_set(f, subframe=sub)


def feet():
    return {l: P[END[l]].tail.copy() for l in LEGS}


def local_pose():
    """Bone heads in the root's frame (the pose the engine draws, root held at the origin)."""
    R = P["root"].matrix.inverted()
    return {pb.name: (R @ pb.head) for pb in DEFORM}


def pose_diff(a, b):
    return max((a[k] - b[k]).length for k in a)


def ik_miss():
    m = 0.0
    for l in LEGS:
        end = P[f"leg.{l}.2" if l[0] == "F" else f"leg.{l}.1"].tail
        m = max(m, (end - P[f"ik.{l}"].head).length)
    return m


# the walk: paw speed against the body over each stance (the root never moves in walk)
act = bpy.data.actions["walk"]; n = int(act.frame_end)
sp = []
for l in LEGS:
    pts = []
    for f in range(n + 1):
        play("walk", f); pts.append(feet()[l])
    for f in range(n):
        d = (pts[f + 1] - pts[f]); d.z = 0
        # stance: the paw is on the ground and moves backward (+y)
        if pts[f].z < 0.06 and pts[f + 1].z < 0.06 and d.y > 0:
            sp.append(d.length * FPS)
sp.sort()
print("WALK paw speed against the body in stance: median %.3f m/s, p10 %.3f, p90 %.3f (declared %s)" % (
    sp[len(sp) // 2], sp[len(sp) // 10], sp[9 * len(sp) // 10], clips["walk"].get("speed")))

play("idle", 0); idle0 = local_pose()
play("walk", 0); walk0 = local_pose()
n = int(bpy.data.actions["walk"].frame_end); play("walk", n // 2, n / 2 % 1); walk5 = local_pose()  # half a cycle on
for name, ex in clips.items():
    if not ex.get("rootMotion"):
        continue
    act = bpy.data.actions[name]; n = int(act.frame_end)
    track = {l: [] for l in LEGS}; miss = 0.0; roots = []
    for f in range(n + 1):
        play(name, f)
        fp = feet()
        for l in LEGS:
            track[l].append(fp[l])
        miss = max(miss, ik_miss())
        roots.append((P["root"].matrix.translation.copy(), P["root"].matrix.to_euler().z))
    worst = {}
    for l in LEGS:
        w = 0.0
        for (a, b) in ex["contacts"][f"leg.{l}"]:
            f0, f1 = int(math.ceil(a * FPS)), int(math.floor(b * FPS))
            for f in range(f0, f1):
                d = track[l][f + 1] - track[l][f]
                w = max(w, d.length * FPS)
        worst[l] = w
    play(name, 0); first = local_pose()
    play(name, n); last = local_pose()
    want_first = walk5 if name == "walk.stop.half" else walk0 if name in ("walk.stop", "walk.L", "walk.R") else idle0
    want_last = walk0 if name in ("walk.start", "walk.L", "walk.R") else idle0
    r0, r1 = roots[0], roots[-1]
    travel = (r1[0] - r0[0]); yaw = math.degrees(r1[1] - r0[1])
    print("ROOT %-10s %.2f s  planted-foot world speed max (cm/s) %s  ik-miss %.3f  root moves x %.2f y %.2f yaw %.0f deg  "
          "join start %.3f m end %.3f m" % (name, n / FPS, {l: round(100 * v, 2) for l, v in worst.items()}, miss,
                                           travel.x, travel.y, yaw, pose_diff(first, want_first), pose_diff(last, want_last)))
