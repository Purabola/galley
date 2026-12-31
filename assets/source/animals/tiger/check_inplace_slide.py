"""In-place clips (no root motion): how far the paws slide while planted. The point a paw rolls about is the fore toe
(the tail of leg.F?.3) and the hind ball (the head of leg.B?.3). With the sole on the ground it stands at 0.050 m
(fore) and 0.070 m (hind), and at up to 0.063 and 0.089 m under a folded leg, which rests on the pad behind it. It
counts as planted below CONTACT, just above that, with a vertical speed under 0.15 m/s; a slide sample is its
horizontal speed between two planted frames, in a gait against the ground, which runs back at the clip's speed.
Also: the lowest any of these points goes.

blender -b work/anim.blend --python check_inplace_slide.py
"""
import bpy, ast, math
sc = bpy.context.scene; rig = bpy.data.objects["tiger"]; P = rig.pose.bones
clips = ast.literal_eval(rig["galley_clips"])
FPS = 30
LEGS = ("FL", "FR", "BL", "BR")
CONTACT = {"F": 0.070, "B": 0.095}
for name, ex in clips.items():
    if ex.get("rootMotion"):
        continue
    act = bpy.data.actions[name]; rig.animation_data.action = act
    n = int(act.frame_end)
    joints = {l: [] for l in LEGS}
    for f in range(n + 1):
        sc.frame_set(f)
        for l in LEGS:
            joints[l].append((P[f"leg.{l}.3"].tail if l[0] == "F" else P[f"leg.{l}.3"].head).copy())
    samples = []; worst = {}
    low = min(p.z for l in LEGS for p in joints[l])
    for l in LEGS:
        w, back = 0.0, ex.get("speed", 0.0)
        for f in range(n):
            a, b = joints[l][f], joints[l][f + 1]
            if max(a.z, b.z) < CONTACT[l[0]] and abs(b.z - a.z) * FPS < 0.15:
                v = math.hypot(b.x - a.x, b.y - a.y - back / FPS) * FPS
                samples.append(v); w = max(w, v)
        worst[l] = round(w, 3)
    mean = sum(samples) / len(samples) if samples else 0.0
    s = sorted(samples); p90 = s[int(0.9 * (len(s) - 1))] if s else 0.0
    print("INPLACE %-10s planted samples %4d  slide mean %.3f p90 %.3f m/s  worst per foot %s  lowest paw point %.3f m" % (
        name, len(samples), mean, p90, worst, low))
