"""Step 2 of the squirrel: armature from spec.py, skin weights, the contract's parts, the ear tufts. Writes work/rig.blend.

Deform joints: root, spine.0-2, neck, head, jaw, ear.L/R, tail.0-7, four bones a leg (33).
Control bones (not exported): ik.<leg> targets under root, pole.<leg> under the spine.
Weights: inverse distance (in units of each bone's girth) to the bones a part may follow (power 4), smoothed over the mesh, at most four a vertex.
They are set on the whole mesh before it is split into parts, so a vertex on a part border carries the same weights
in both parts (no cracks).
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
low = bpy.data.objects["squirrel_low"]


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
arm = bpy.data.armatures.new("squirrel")
rig = bpy.data.objects.new("squirrel", arm)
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
        end = eb[f"{leg}.2"] if f == "F" else eb[f"{leg}.1"]      # the IK chain ends at the wrist / heel
        ik = eb.new(f"ik.{f}{s}"); ik.head = end.tail.copy(); ik.tail = end.tail + Vector((0, 0, 0.02))
        ik.parent = eb["root"]; ik.use_deform = False
        knee = eb[f"{leg}.1"].head if f == "F" else eb[f"{leg}.0"].tail
        off = Vector((0, 0.08, 0)) if f == "F" else Vector((0, -0.08, 0))   # elbows point back, knees forward
        pole = eb.new(f"pole.{f}{s}"); pole.head = knee + off; pole.tail = pole.head + Vector((0, 0, 0.015))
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
            e += (pb.matrix.col[1].to_3d() - pb.bone.matrix_local.col[1].to_3d()).length * 0.02
    return e


for s in ("L", "R"):
    for f in ("F", "B"):
        c = rig.pose.bones[f"leg.{f}{s}.2" if f == "F" else f"leg.{f}{s}.1"].constraints["IK"]
        best = None
        for deg in range(-180, 180, 1):
            c.pole_angle = math.radians(deg)
            err = rest_error()
            if best is None or err < best[0]:
                best = (err, deg)
        c.pole_angle = math.radians(best[1])
        print("POLE", f, s, best[1], round(best[0], 5))
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- weights
me = low.data
nv = len(me.vertices)
co = np.array([v.co[:] for v in me.vertices])
names = [b.name for b in arm.bones if b.use_deform and b.name != "root"]
col = {n: i for i, n in enumerate(names)}
D = np.zeros((nv, len(names)))
for j, n in enumerate(names):
    h, t = np.array(spec.BONES[n][0]), np.array(spec.BONES[n][1])
    d = t - h; k = np.clip((co - h) @ d / (d @ d), 0, 1)
    D[:, j] = np.linalg.norm(co - (h + np.outer(k, d)), axis=1)
# distances in units of each bone's own girth, so a thick spine and a thin forearm compete fairly
GIRTH = {"spine.0": 0.040, "spine.1": 0.037, "spine.2": 0.032, "neck": 0.028, "head": 0.030, "jaw": 0.010,
         "ear.L": 0.008, "ear.R": 0.008}
for i in range(spec.NT):
    GIRTH[f"tail.{i}"] = 0.034
for s_ in ("L", "R"):
    GIRTH.update({f"leg.F{s_}.0": 0.022, f"leg.F{s_}.1": 0.013, f"leg.F{s_}.2": 0.009, f"leg.F{s_}.3": 0.006,
                  f"leg.B{s_}.0": 0.026, f"leg.B{s_}.1": 0.014, f"leg.B{s_}.2": 0.008, f"leg.B{s_}.3": 0.005})
D = D / np.array([GIRTH[n] for n in names])[None, :]
ALLOW = {
    "head": {"neck", "head"}, "jaw": {"jaw"}, "ear.L": {"head", "ear.L"}, "ear.R": {"head", "ear.R"},
    "body": {"spine.0", "spine.1", "spine.2", "neck", "tail.0", "leg.FL.0", "leg.FR.0", "leg.BL.0", "leg.BR.0",
             "leg.FL.1", "leg.FR.1", "leg.BL.1", "leg.BR.1"},
    "tail": {"spine.0"} | {f"tail.{i}" for i in range(spec.NT)},
}
for s_ in ("L", "R"):
    ALLOW[f"leg.F{s_}"] = {"spine.1", "spine.2"} | {f"leg.F{s_}.{i}" for i in range(4)}
    ALLOW[f"leg.B{s_}"] = {"spine.0", "spine.1"} | {f"leg.B{s_}.{i}" for i in range(4)}
fpart = np.array([d.value for d in me.attributes["part"].data])
fcap = np.array([d.value for d in me.attributes["cap"].data])
allowed = np.zeros((nv, len(names)), bool)
vparts = [set() for _ in range(nv)]
for p_ in me.polygons:
    pn = spec.PARTS[fpart[p_.index]]
    if fcap[p_.index]:
        pn = "jaw" if fcap[p_.index] == 1 else "head"
    for v in p_.vertices:
        vparts[v].add(pn)
        for b in ALLOW[pn]:
            allowed[v, col[b]] = True
# left stays left
for i, n in enumerate(names):
    if n.endswith(".L") or ".FL" in n or ".BL" in n:
        allowed[co[:, 0] < -0.003, i] = False
    if n.endswith(".R") or ".FR" in n or ".BR" in n:
        allowed[co[:, 0] > 0.003, i] = False
W = np.where(allowed, 1.0 / np.maximum(D, 1e-3) ** 4, 0)
W /= W.sum(1, keepdims=True)
# smooth over the mesh (edges), then back to what each vertex may follow
E = np.array([e.vertices[:] for e in me.edges])
deg = np.zeros(nv); np.add.at(deg, E[:, 0], 1); np.add.at(deg, E[:, 1], 1)
for _ in range(3):
    S = np.zeros_like(W)
    np.add.at(S, E[:, 0], W[E[:, 1]]); np.add.at(S, E[:, 1], W[E[:, 0]])
    W = 0.5 * W + 0.5 * S / np.maximum(deg, 1)[:, None]
    W = np.where(allowed, W, 0)
    W /= np.maximum(W.sum(1, keepdims=True), 1e-12)
# the jaw and its cap follow the jaw only; the head cap the head only
jawv = np.array([vp == {"jaw"} for vp in vparts])
W[jawv] = 0; W[jawv, col["jaw"]] = 1
# drop tiny weights, keep four
W[W < 0.02] = 0
order = np.argsort(-W, 1)
for i in range(nv):
    W[i, order[i, 4:]] = 0
W /= np.maximum(W.sum(1, keepdims=True), 1e-12)
print("WEIGHTS empty", int((W.sum(1) < 0.5).sum()), "max joints", int((W > 0).sum(1).max()))
for g in list(low.vertex_groups):
    low.vertex_groups.remove(g)
for j, n in enumerate(names):
    g = low.vertex_groups.new(name=n)
    for i in np.where(W[:, j] > 0)[0]:
        g.add([int(i)], float(W[i, j]), 'REPLACE')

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
    for a in ("jaw", "part", "cap"):
        if a in ob.data.attributes:
            ob.data.attributes.remove(ob.data.attributes[a])
    used = {ob.vertex_groups[g.group].name for v in ob.data.vertices for g in v.groups if g.weight > 0}
    for gname in [g.name for g in ob.vertex_groups if g.name not in used]:
        ob.vertex_groups.remove(ob.vertex_groups[gname])
    parts[name] = ob
    print("PART", name, "tris", len(ob.data.polygons), "groups", [g.name for g in ob.vertex_groups])
bpy.data.objects.remove(low)

# ---------------------------------------------------------------- ear tufts: loose edges on each ear
threads = []
for s, sx in (("L", 1), ("R", -1)):
    h, t = Vector(spec.BONES[f"ear.{s}"][0]), Vector(spec.BONES[f"ear.{s}"][1])
    ax = (t - h).normalized()
    side = Vector((sx, 0, 0)); side = (side - ax * side.dot(ax)).normalized()
    back = ax.cross(side) * sx           # points backward (+y)
    if back.y < 0:
        back = -back
    tv, te = [], []
    # a tassel: long hairs from the tip and the upper back of the ear, nearly parallel, drawn together to a point
    for k in range(-3, 4):
        u = k / 3.0
        root = t - ax * (0.002 + 0.009 * abs(u)) + side * (0.0030 * u) + back * (0.0012 + 0.0008 * abs(u))
        L = 0.046 - 0.016 * abs(u)
        d = (ax + back * 0.16 - side * 0.035 * u).normalized()
        curl = back * 0.004 - side * 0.0015 * u
        pts = [root, root + d * L * 0.34, root + d * L * 0.68 + curl * 0.4, root + d * L + curl]
        b0 = len(tv); tv += pts
        te += [(b0, b0 + 1), (b0 + 1, b0 + 2), (b0 + 2, b0 + 3)]
    wme = bpy.data.meshes.new(f"ear.{s}.thread"); wme.from_pydata([tuple(v) for v in tv], te, [])
    wob = bpy.data.objects.new(f"ear.{s}.thread", wme); sc.collection.objects.link(wob)
    g = wob.vertex_groups.new(name=f"ear.{s}"); g.add(list(range(len(tv))), 1.0, 'REPLACE')
    threads.append(wob)
    print("TUFT", s, len(te), "edges, top z", round(max(v.z for v in tv), 3))
for ob in list(parts.values()) + threads:
    ob.parent = rig
    if not [m for m in ob.modifiers if m.type == 'ARMATURE']:
        m = ob.modifiers.new("Armature", 'ARMATURE'); m.object = rig
rig["galley_parts"] = list(P)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "rig.blend"))
print("SAVED rig.blend")
