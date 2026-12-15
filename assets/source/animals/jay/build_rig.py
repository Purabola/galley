"""Step 4 of the jay: armature from spec.py, skin weights, the contract's parts. Writes work/rig.blend.

Deform joints (25): root, spine.0-1, neck, head, jaw, crest.0-1, tail.0-2, wing.L/R.0-2, leg.BL/BR.0-3.
Control bones (not exported): ik.BL/BR (foot targets under root), pole.BL/BR (behind the ankles, under spine.0).
Weights are written from geometry, part by part (no heat solve: it is unreliable at a bird's size):
- body and head: along the spine (spine.0, spine.1, neck), then into the head across the head border plane, with the
  same formula on both sides of the border so the cut stays closed;
- jaw: the jaw; crest: head at its sunken base, crest.0, crest.1 up the fin (param t);
- wings: wing.0/1/2 along the wing (param s); tail: spine.0 at the root, tail.0/1/2 along it (param t);
- legs: leg.0 above the ankle, leg.1 the tarsus, leg.2 the front toes, leg.3 the hind toe.
"""
import bpy, bmesh, math, os, sys, importlib
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
importlib.reload(spec)
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
sc = bpy.context.scene
low = bpy.data.objects["jay_low"]
me = low.data
for a in ("src",):
    if a in me.attributes:
        me.attributes.remove(me.attributes[a])
nv = len(me.vertices)
co = np.array([v.co[:] for v in me.vertices])
fpart = np.array([d.value for d in me.attributes["part"].data])
PI = {n: i for i, n in enumerate(spec.PARTS)}
# per-vertex part and param (a vertex of a lens border is shared by both sides: params agree in the first channel)
vpart = np.zeros(nv, int); vprm = np.zeros((nv, 2))
prl = me.uv_layers["param"].data
for p in me.polygons:
    for li, v in zip(p.loop_indices, p.vertices):
        vpart[v] = fpart[p.index]; vprm[v] = prl[li].uv[:]


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def smooth01(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


# ---------------------------------------------------------------- bone positions: wings sit on the wing meshes
B = {k: [Vector(v[0]), Vector(v[1]), v[2]] for k, v in spec.BONES.items()}
for s, pi in (("L", PI["wing.L"]), ("R", PI["wing.R"])):
    W = co[vpart == pi]
    for i in range(3):
        for end in (0, 1):
            p = B[f"wing.{s}.{i}"][end]
            d = np.hypot(W[:, 1] - p.y, W[:, 2] - p.z)
            near = W[np.argsort(d)[:12]]
            p.x = float(near[:, 0].mean())
# chain the wing bones again (tail of one = head of the next)
for s in ("L", "R"):
    B[f"wing.{s}.1"][0] = B[f"wing.{s}.0"][1].copy()
    B[f"wing.{s}.2"][0] = B[f"wing.{s}.1"][1].copy()
    print("WING bones", s, [tuple(round(c, 4) for c in B[f"wing.{s}.{i}"][0]) for i in range(3)], tuple(round(c, 4) for c in B[f"wing.{s}.2"][1]))

# hind toes: a bone each, from the foot to the hind toe's tip (the farthest-back toe point near the ground)
for s, pi in (("L", PI["leg.BL"]), ("R", PI["leg.BR"])):
    Lg = co[vpart == pi]
    foot = B[f"leg.B{s}.2"][0]
    hind = Lg[(Lg[:, 2] < 0.012) & (Lg[:, 1] > foot.y + 0.004)]
    tip = hind[hind[:, 1].argmax()]
    B[f"leg.B{s}.3"] = [foot.copy(), Vector((foot.x, float(tip[1]), float(max(tip[2], 0.002)))), f"leg.B{s}.1"]
    print("HIND TOE", s, tuple(round(c, 4) for c in B[f"leg.B{s}.3"][1]), "verts", len(hind))

# ---------------------------------------------------------------- armature
arm = bpy.data.armatures.new("jay")
rig = bpy.data.objects.new("jay", arm)
sc.collection.objects.link(rig)
activate(rig)
bpy.ops.object.mode_set(mode='EDIT')
eb = arm.edit_bones
for name, (h, t, parent) in B.items():
    b = eb.new(name)
    b.head, b.tail = h, t
    b.use_deform = True
    if parent:
        b.parent = eb[parent]
        b.use_connect = (B[parent][1] - h).length < 1e-6
    d = (b.tail - b.head).normalized()
    b.align_roll((0, 0, 1) if abs(d.z) < 0.7 else (0, -1, 0))
for s in ("L", "R"):
    leg = f"leg.B{s}"
    end = eb[f"{leg}.1"]
    ik = eb.new(f"ik.B{s}"); ik.head = end.tail.copy(); ik.tail = end.tail + Vector((0, 0, 0.02)); ik.parent = eb["root"]; ik.use_deform = False
    ank = eb[f"{leg}.0"].tail
    pole = eb.new(f"pole.B{s}"); pole.head = ank + Vector((0, 0.06, 0)); pole.tail = pole.head + Vector((0, 0, 0.02))
    pole.parent = eb["spine.0"]; pole.use_deform = False
bpy.ops.object.mode_set(mode='POSE')
for pb in rig.pose.bones:
    pb.rotation_mode = 'QUATERNION'
for s in ("L", "R"):
    c = rig.pose.bones[f"leg.B{s}.1"].constraints.new('IK'); c.name = "IK"
    c.target = rig; c.subtarget = f"ik.B{s}"; c.pole_target = rig; c.pole_subtarget = f"pole.B{s}"
    c.chain_count = 2; c.use_tail = True; c.use_stretch = False


def rest_error():
    bpy.context.view_layer.update()
    e = 0
    for pb in rig.pose.bones:
        if pb.name.startswith("leg."):
            e += (pb.matrix.translation - pb.bone.matrix_local.translation).length
            e += (pb.matrix.col[1].to_3d() - pb.bone.matrix_local.col[1].to_3d()).length * 0.01
    return e


for s in ("L", "R"):
    c = rig.pose.bones[f"leg.B{s}.1"].constraints["IK"]
    best = None
    for deg in range(-180, 180, 1):
        c.pole_angle = math.radians(deg)
        err = rest_error()
        if best is None or err < best[0]:
            best = (err, deg)
    c.pole_angle = math.radians(best[1])
    print("POLE", s, best[1], round(best[0], 5))
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- weights
deform = [b.name for b in arm.bones if b.use_deform]
col = {n: i for i, n in enumerate(deform)}
Wt = np.zeros((nv, len(deform)))


def seg(name):
    return np.array(B[name][0][:]), np.array(B[name][1][:])


def dist_seg(P, a, b):
    d = b - a; t = np.clip(((P - a) @ d) / (d @ d), 0, 1)
    return np.linalg.norm(P - (a + np.outer(t, d)), axis=1), t


# body and head
sh = np.isin(vpart, [PI["body"], PI["head"]])
P = co[sh]
chain = ["spine.0", "spine.1", "neck"]
D = np.stack([dist_seg(P, *seg(n))[0] for n in chain], 1)
G = np.exp(-(D / 0.022) ** 2) + 1e-9
G /= G.sum(1, keepdims=True)
hc, hn = np.array(spec.HEAD_PLANE[0]), np.array(spec.HEAD_PLANE[1]); hn = hn / np.linalg.norm(hn)
Hs = (P - hc) @ hn
hw = smooth01((Hs + 0.016) / 0.022) * (P[:, 1] < 0.01)
# the undertail and rump end follow tail.0 a little; the wing roots follow nothing but the spine
tw = smooth01((P[:, 1] - 0.085) / 0.025) * 0.5
for k, n in enumerate(chain):
    Wt[sh, col[n]] = G[:, k] * (1 - hw) * (1 - tw)
Wt[sh, col["head"]] = hw * (1 - tw)
Wt[sh, col["tail.0"]] = tw
# jaw
Wt[vpart == PI["jaw"], col["jaw"]] = 1
# crest: param t up the fin
m = vpart == PI["crest"]; t = vprm[m, 0]
a = smooth01((t - 0.10) / 0.22); b = smooth01((t - 0.50) / 0.30)
Wt[m, col["head"]] = 1 - a
Wt[m, col["crest.0"]] = a * (1 - b)
Wt[m, col["crest.1"]] = a * b
# wings: param s along
for s in ("L", "R"):
    m = vpart == PI[f"wing.{s}"]; u = vprm[m, 0]
    a = smooth01((u - 0.28) / 0.16); b = smooth01((u - 0.58) / 0.16)
    Wt[m, col[f"wing.{s}.0"]] = 1 - a
    Wt[m, col[f"wing.{s}.1"]] = a * (1 - b)
    Wt[m, col[f"wing.{s}.2"]] = a * b
# tail: param t along
m = vpart == PI["tail"]; t = vprm[m, 0]
a0 = smooth01((t - 0.05) / 0.20); a1 = smooth01((t - 0.32) / 0.22); a2 = smooth01((t - 0.62) / 0.22)
Wt[m, col["spine.0"]] = 1 - a0
Wt[m, col["tail.0"]] = a0 * (1 - a1)
Wt[m, col["tail.1"]] = a1 * (1 - a2)
Wt[m, col["tail.2"]] = a2
# legs
for s in ("L", "R"):
    m = vpart == PI[f"leg.B{s}"]; P = co[m]
    foot = np.array(B[f"leg.B{s}.2"][0][:])
    up = smooth01((P[:, 2] - 0.040) / 0.012)
    low_ = smooth01((0.012 - P[:, 2]) / 0.004)
    toe = smooth01((foot[1] - 0.003 - P[:, 1]) / 0.006) * low_
    hind = smooth01((P[:, 1] - foot[1] - 0.003) / 0.006) * low_
    Wt[m, col[f"leg.B{s}.0"]] = up
    Wt[m, col[f"leg.B{s}.1"]] = (1 - up) * (1 - toe - hind)
    Wt[m, col[f"leg.B{s}.2"]] = (1 - up) * toe
    Wt[m, col[f"leg.B{s}.3"]] = (1 - up) * hind
print("WEIGHTS empty", int((Wt.sum(1) < 1e-6).sum()))
order = np.argsort(-Wt, 1)
for i in range(nv):
    Wt[i, order[i, 4:]] = 0
Wt[Wt < 1e-3] = 0
Wt /= np.maximum(Wt.sum(1, keepdims=True), 1e-9)
for n in deform:
    low.vertex_groups.new(name=n)
for j, n in enumerate(deform):
    g = low.vertex_groups[n]
    idx = np.where(Wt[:, j] > 0)[0]
    for i in idx:
        g.add([int(i)], float(Wt[i, j]), 'REPLACE')

# ---------------------------------------------------------------- parts
parts = {}
for name in spec.PARTS:
    ob = low.copy(); ob.data = low.data.copy(); ob.name = ob.data.name = name
    sc.collection.objects.link(ob)
    bm = bmesh.new(); bm.from_mesh(ob.data); bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if fpart[f.index] != PI[name]], context='FACES')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bm.to_mesh(ob.data); bm.free()
    ob.data.validate(clean_customdata=False)
    for a in ("cap", "part"):
        if a in ob.data.attributes:
            ob.data.attributes.remove(ob.data.attributes[a])
    if "param" in ob.data.uv_layers:
        ob.data.uv_layers.remove(ob.data.uv_layers["param"])
    used = {ob.vertex_groups[g.group].name for v in ob.data.vertices for g in v.groups if g.weight > 0}
    for gname in [g.name for g in ob.vertex_groups if g.name not in used]:
        ob.vertex_groups.remove(ob.vertex_groups[gname])
    ob.parent = rig
    m = ob.modifiers.new("Armature", 'ARMATURE'); m.object = rig
    parts[name] = ob
    print("PART", name, "tris", len(ob.data.polygons), "groups", sorted(g.name for g in ob.vertex_groups))
bpy.data.objects.remove(low)
rig["galley_parts"] = list(spec.PARTS)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "rig.blend"))
print("SAVED rig.blend")
