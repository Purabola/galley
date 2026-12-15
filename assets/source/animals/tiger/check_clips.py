"""Per clip: how far each IK chain misses its target, the lowest foot, and the worst edge stretch (posed minus rest, metres)."""
import bpy, ast, numpy as np
sc = bpy.context.scene; rig = bpy.data.objects["tiger"]
clips = ast.literal_eval(rig["galley_clips"])
meshes = [o for o in sc.objects if o.type == 'MESH' and o.name != "head.thread"]
rest = {}
for o in meshes:
    co = np.array([v.co[:] for v in o.data.vertices]); e = np.array([ed.vertices[:] for ed in o.data.edges])
    rest[o.name] = (e, np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) + 1e-6)
for n in clips:
    act = bpy.data.actions[n]; rig.animation_data.action = act
    miss = 0; low = 9; st = 0; worst = ""
    for f in range(int(act.frame_start), int(act.frame_end) + 1, 3):
        sc.frame_set(f)
        for l in ("FL", "FR", "BL", "BR"):
            end = rig.pose.bones[f"leg.{l}.2" if l[0] == "F" else f"leg.{l}.1"].tail
            miss = max(miss, (end - rig.pose.bones[f"ik.{l}"].head).length)
            low = min(low, rig.pose.bones[f"leg.{l}.3"].tail.z)
        dg = bpy.context.evaluated_depsgraph_get()
        for o in meshes:
            ev = o.evaluated_get(dg).data; co = np.zeros(len(ev.vertices) * 3); ev.vertices.foreach_get("co", co); co = co.reshape(-1, 3)
            e, L0 = rest[o.name]; r = (np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) - L0).max()
            if r > st: st, worst = r, f"{o.name}@{f}"
    print(f"CHECK {n:10s} ik-miss {miss:.3f}  lowest-toe {low:.3f}  edge-growth {st:.3f}m ({worst})")
