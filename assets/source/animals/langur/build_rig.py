"""Step 3 of the langur: armature from spec.py, skin weights, the contract's parts, brow hairs. Writes work/rig.blend.

Deform joints: root, spine.0-2, neck, head, jaw, ear.L/R, tail.0-9, four bones a limb (35).
Control bones (not exported): ik.<leg> targets and pole.<leg> elbow/knee targets, all under root.
The weights are computed once on the whole mesh, before it is split into parts, so a vertex on a part border has
the same weights in both parts (no cracks).
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
sc = bpy.context.scene
low = bpy.data.objects["langur_low"]
TAILS = [f"tail.{i}" for i in range(spec.TAIL_N)]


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
arm = bpy.data.armatures.new("langur")
rig = bpy.data.objects.new("langur", arm)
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
for s in ("L", "R"):
    for f in ("F", "B"):
        leg = f"leg.{f}{s}"
        end = eb[f"{leg}.2"] if f == "F" else eb[f"{leg}.1"]      # the IK chain ends at the wrist / ankle
        ik = eb.new(f"ik.{f}{s}"); ik.head = end.tail.copy(); ik.tail = end.tail + Vector((0, 0, 0.06)); ik.parent = eb["root"]; ik.use_deform = False
        if f == "F":       # a primate's elbow points back
            knee = eb[f"{leg}.1"].tail; off = Vector((0, 0.40, 0))
        else:              # and its knee forward
            knee = eb[f"{leg}.0"].tail; off = Vector((0, -0.40, 0))
        pole = eb.new(f"pole.{f}{s}"); pole.head = knee + off; pole.tail = pole.head + Vector((0, 0, 0.05))
        pole.parent = eb["root"]; pole.use_deform = False      # each pose places its poles (anim.py)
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
# Bone heat runs on a welded copy (the mouth cut leaves doubled vertices), with the rig and the copy scaled up ten
# times (the solver fails on a body this small), and the weights come back to the real mesh by position.
arm.bones["root"].use_deform = False
weld = low.copy(); weld.data = low.data.copy(); weld.name = "weld"; sc.collection.objects.link(weld)
bmw = bmesh.new(); bmw.from_mesh(weld.data)
bmesh.ops.remove_doubles(bmw, verts=bmw.verts, dist=1e-5)
bmw.to_mesh(weld.data); bmw.free()
rig.scale = weld.scale = (10, 10, 10)
bpy.context.view_layer.update()
activate(rig, select=[weld])
bpy.ops.object.parent_set(type='ARMATURE_AUTO')
rig.scale = (1, 1, 1)
arm.bones["root"].use_deform = True
from mathutils.kdtree import KDTree
wco = [v.co.copy() for v in weld.data.vertices]
kd = KDTree(len(wco))
for i, c in enumerate(wco):
    kd.insert(c, i)
kd.balance()
for g in weld.vertex_groups:
    low.vertex_groups.new(name=g.name)
wv = weld.data.vertices
for v in low.data.vertices:
    _, j, _ = kd.find(v.co)
    for g in wv[j].groups:
        low.vertex_groups[weld.vertex_groups[g.group].name].add([v.index], g.weight, 'REPLACE')
bpy.data.objects.remove(weld)
me = low.data
nv = len(me.vertices)
co = np.array([v.co[:] for v in me.vertices])
deform = [b.name for b in arm.bones if b.use_deform]
for n in deform:
    if n not in low.vertex_groups:
        low.vertex_groups.new(name=n)
Wt = np.zeros((nv, len(low.vertex_groups)))
for v in me.vertices:
    for g in v.groups:
        Wt[v.index, g.group] = g.weight
names = [g.name for g in low.vertex_groups]
col = {n: i for i, n in enumerate(names)}


def seg_d(p, n):
    h, t = np.array(spec.BONES[n][0]), np.array(spec.BONES[n][1]); d = t - h
    k = np.clip((p - h) @ d / (d @ d), 0, 1)
    return np.linalg.norm(p - (h + np.outer(k, d)), axis=1)


print("WEIGHTS unweighted verts after heat:", int((Wt.sum(1) < 1e-6).sum()))
fpart = np.array([d.value for d in me.attributes["part"].data])
jaw_attr = np.array([d.value for d in me.attributes["jaw"].data])
cap_attr = np.array([d.value for d in me.attributes["cap"].data])
vpart = [set() for _ in range(nv)]
jaw_v = np.zeros(nv, bool); cap_head_v = np.zeros(nv, bool)
for p in me.polygons:
    for v in p.vertices:
        vpart[v].add(spec.PARTS[fpart[p.index]])
    if jaw_attr[p.index]:
        jaw_v[list(p.vertices)] = True
    if cap_attr[p.index] == 2:
        cap_head_v[list(p.vertices)] = True
# the jaw: its own piece follows the jaw only; nothing else follows the jaw
Wt[~jaw_v, col["jaw"]] = 0
Wt[jaw_v] = 0; Wt[jaw_v, col["jaw"]] = 1
Wt[cap_head_v] = 0; Wt[cap_head_v, col["head"]] = 1
# ears: from nothing at the cut to all ear a centimetre out; the head under them follows the head
plane_x = 0.0705 * spec.HEAD_SCALE
for s, sx in (("L", 1), ("R", -1)):
    ear_v = np.array([f"ear.{s}" in vp for vp in vpart])
    w = np.clip((co[:, 0] * sx - plane_x) / 0.012, 0, 1) * ear_v
    Wt[:, col[f"ear.{s}"]] = 0
    Wt[ear_v] = 0
    Wt[ear_v, col["head"]] = 1 - w[ear_v]
    Wt[ear_v, col[f"ear.{s}"]] = w[ear_v]
# the skull is rigid: head-part vertices follow the head, blending into the neck only near the cut
hc, hn = np.array((0, -0.40, 0.49)), np.array((0, 0.6, -0.8))
Hd = (co - hc) @ hn
th = np.clip(-Hd / 0.03, 0, 1)
th = np.where(co[:, 1] < spec.HINGE_Y + 0.01, 1.0, th)      # round the mouth: all head, so the lips stay shut
head_v = np.array([("head" in vp) and not (vp & {"jaw"}) for vp in vpart]) & ~cap_head_v
Wt[head_v] = 0
Wt[head_v, col["head"]] = th[head_v]
Wt[head_v, col["neck"]] = 1 - th[head_v]
# left stays left
for i, n in enumerate(names):
    if n.endswith(".L") or ".FL" in n or ".BL" in n:
        Wt[co[:, 0] < -0.015, i] = 0
    if n.endswith(".R") or ".FR" in n or ".BR" in n:
        Wt[co[:, 0] > 0.015, i] = 0
Wt[:, col["root"]] = 0
# each vertex may follow only the bones of the parts it belongs to
ALLOW = {
    "head": {"neck", "head"}, "jaw": {"jaw"}, "ear.L": {"head", "ear.L"}, "ear.R": {"head", "ear.R"},
    "body": {"spine.0", "spine.1", "spine.2", "neck", "head", "tail.0",
             "leg.FL.0", "leg.FR.0", "leg.FL.1", "leg.FR.1", "leg.BL.0", "leg.BR.0"},
    "tail": {"spine.0"} | set(TAILS),
}
for s_ in ("L", "R"):
    ALLOW[f"leg.F{s_}"] = {"spine.1", "spine.2"} | {f"leg.F{s_}.{i}" for i in range(4)}
    ALLOW[f"leg.B{s_}"] = {"spine.0", "spine.1"} | {f"leg.B{s_}.{i}" for i in range(4)}
allowed = np.zeros_like(Wt, bool)
for v in range(nv):
    for pn in vpart[v]:
        allowed[v, [col[b] for b in ALLOW[pn] if b in col]] = True
before = Wt.sum(1)
Wt = np.where(allowed, Wt, 0)
# where most of the weight went to bones the part may not follow (the heat solver reaching across a gap, e.g. from
# the knee to the elbow), the nearest allowed bone takes over
lost = np.where((Wt.sum(1) < 0.5 * before) & ~jaw_v)[0]
print("WEIGHTS mostly lost to other parts, refilled from the nearest allowed bone:", len(lost))
for i in lost:
    cand = [j for j in np.where(allowed[i])[0] if names[j] != "root"]
    d = [seg_d(co[i:i + 1], names[j])[0] for j in cand]
    Wt[i, cand[int(np.argmin(d))]] += before[i]
# the chest and belly between the limbs follow the spine, not the arms or thighs (the heat solver gave the
# underside of the chest to the upper arms): limb weights on the body fade out towards the midline
body_v = np.array(["body" in vp for vp in vpart])
fade = np.clip((np.abs(co[:, 0]) - 0.035) / 0.03, 0, 1)
limb_cols = [col[n] for n in names if n.startswith("leg.")]
for j in limb_cols:
    Wt[body_v, j] *= fade[body_v]
# and the reverse: down a limb, the spine lets go (else the inner thigh stays behind as a web when the knee comes up)
for s_, sx_ in (("L", 1), ("R", -1)):
    for limb, b0 in ((f"leg.B{s_}", f"leg.B{s_}.0"), (f"leg.F{s_}", f"leg.F{s_}.1")):
        lv = np.array([vp == {limb} for vp in vpart])
        h, t = np.array(spec.BONES[b0][0]), np.array(spec.BONES[b0][1]); d = t - h
        tt = np.clip((co - h) @ d / (d @ d), 0, 1)
        keep = np.clip(1 - tt / 0.3, 0, 1)
        for sp in ("spine.0", "spine.1", "spine.2", "neck", "tail.0"):
            if sp in col:
                moved = Wt[lv, col[sp]] * (1 - keep[lv])
                Wt[lv, col[sp]] -= moved
                Wt[lv, col[b0]] += moved
for i in np.where(body_v & (Wt.sum(1) < 0.2))[0]:
    sp = ["spine.0", "spine.1", "spine.2", "neck"]
    d = [seg_d(co[i:i + 1], n)[0] for n in sp]
    Wt[i, col[sp[int(np.argmin(d))]]] += 1.0
# anything left with no weight: the nearest bone its parts allow
empty = np.where(Wt.sum(1) < 1e-6)[0]
print("WEIGHTS empty, filled from the nearest allowed bone:", len(empty))
for i in empty:
    cand = np.where(allowed[i])[0]
    dd = [seg_d(co[i:i + 1], names[j])[0] for j in cand]
    Wt[i, cand[int(np.argmin(dd))]] = 1
Wt /= np.maximum(Wt.sum(1, keepdims=True), 1e-12)
# groin, armpits and throat: smooth the weights over the surface there, so the inner thigh and the inner upper arm blend
# from body to limb over a few centimetres instead of folding into a web when the limb swings far
E = np.array([e.vertices[:] for e in me.edges])
joints = [np.array(spec.BONES[f"leg.B{s_}.0"][0]) for s_ in "LR"] + [np.array(spec.BONES[f"leg.F{s_}.1"][0]) for s_ in "LR"] \
    + [np.array(spec.BONES["head"][0])]          # and the throat under the head
dj = np.min([np.linalg.norm(co - j, axis=1) for j in joints], axis=0)
zone = (dj < 0.14) & ~jaw_v & ~cap_head_v & np.array([not (vp & {"head", "tail", "ear.L", "ear.R"}) for vp in vpart])
deg = np.zeros(nv); np.add.at(deg, E[:, 0], 1); np.add.at(deg, E[:, 1], 1)
for _ in range(14):
    acc = np.zeros_like(Wt)
    np.add.at(acc, E[:, 0], Wt[E[:, 1]]); np.add.at(acc, E[:, 1], Wt[E[:, 0]])
    sm = 0.5 * Wt + 0.5 * acc / np.maximum(deg, 1)[:, None]
    Wt[zone] = np.where(allowed[zone], sm[zone], 0)
    Wt[zone] /= np.maximum(Wt[zone].sum(1, keepdims=True), 1e-12)
print("WEIGHTS smoothed at groin, armpits and throat:", int(zone.sum()), "verts")
# at most four joints a vertex
order = np.argsort(-Wt, 1)
for i in range(nv):
    Wt[i, order[i, 4:]] = 0
Wt = np.where(Wt < 0.01, 0, Wt)
Wt /= np.maximum(Wt.sum(1, keepdims=True), 1e-9)
for g in low.vertex_groups:
    g.remove(list(range(nv)))
for j, n in enumerate(names):
    g = low.vertex_groups[n]
    for i in np.where(Wt[:, j] > 1e-4)[0]:
        g.add([int(i)], float(Wt[i, j]), 'REPLACE')

# ---------------------------------------------------------------- parts
P = spec.PARTS
pidx = {p: i for i, p in enumerate(P)}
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
    used = {ob.vertex_groups[g.group].name for v in ob.data.vertices for g in v.groups if g.weight > 0}
    for gname in [g.name for g in ob.vertex_groups if g.name not in used]:
        ob.vertex_groups.remove(ob.vertex_groups[gname])
    parts[name] = ob
    print("PART", name, "tris", len(ob.data.polygons), "groups", sorted(g.name for g in ob.vertex_groups))
bpy.data.objects.remove(low)

# ---------------------------------------------------------------- brow hairs: loose edges on the head
# A langur's brow carries stiff hairs that stand forward and up over the eyes; drawn as short threads.
wv, we = [], []
for sx in (1, -1):
    for i, (x, up, out) in enumerate(((0.012, 0.55, 0.05), (0.024, 0.45, 0.25), (0.036, 0.35, 0.55))):
        root = Vector(spec.hs((x * sx, -0.528 + 0.012 * (x / 0.04) ** 2, 0.542 - 0.006 * (x / 0.04) ** 2)))
        d = Vector((sx * out, -0.75, up)).normalized()
        L = 0.030 * spec.HEAD_SCALE
        pts = [root, root + d * L * 0.5, root + d * L + Vector((0, 0, -0.004))]
        base = len(wv)
        wv += pts
        we += [(base, base + 1), (base + 1, base + 2)]
wme = bpy.data.meshes.new("head.thread"); wme.from_pydata([tuple(v) for v in wv], we, [])
wob = bpy.data.objects.new("head.thread", wme); sc.collection.objects.link(wob)
g = wob.vertex_groups.new(name="head"); g.add(list(range(len(wv))), 1.0, 'REPLACE')
for ob in list(parts.values()) + [wob]:
    ob.parent = rig
    if not [m for m in ob.modifiers if m.type == 'ARMATURE']:
        m = ob.modifiers.new("Armature", 'ARMATURE'); m.object = rig
print("THREADS", len(we), "edges")
rig["galley_parts"] = list(P)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "rig.blend"))
print("SAVED rig.blend")
