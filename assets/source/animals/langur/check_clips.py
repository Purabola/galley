"""Per clip: how far each IK chain misses its target, the lowest hand/foot tip and the lowest body point, and the
worst edge stretch (posed minus rest, metres). Run on work/anim.blend:
blender -b work/anim.blend --python check_clips.py"""
import bpy, ast, numpy as np
sc = bpy.context.scene; rig = bpy.data.objects["langur"]
clips = ast.literal_eval(rig["galley_clips"])
meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent is rig and not o.name.endswith(".thread")]
rest = {}
for o in meshes:
    co = np.array([v.co[:] for v in o.data.vertices]); e = np.array([ed.vertices[:] for ed in o.data.edges])
    rest[o.name] = (e, np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) + 1e-6)
for n in clips:
    act = bpy.data.actions[n]; rig.animation_data.action = act
    miss = 0; low = 9; st = 0; worst = ""; blow = 9; root = 0
    for f in range(int(act.frame_start), int(act.frame_end) + 1, 2):
        sc.frame_set(f)
        root = max(root, rig.pose.bones["root"].location.length, rig.pose.bones["root"].rotation_quaternion.angle)
        for l in ("FL", "FR", "BL", "BR"):
            end = rig.pose.bones[f"leg.{l}.2" if l[0] == "F" else f"leg.{l}.1"].tail
            miss = max(miss, (end - rig.pose.bones[f"ik.{l}"].head).length)
            low = min(low, rig.pose.bones[f"leg.{l}.3"].tail.z)
        dg = bpy.context.evaluated_depsgraph_get()
        for o in meshes:
            ev = o.evaluated_get(dg).data; co = np.zeros(len(ev.vertices) * 3); ev.vertices.foreach_get("co", co); co = co.reshape(-1, 3)
            e, L0 = rest[o.name]; g = np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) - L0; r = g.max()
            if o.name in ("body", "head", "jaw"):
                blow = min(blow, co[:, 2].min())
            if r > st:
                k = int(g.argmax()); rp = o.data.vertices[int(e[k, 0])].co
                st, worst = r, f"{o.name}@{f} rest {rp.x:.2f},{rp.y:.2f},{rp.z:.2f}"
    print(f"CHECK {n:11s} root-moved {root:.3f}  ik-miss {miss:.3f}  lowest-tip {low:.3f}  lowest-body {blow:.3f}  edge-growth {st:.3f}m ({worst})")
