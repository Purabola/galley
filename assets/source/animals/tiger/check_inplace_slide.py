"""In-place clips (no root motion): how far the paws slide while planted, by the engine's own rule
(FootSlideSampler in ModelCreature.swift): each leg's deepest joint (leg.<foot>.3, its head: the front wrist,
the hind ball) counts as planted when it is within 0.03 m + 2% of the body (0.068 m for 1.9 m) of the ground and
its vertical speed is under 0.15 m/s; a slide sample is its horizontal speed between two planted frames.
Also: the lowest any paw joint goes, and the toe (IK target) travel.

blender -b work/anim.blend --python check_inplace_slide.py
"""
import bpy, ast, math
sc = bpy.context.scene; rig = bpy.data.objects["tiger"]; P = rig.pose.bones
clips = ast.literal_eval(rig["galley_clips"])
FPS = 30
LEGS = ("FL", "FR", "BL", "BR")
CONTACT = 0.03 + 0.02 * 1.9
for name, ex in clips.items():
    if ex.get("rootMotion"):
        continue
    act = bpy.data.actions[name]; rig.animation_data.action = act
    n = int(act.frame_end)
    joints = {l: [] for l in LEGS}
    for f in range(n + 1):
        sc.frame_set(f)
        for l in LEGS:
            joints[l].append(P[f"leg.{l}.3"].head.copy())
    samples = []; worst = {}
    low = min(p.z for l in LEGS for p in joints[l])
    for l in LEGS:
        w = 0.0
        for f in range(n):
            a, b = joints[l][f], joints[l][f + 1]
            if a.z < CONTACT and b.z < CONTACT and abs(b.z - a.z) * FPS < 0.15:
                v = math.hypot(b.x - a.x, b.y - a.y) * FPS
                samples.append(v); w = max(w, v)
        worst[l] = round(w, 3)
    mean = sum(samples) / len(samples) if samples else 0.0
    s = sorted(samples); p90 = s[int(0.9 * (len(s) - 1))] if s else 0.0
    print("INPLACE %-10s planted samples %4d  slide mean %.3f p90 %.3f m/s  worst per foot %s  lowest paw joint %.3f m" % (
        name, len(samples), mean, p90, worst, low))
