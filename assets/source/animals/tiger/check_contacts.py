"""Every clip's galley.contacts against the posed paws (after IK): inside each contact range, leaving out its first
and last 20% as the engine's footslide tool does, the paw point (fore toe, hind ball) must be on the ground. In an
in-place gait (walk, trot) it moves back at the clip's speed; in every other in-place clip it is still. Root-motion
clips are checked in world space by check_root_motion.py.

blender -b work/anim.blend --python check_contacts.py
"""
import bpy, ast, math, statistics
sc = bpy.context.scene; rig = bpy.data.objects["tiger"]; P = rig.pose.bones
clips = ast.literal_eval(rig["galley_clips"])
FPS = 30
END = {"FL": "leg.FL.3", "FR": "leg.FR.3", "BL": "leg.BL.2", "BR": "leg.BR.2"}
for name, ex in clips.items():
    if ex.get("rootMotion"):
        continue
    rig.animation_data.action = bpy.data.actions[name]
    speeds, high, air_low = [], 0.0, 0
    for l, b in END.items():
        rngs = ex["contacts"][f"leg.{l}"]
        for (a0, a1) in rngs:
            m = 0.2 * (a1 - a0)
            f0, f1 = math.ceil((a0 + m) * FPS), math.floor((a1 - m) * FPS)
            prev = None
            for f in range(f0, f1 + 1):
                sc.frame_set(f); p = P[b].tail.copy()
                high = max(high, p.z)
                if prev is not None:
                    speeds.append(math.hypot(p.x - prev.x, p.y - prev.y) * FPS)
                prev = p
    med = statistics.median(speeds) if speeds else 0.0
    mx = max(speeds) if speeds else 0.0
    print("CONTACTS %-10s paw in contact: highest %.3f m, speed median %.3f max %.3f m/s%s" % (
        name, high, med, mx, ("  (declared speed %s)" % ex["speed"]) if "speed" in ex else ""))
