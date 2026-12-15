"""Per clip: how far each leg's IK misses its target, the lowest toe while perched, the lowest point of the body
parts (the perch line is z 0), and the worst edge stretch (posed minus rest), in real-size millimetres. Run on work/anim.blend:
blender -b work/anim.blend --python check_clips.py"""
import bpy, ast, os, sys, numpy as np
sys.path.insert(0, os.path.dirname(os.path.dirname(bpy.data.filepath)))
import spec
K = spec.EXPORT_SCALE          # report in real-size metres, as exported
sc = bpy.context.scene; rig = bpy.data.objects["flycatcher"]
clips = ast.literal_eval(rig["galley_clips"])
meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent is rig and not o.name.endswith(".thread")]
rest = {}
for o in meshes:
    co = np.array([v.co[:] for v in o.data.vertices]); e = np.array([ed.vertices[:] for ed in o.data.edges])
    rest[o.name] = (e, np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) + 1e-6)
for n in clips:
    act = bpy.data.actions[n]; rig.animation_data.action = act
    if act.slots:
        rig.animation_data.action_slot = act.slots[0]
    miss = 0; low = 9; st = 0; worst = ""; lowbody = 9
    for f in range(int(act.frame_start), int(act.frame_end) + 1, 2):
        sc.frame_set(f)
        for l in ("L", "R"):
            end = rig.pose.bones[f"leg.B{l}.1"].tail
            miss = max(miss, (end - rig.pose.bones[f"ik.B{l}"].head).length)
            low = min(low, rig.pose.bones[f"leg.B{l}.2"].tail.z)
        dg = bpy.context.evaluated_depsgraph_get()
        for o in meshes:
            ev = o.evaluated_get(dg).data; co = np.zeros(len(ev.vertices) * 3); ev.vertices.foreach_get("co", co); co = co.reshape(-1, 3)
            e, L0 = rest[o.name]; r = (np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) - L0).max()
            if not o.name.startswith("leg"):
                lowbody = min(lowbody, co[:, 2].min())
            if r > st: st, worst = r, f"{o.name}@{f}"
    print(f"CHECK {n:10s} ik-miss {miss * K * 1000:.1f}mm  lowest-toe {low * K * 1000:.1f}mm  lowest-body {lowbody * K * 1000:.1f}mm  edge-growth {st * K * 1000:.1f}mm ({worst})  (real size)")
