"""Step 3 of the bear: armature from spec.py, heat skin weights and their clean-up, the contract's parts.
Writes work/rig.blend.

Deform joints: root, spine.0-2, neck, head, jaw, ear.L/R, tail.0-1, four bones a leg (27).
Control bones (not exported): ik.<leg> targets under root, pole.<leg> under the spine.
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
sc = bpy.context.scene
for n in ("bear_src", "bear_high"):
    if n in bpy.data.objects:
        bpy.data.objects.remove(bpy.data.objects[n])
low = bpy.data.objects["bear_low"]


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


# ---------------------------------------------------------------- armature
arm = bpy.data.armatures.new("bear")
rig = bpy.data.objects.new("bear", arm)
sc.collection.objects.link(rig)
activate(rig)
bpy.ops.object.mode_set(mode='EDIT')
eb = arm.edit_bones
for name, (h, t, parent, deform) in spec.BONES.items():
    b = eb.new(name)
    b.head, b.tail = Vector(h), Vector(t)
    b.use_deform = deform
    if parent:
        b.parent = eb[parent]
        b.use_connect = (Vector(spec.BONES[parent][1]) - Vector(h)).length < 1e-6
    d = (b.tail - b.head).normalized()
    b.align_roll((0, 0, 1) if abs(d.z) < 0.7 else (0, -1, 0))
# leg controls
for s in ("L", "R"):
    for f in ("F", "B"):
        leg = f"leg.{f}{s}"
        end = eb[f"{leg}.2"] if f == "F" else eb[f"{leg}.1"]      # the IK chain ends at the wrist / hock
        ik = eb.new(f"ik.{f}{s}"); ik.head = end.tail.copy(); ik.tail = end.tail + Vector((0, 0, 0.08)); ik.parent = eb["root"]; ik.use_deform = False
        knee = eb[f"{leg}.1"].head if f == "F" else eb[f"{leg}.0"].tail
        off = Vector((0, 0.45, 0)) if f == "F" else Vector((0, -0.45, 0))
        pole = eb.new(f"pole.{f}{s}"); pole.head = knee + off; pole.tail = pole.head + Vector((0, 0, 0.06))
        pole.parent = eb["spine.2"] if f == "F" else eb["spine.0"]; pole.use_deform = False
bpy.ops.object.mode_set(mode='POSE')
for pb in rig.pose.bones:
    pb.rotation_mode = 'QUATERNION'
for s in ("L", "R"):
    for f in ("F", "B"):
        leg = f"leg.{f}{s}"
        last = rig.pose.bones[f"{leg}.2" if f == "F" else f"{leg}.1"]
        c = last.constraints.new('IK'); c.name = "IK"
        c.target = rig; c.subtarget = f"ik.{f}{s}"; c.pole_target = rig; c.pole_subtarget = f"pole.{f}{s}"
        c.chain_count = 2; c.use_tail = True; c.use_stretch = False


def rest_error():
    bpy.context.view_layer.update()
    e = 0
    for pb in rig.pose.bones:
        if pb.name.startswith("leg."):
            e += (pb.matrix.translation - pb.bone.matrix_local.translation).length
            e += (pb.matrix.col[1].to_3d() - pb.bone.matrix_local.col[1].to_3d()).length * 0.1
    return e


# pick each chain's pole angle so the rest pose stays put
for s in ("L", "R"):
    for f in ("F", "B"):
        c = rig.pose.bones[f"leg.{f}{s}.2" if f == "F" else f"leg.{f}{s}.1"].constraints["IK"]
        best = None
        for deg in range(-180, 180, 2):
            c.pole_angle = math.radians(deg)
            err = rest_error()
            if best is None or err < best[0]:
                best = (err, deg)
        c.pole_angle = math.radians(best[1])
        print("POLE", f, s, best[1], round(best[0], 4))
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- weights
arm.bones["root"].use_deform = False
activate(rig, select=[low])
bpy.ops.object.parent_set(type='ARMATURE_AUTO')
arm.bones["root"].use_deform = True
me = low.data
nv = len(me.vertices)
co = np.array([v.co[:] for v in me.vertices])
deform = [b.name for b in arm.bones if b.use_deform]
for n in deform:
    if n not in low.vertex_groups:
        low.vertex_groups.new(name=n)
gi = {g.name: g.index for g in low.vertex_groups}
Wt = np.zeros((nv, len(low.vertex_groups)))
for v in me.vertices:
    for g in v.groups:
        Wt[v.index, g.group] = g.weight
names = [g.name for g in low.vertex_groups]
col = {n: i for i, n in enumerate(names)}

jaw_attr = np.array([d.value for d in me.attributes["jaw"].data])
cap_attr = np.array([d.value for d in me.attributes["cap"].data])
jaw_v = np.zeros(nv, bool); cap_head_v = np.zeros(nv, bool)
for p in me.polygons:
    if jaw_attr[p.index]:
        jaw_v[list(p.vertices)] = True
    if cap_attr[p.index] == 2:
        cap_head_v[list(p.vertices)] = True
unweighted = Wt.sum(1) < 1e-6
print("WEIGHTS unweighted verts after heat:", int(unweighted.sum()))
# vertices the heat solver missed: nearest bone
if unweighted.any():
    for i in np.where(unweighted)[0]:
        best = None
        for n in deform:
            h, t = Vector(spec.BONES[n][0]), Vector(spec.BONES[n][1])
            p = Vector(co[i]); d = t - h; k = max(0, min(1, (p - h).dot(d) / d.length_squared))
            dist = (p - (h + d * k)).length
            if n != "root" and (best is None or dist < best[0]):
                best = (dist, n)
        Wt[i, col[best[1]]] = 1
# the jaw: its own piece follows the jaw only; nothing else follows the jaw
Wt[~jaw_v, col["jaw"]] = 0
Wt[jaw_v] = 0; Wt[jaw_v, col["jaw"]] = 1
Wt[cap_head_v] = 0; Wt[cap_head_v, col["head"]] = 1
# ears: the ear part follows its ear bone, blending into the head over the first 2.5 cm above the cut
fpart_e = np.array([d.value for d in me.attributes["part"].data])
for s_, sx in (("L", 1), ("R", -1)):
    (x0, y0, z0), (nx, ny, nz) = spec.EAR_PL
    c0 = np.array((sx * x0, y0, z0)); n0 = np.array((sx * nx, ny, nz)); n0 = n0 / np.linalg.norm(n0)
    ear_v = np.zeros(nv, bool)
    for p_ in me.polygons:
        if spec.PARTS[fpart_e[p_.index]] == f"ear.{s_}":
            ear_v[list(p_.vertices)] = True
    w = np.clip(((co - c0) @ n0) / 0.025, 0, 1)
    Wt[ear_v] *= (1 - w[ear_v])[:, None]          # at the base the ear keeps the head/neck blend around it
    Wt[ear_v, col[f"ear.{s_}"]] += w[ear_v]
    Wt[~ear_v, col[f"ear.{s_}"]] = 0
# left stays left
for i, n in enumerate(names):
    if n.endswith(".L") or ".FL" in n or ".BL" in n:
        Wt[co[:, 0] < -0.02, i] = 0
    if n.endswith(".R") or ".FR" in n or ".BR" in n:
        Wt[co[:, 0] > 0.02, i] = 0
Wt[:, col["root"]] = 0
# the head and neck bones move only the head end of the body, not the chest and the tops of the fore legs
def _taper(y, a, b):
    t = np.clip((y - a) / (b - a), 0, 1)
    return 1 - t * t * (3 - 2 * t)


Wt[:, col["head"]] *= _taper(co[:, 1], -0.50, -0.36)
Wt[:, col["neck"]] *= _taper(co[:, 1], -0.30, -0.16)
# the groin and belly between the hind legs follow the hips more than the thighs
mid = (np.abs(co[:, 0]) < 0.07) & (co[:, 1] > 0.40) & (co[:, 2] > 0.30)
for s_ in ("L", "R"):
    j = col[f"leg.B{s_}.0"]
    k = np.clip((np.abs(co[:, 0]) - 0.02) / 0.05, 0, 1) * 0.7
    take = np.where(mid, Wt[:, j] * (1 - k), 0)
    Wt[:, j] -= take; Wt[:, col["spine.0"]] += take
# each vertex may follow only the bones of the parts it belongs to
ALLOW = {
    "head": {"neck", "head", "ear.L", "ear.R"}, "jaw": {"jaw"}, "ear.L": {"head", "ear.L"}, "ear.R": {"head", "ear.R"},
    "body": {"spine.0", "spine.1", "spine.2", "neck", "head", "tail.0"} | {f"leg.{l}.{i}" for l in ("FL", "FR") for i in (0, 1, 2)}
            | {f"leg.{l}.{i}" for l in ("BL", "BR") for i in (0, 1)},
    "tail": {"spine.0"} | {f"tail.{i}" for i in range(2)},
}
for s_ in ("L", "R"):
    ALLOW[f"leg.F{s_}"] = {"spine.1", "spine.2", "neck"} | {f"leg.F{s_}.{i}" for i in range(4)}
    ALLOW[f"leg.B{s_}"] = {"spine.0", "spine.1", "tail.0"} | {f"leg.B{s_}.{i}" for i in range(4)}
fpart0 = np.array([d.value for d in me.attributes["part"].data])
allowed = np.zeros_like(Wt, bool)
for p_ in me.polygons:
    ok = [col[b] for b in ALLOW[spec.PARTS[fpart0[p_.index]]] if b in col]
    for v in p_.vertices:
        allowed[v, ok] = True
before = Wt.sum(1)
Wt = np.where(allowed, Wt, 0)
lost = (Wt.sum(1) < 1e-6) & (before > 0)
print("WEIGHTS verts left with no allowed bone:", int(lost.sum()))
for i in np.where(lost)[0]:
    # give it the first allowed bone of its part that is nearest
    cand = np.where(allowed[i])[0]
    best = min(cand, key=lambda j: min((Vector(co[i]) - Vector(spec.BONES[names[j]][0])).length, (Vector(co[i]) - Vector(spec.BONES[names[j]][1])).length))
    Wt[i, best] = 1
# anything left with no weight at all: the nearest bone its parts allow
for i in np.where(Wt.sum(1) < 1e-6)[0]:
    cand = np.where(allowed[i])[0]
    def dseg(j):
        h, t = Vector(spec.BONES[names[j]][0]), Vector(spec.BONES[names[j]][1]); p = Vector(co[i]); d = t - h
        k = max(0, min(1, (p - h).dot(d) / d.length_squared)); return (p - h - d * k).length
    Wt[i, min(cand, key=dseg)] = 1
print("WEIGHTS empty after clean-up:", int((Wt.sum(1) < 1e-6).sum()))
# smooth the weights where the limbs meet the body, so the skin there stretches over a hand's width instead of
# one edge (the heat solver gives the belly skin next to the elbow and knee almost all upper-arm / shin weight)
Ev = np.array([e.vertices[:] for e in me.edges])
keepv = jaw_v | cap_head_v
for p_ in me.polygons:
    if spec.PARTS[fpart0[p_.index]] in ("ear.L", "ear.R", "jaw"):
        keepv[list(p_.vertices)] = True
deg = np.zeros(nv); np.add.at(deg, Ev[:, 0], 1); np.add.at(deg, Ev[:, 1], 1)
for _ in range(6):
    acc = np.zeros_like(Wt)
    np.add.at(acc, Ev[:, 0], Wt[Ev[:, 1]]); np.add.at(acc, Ev[:, 1], Wt[Ev[:, 0]])
    sm = 0.5 * Wt + 0.5 * acc / np.maximum(deg, 1)[:, None]
    Wt = np.where(keepv[:, None], Wt, sm)
Wt = np.where(allowed, Wt, 0)
for i, n in enumerate(names):
    if n.endswith(".L") or ".FL" in n or ".BL" in n:
        Wt[co[:, 0] < -0.02, i] = 0
    if n.endswith(".R") or ".FR" in n or ".BR" in n:
        Wt[co[:, 0] > 0.02, i] = 0
Wt[~jaw_v, col["jaw"]] = 0
# ...but a limb's lower bones reach into the body only a little way from that limb's border
from mathutils.kdtree import KDTree
for leg in ("FL", "FR", "BL", "BR"):
    lv = np.zeros(nv, bool)
    for p_ in me.polygons:
        if spec.PARTS[fpart0[p_.index]] == f"leg.{leg}":
            lv[list(p_.vertices)] = True
    kd = KDTree(int(lv.sum()))
    for k, i in enumerate(np.where(lv)[0]):
        kd.insert(co[i], k)
    kd.balance()
    d = np.array([kd.find(co[i])[2] for i in range(nv)])
    fall = np.clip(1 - d / 0.10, 0, 1)
    for i_ in (1, 2, 3):
        Wt[:, col[f"leg.{leg}.{i_}"]] *= fall
print("WEIGHTS smoothed; empty:", int((Wt.sum(1) < 1e-6).sum()))
# at most four joints a vertex
order = np.argsort(-Wt, 1)
for i in range(nv):
    Wt[i, order[i, 4:]] = 0
Wt /= np.maximum(Wt.sum(1, keepdims=True), 1e-9)
for g in low.vertex_groups:
    g.remove(list(range(nv)))
for j, n in enumerate(names):
    g = low.vertex_groups[n]
    for i in np.where(Wt[:, j] > 1e-4)[0]:
        g.add([int(i)], float(Wt[i, j]), 'REPLACE')
dom = np.array(names)[Wt.argmax(1)]

# ---------------------------------------------------------------- parts
def part_of(bone):
    if bone in ("jaw",):
        return "jaw"
    if bone in ("head",):
        return "head"
    if bone.startswith("ear."):
        return bone
    if bone.startswith("tail."):
        return "tail"
    if bone.startswith("leg.") and not bone.endswith(".0") or bone.startswith("leg.B"):
        return bone[:6]
    return "body"


P = spec.PARTS
pidx = {p: i for i, p in enumerate(P)}
fpart = np.array([d.value for d in me.attributes["part"].data])
parts = {}
for name in P:
    ob = low.copy(); ob.data = low.data.copy(); ob.name = ob.data.name = name
    sc.collection.objects.link(ob)
    bm = bmesh.new(); bm.from_mesh(ob.data); bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if fpart[f.index] != pidx[name]], context='FACES')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bm.to_mesh(ob.data); bm.free()
    ob.data.validate(clean_customdata=False)
    for a in ("jaw", "cap", "part"):
        if a in ob.data.attributes:
            ob.data.attributes.remove(ob.data.attributes[a])
    # keep only the groups this part uses
    used = {ob.vertex_groups[g.group].name for v in ob.data.vertices for g in v.groups if g.weight > 0}
    for gname in [g.name for g in ob.vertex_groups if g.name not in used]:
        ob.vertex_groups.remove(ob.vertex_groups[gname])
    parts[name] = ob
    print("PART", name, "tris", len(ob.data.polygons), "groups", [g.name for g in ob.vertex_groups][:8])
bpy.data.objects.remove(low)

for ob in parts.values():
    ob.parent = rig
    if not [m for m in ob.modifiers if m.type == 'ARMATURE']:
        m = ob.modifiers.new("Armature", 'ARMATURE'); m.object = rig
rig["galley_parts"] = list(P)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "rig.blend"))
print("SAVED rig.blend")
