"""Per clip, on work/anim.blend: how far each leg's IK misses its target, the lowest point of the body parts (not the
legs) and of the toes, the bill tip's lowest height, the worst edge stretch (posed minus rest, metres) and the widest
wing span. Run: blender -b work/anim.blend --python check_clips.py"""
import bpy, ast, numpy as np
sc = bpy.context.scene; rig = bpy.data.objects["jay"]
clips = ast.literal_eval(rig["galley_clips"])
meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent is rig]
rest = {}
for o in meshes:
    co = np.array([v.co[:] for v in o.data.vertices]); e = np.array([ed.vertices[:] for ed in o.data.edges])
    rest[o.name] = (e, np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) + 1e-6, co)
jaw = bpy.data.objects["jaw"]; head = bpy.data.objects["head"]
tip_i = int(np.argmin(rest["head"][2][:, 1]))
for n in clips:
    act = bpy.data.actions[n]; rig.animation_data.action = act
    miss = 0; lowbody = 9; lowtoe = 9; bill = 9; st = 0; worst = ""; span = 0
    for f in range(int(act.frame_start), int(act.frame_end) + 1):
        sc.frame_set(f)
        for s in ("L", "R"):
            end = rig.pose.bones[f"leg.B{s}.1"].tail
            miss = max(miss, (end - rig.pose.bones[f"ik.B{s}"].head).length)
        dg = bpy.context.evaluated_depsgraph_get()
        for o in meshes:
            ev = o.evaluated_get(dg).data; co = np.zeros(len(ev.vertices) * 3); ev.vertices.foreach_get("co", co); co = co.reshape(-1, 3)
            e, L0, _ = rest[o.name]; r = (np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) - L0).max()
            if r > st: st, worst = r, f"{o.name}@{f}"
            if o.name.startswith("leg."):
                lowtoe = min(lowtoe, co[:, 2].min())
            else:
                lowbody = min(lowbody, co[:, 2].min())
            if o.name == "head":
                bill = min(bill, co[tip_i, 2])
            if o.name.startswith("wing."):
                span = max(span, np.abs(co[:, 0]).max())
    print(f"CHECK {n:10s} ik-miss {miss:.4f}  lowest-body {lowbody:.4f}  lowest-toe {lowtoe:.4f}  bill-tip-low {bill:.4f}  "
          f"edge-growth {st:.4f}m ({worst})  half-span {span:.3f}")
