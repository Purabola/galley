"""Per clip: how far each IK chain misses its target, the lowest foot tip and lowest skin point, and the worst edge
stretch (posed minus rest, metres). Also: loops close (first and last frame match). Run on work/anim.blend:
blender -b work/anim.blend --python check_clips.py
"""
import bpy, ast, numpy as np
sc = bpy.context.scene; rig = bpy.data.objects["squirrel"]
clips = ast.literal_eval(rig["galley_clips"])
meshes = [o for o in sc.objects if o.type == 'MESH' and not o.name.endswith(".thread") and not o.name.startswith("prop.")]   # props are hidden outside their clips
rest = {}
for o in meshes:
    co = np.array([v.co[:] for v in o.data.vertices]); e = np.array([ed.vertices[:] for ed in o.data.edges])
    rest[o.name] = (e, np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) + 1e-6)


def skin():
    dg = bpy.context.evaluated_depsgraph_get(); out = {}
    for o in meshes:
        ev = o.evaluated_get(dg).data; co = np.zeros(len(ev.vertices) * 3); ev.vertices.foreach_get("co", co)
        out[o.name] = co.reshape(-1, 3)
    return out


for n in clips:
    act = bpy.data.actions[n]; rig.animation_data.action = act
    if act.slots:
        rig.animation_data.action_slot = act.slots[0]
    miss = 0; low = 9; lowskin = 9; st = 0; worst = ""; mleg = ""; lpart = ""
    f0, f1 = int(act.frame_start), int(act.frame_end)
    for f in list(range(f0, f1 + 1, 2)) + [f1]:
        sc.frame_set(f)
        for l in ("FL", "FR", "BL", "BR"):
            end = rig.pose.bones[f"leg.{l}.2" if l[0] == "F" else f"leg.{l}.1"].tail
            mm = (end - rig.pose.bones[f"ik.{l}"].head).length
            if mm > miss: miss, mleg = mm, f"{l}@{f}"
            low = min(low, rig.pose.bones[f"leg.{l}.3"].tail.z)
        sk = skin()
        for o in meshes:
            co = sk[o.name]
            if co[:, 2].min() < lowskin: lowskin, lpart = co[:, 2].min(), f"{o.name}@{f}"
            e, L0 = rest[o.name]; gr = np.linalg.norm(co[e[:, 0]] - co[e[:, 1]], axis=1) - L0; j = int(gr.argmax()); r = gr[j]
            if r > st:
                v0 = o.data.vertices[int(e[j, 0])].co
                st, worst = r, f"{o.name}@{f} at ({v0.x:.3f},{v0.y:.3f},{v0.z:.3f})"
    sc.frame_set(f0); a = skin(); sc.frame_set(f1); b = skin()
    gap = max(np.abs(a[k] - b[k]).max() for k in a)
    print(f"CHECK {n:10s} ik-miss {miss*1000:5.1f}mm {mleg:8s} lowest-toe {low*1000:6.1f}mm  lowest-skin {lowskin*1000:6.1f}mm {lpart:10s} "
          f"edge-growth {st*1000:5.1f}mm ({worst})  first-last {gap*1000:5.1f}mm  {clips[n]}")
