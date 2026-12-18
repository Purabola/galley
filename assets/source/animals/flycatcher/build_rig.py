"""Step 3 of the flycatcher: armature from spec.py, skin weights, the contract's parts, the ribbon tail as loose
edges (tail.thread). Writes work/rig.blend.

Deform joints: root, spine.0-1, neck, head, jaw, tail.0-7, ribbon.R.2-7, wing.L/R.0-2, vane.L/R.0-8, leg.BL/BR.0-2.
Control bones (not exported): ik.BL/BR foot targets under root, pole.BL/BR under spine.0.
Weights are analytic (functions of the rest position), so the seams between parts follow the same bones on both
sides and never open: the body, head and tail by the head plane and by y; the wings by where a point falls along
the folded wing; the legs by height; the jaw and the head's mouth cap rigidly.
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
WORK = os.path.join(HERE, "work")
STRANDS = 4             # parallel strands per ribbon
STRAND_PTS = 44
RIBBON_START_Y = 0.180  # the ribbons leave the tail here (they are the two central feathers, lying on top)
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
sc = bpy.context.scene
low = bpy.data.objects["fc_low"]


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- armature
arm = bpy.data.armatures.new("flycatcher")
rig = bpy.data.objects.new("flycatcher", arm)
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
        b.use_connect = (Vector(spec.BONES[parent][1]) - Vector(h)).length < 1e-7
    d = (b.tail - b.head).normalized()
    b.align_roll((0, 0, 1) if abs(d.z) < 0.7 else (0, -1, 0))
for s, sx in (("L", 1), ("R", -1)):
    foot = eb[f"leg.B{s}.1"].tail.copy()
    ik = eb.new(f"ik.B{s}"); ik.head = foot; ik.tail = foot + Vector((0, 0, 0.012)); ik.parent = eb["root"]; ik.use_deform = False
    ank = eb[f"leg.B{s}.0"].tail.copy()
    pole = eb.new(f"pole.B{s}"); pole.head = ank + Vector((0, 0.06, 0)); pole.tail = pole.head + Vector((0, 0, 0.012))
    pole.parent = eb["spine.0"]; pole.use_deform = False
bpy.ops.object.mode_set(mode='POSE')
for pb in rig.pose.bones:
    pb.rotation_mode = 'QUATERNION'
for s in ("L", "R"):
    c = rig.pose.bones[f"leg.B{s}.1"].constraints.new('IK'); c.name = "IK"
    c.target = rig; c.subtarget = f"ik.B{s}"; c.pole_target = rig; c.pole_subtarget = f"pole.B{s}"
    c.chain_count = 2; c.use_tail = True; c.use_stretch = False


def rest_error(s):
    bpy.context.view_layer.update()
    e = 0
    for n in (f"leg.B{s}.0", f"leg.B{s}.1"):
        pb = rig.pose.bones[n]
        e += (pb.matrix.translation - pb.bone.matrix_local.translation).length
        e += (pb.matrix.col[1].to_3d() - pb.bone.matrix_local.col[1].to_3d()).length * 0.01
    return e


for s in ("L", "R"):
    c = rig.pose.bones[f"leg.B{s}.1"].constraints["IK"]
    best = None
    for deg in range(-180, 180, 1):
        c.pole_angle = math.radians(deg)
        err = rest_error(s)
        if best is None or err < best[0]:
            best = (err, deg)
    c.pole_angle = math.radians(best[1])
    print("POLE", s, best[1], round(best[0], 5))
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- weights
me = low.data
nv = len(me.vertices)
co = np.array([v.co[:] for v in me.vertices])
X, Y, Z = co[:, 0], co[:, 1], co[:, 2]
fpart = np.array([d.value for d in me.attributes["part"].data])
fcap = np.array([d.value for d in me.attributes["cap"].data])
fcrest = np.array([d.value for d in me.attributes["crest"].data])
vpart = np.zeros(nv, int); vcap = np.zeros(nv, int); vcrest = np.zeros(nv, bool)
for p in me.polygons:
    vpart[list(p.vertices)] = fpart[p.index]
    vcap[list(p.vertices)] = np.maximum(vcap[list(p.vertices)], fcap[p.index])
    if fcrest[p.index]:
        vcrest[list(p.vertices)] = True
P = {n: i for i, n in enumerate(spec.PARTS)}
deform = [n for n in spec.BONES]
col = {n: i for i, n in enumerate(deform)}
Wt = np.zeros((nv, len(deform)))

# body, head, tail: the head by the head plane, the rest by y along the body
hc, hn = np.array(spec.HEAD_PLANE[0]), np.array(spec.HEAD_PLANE[1]) / np.linalg.norm(spec.HEAD_PLANE[1])
H = (co - hc) @ hn
# head and neck by the distance behind the head plane (it slants: nape high and back, throat low and forward)
wh = smooth((0.006 - H) / 0.016)
wn = (1 - wh) * (1 - smooth((H - 0.006) / 0.032))
axial = np.isin(vpart, [P["body"], P["head"], P["tail"]])
# the rest by y along the body: spine.1 | spine.0 | tail.0 | tail.1, with soft borders (y, half width)
chain = ["spine.1", "spine.0", "tail.0", "tail.1"]
borders = [(-0.008, 0.012), (0.100, 0.010), (0.152, 0.010)]
rest = 1 - wh - wn
for i, n in enumerate(chain):
    lo = smooth((Y - (borders[i - 1][0] - borders[i - 1][1])) / (2 * borders[i - 1][1])) if i > 0 else np.ones(nv)
    hi = 1 - smooth((Y - (borders[i][0] - borders[i][1])) / (2 * borders[i][1])) if i < len(borders) else np.ones(nv)
    w = np.clip(lo * hi, 0, 1)
    Wt[axial, col[n]] = (rest * w)[axial]
Wt[axial, col["neck"]] = wn[axial]
Wt[axial, col["head"]] = wh[axial]
# the jaw and the head's mouth cap
jaw = vpart == P["jaw"]
Wt[jaw] = 0; Wt[jaw, col["jaw"]] = 1
hcap = ((vcap == 2) & (vpart == P["head"])) | vcrest       # the mouth cap and the crest follow the head only
Wt[hcap] = 0; Wt[hcap, col["head"]] = 1
# wings: along the folded wing, shoulder to tip
for s, sx in (("L", 1), ("R", -1)):
    sel = vpart == P[f"wing.{s}"]
    pts = [np.array((x * sx, y, z)) for x, y, z in spec.WING]
    best = np.full(nv, 9.0); u = np.zeros(nv)
    for i, (a, b) in enumerate(zip(pts, pts[1:])):
        d = b - a; t = np.clip((co - a) @ d / (d @ d), 0, 1)
        dist = np.linalg.norm(co - (a + np.outer(t, d)), axis=1)
        take = dist < best
        best = np.where(take, dist, best); u = np.where(take, i + t, u)
    w1 = smooth((u - 0.85) / 0.3); w2 = smooth((u - 1.85) / 0.3)
    Wt[sel] = 0
    Wt[sel, col[f"wing.{s}.0"]] = (1 - w1)[sel]
    Wt[sel, col[f"wing.{s}.1"]] = (w1 - w2)[sel]
    Wt[sel, col[f"wing.{s}.2"]] = w2[sel]
# legs: the shank, and the front toes on the toe bone
for s, sx in (("L", 1), ("R", -1)):
    sel = vpart == P[f"leg.B{s}"]
    foot_y = spec.LEG[2][1]
    toe = smooth((0.0065 - Z) / 0.003) * smooth((foot_y - 0.001 - Y) / 0.003)
    Wt[sel] = 0
    Wt[sel, col[f"leg.B{s}.1"]] = (1 - toe)[sel]
    Wt[sel, col[f"leg.B{s}.2"]] = toe[sel]
Wt /= np.maximum(Wt.sum(1, keepdims=True), 1e-9)
print("WEIGHTS empty:", int((Wt.sum(1) < 0.5).sum()), "max joints a vertex:", int((Wt > 1e-4).sum(1).max()))
for n in deform:
    low.vertex_groups.new(name=n)
for j, n in enumerate(deform):
    g = low.vertex_groups[n]
    for i in np.where(Wt[:, j] > 1e-4)[0]:
        g.add([int(i)], float(Wt[i, j]), 'REPLACE')

# ---------------------------------------------------------------- parts
parts = {}
for name in spec.PARTS:
    ob = low.copy(); ob.data = low.data.copy(); ob.name = ob.data.name = name
    sc.collection.objects.link(ob)
    bm = bmesh.new(); bm.from_mesh(ob.data); bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if fpart[f.index] != P[name]], context='FACES')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bm.to_mesh(ob.data); bm.free()
    ob.data.validate(clean_customdata=False)
    for a in ("cap", "part", "crest"):
        if a in ob.data.attributes:
            ob.data.attributes.remove(ob.data.attributes[a])
    used = {ob.vertex_groups[g.group].name for v in ob.data.vertices for g in v.groups if g.weight > 0}
    for gname in [g.name for g in ob.vertex_groups if g.name not in used]:
        ob.vertex_groups.remove(ob.vertex_groups[gname])
    parts[name] = ob
    print("PART", name, "tris", len(ob.data.polygons), "groups", [g.name for g in ob.vertex_groups])
bpy.data.objects.remove(low)

# Thin, cambered flight feathers nest inside the folded wing. Keep the
# plumage variant by sampling the coverts on the existing UV island.
for side, sign in (("L", 1), ("R", -1)):
    ob = parts["wing." + side]
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    uv = bm.loops.layers.uv.active
    weights = bm.verts.layers.deform.verify()
    covert = min(bm.faces, key=lambda f: (f.calc_center_median() - Vector((sign * 0.032, 0.031, 0.104))).length)
    colour = sum((loop[uv].uv for loop in covert.loops), Vector((0, 0))) / len(covert.loops)
    for j, (_, _, length, _) in enumerate(spec.FEATHERS):
        name = f"vane.{side}.{j}"
        anchor = Vector(spec.BONES[name][0])
        group = ob.vertex_groups.new(name=name)
        prev = []
        for u, width in [(0, 0.003), (0.34, 0.010), (0.71, 0.012), (0.92, 0.008), (1, 0.001)]:
            width *= 1 - 0.45 * u * max(0, 1 - j / 5)
            centre = anchor + Vector((-sign * (0.012 * u * u), length * u, -0.004 * u))
            ring = []
            for dx, dz in [(0.0014, 0), (0, width), (-0.0014, 0), (0, -width)]:
                v = bm.verts.new(centre + Vector((dx, 0, dz)))
                v[weights][group.index] = 1
                ring.append(v)
            if prev:
                for i in range(4):
                    bm.faces.new([prev[i-1], ring[i-1], ring[i], prev[i]])
            else:
                bm.faces.new(ring)
            prev = ring
        bm.faces.new(prev[::-1])
    for f in bm.faces:
        if f.index < 0:
            for loop in f.loops:
                loop[uv].uv = colour
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    bm.to_mesh(ob.data)
    bm.free()

# ---------------------------------------------------------------- the ribbons: loose edges following the tail bones
TB = spec.TAIL_BONES
heads = [Vector(spec.BONES[n][0]) for n in TB] + [Vector(spec.BONES[TB[-1]][1])]
segL = [(b - a).length for a, b in zip(heads, heads[1:])]
acc_s = np.concatenate([[0], np.cumsum(segL)])
mids = (acc_s[:-1] + acc_s[1:]) / 2
total = acc_s[-1]


def chain_at(s):
    i = int(np.clip(np.searchsorted(acc_s, s) - 1, 0, len(segL) - 1))
    t = (s - acc_s[i]) / segL[i]
    a, b = heads[i], heads[i + 1]
    return a.lerp(b, t), (b - a).normalized()


def chain_weights(s):
    w = np.zeros(len(TB))
    if s <= mids[0]:
        w[0] = 1
    elif s >= mids[-1]:
        w[-1] = 1
    else:
        i = int(np.searchsorted(mids, s) - 1)
        k = (s - mids[i]) / (mids[i + 1] - mids[i])
        w[i], w[i + 1] = 1 - k, k
    return w


s0 = RIBBON_START_Y - heads[0].y
verts, edges, vw = [], [], []
for r in (1, -1):
    for j in range(STRANDS):
        o = (j - (STRANDS - 1) / 2) / ((STRANDS - 1) / 2)          # -1 .. 1 across the ribbon
        base = len(verts)
        for k in range(STRAND_PTS):
            f = k / (STRAND_PTS - 1)
            s = s0 + (total - s0) * f
            c, t = chain_at(s)
            side = Vector((1, 0, 0)); up = t.cross(side).normalized()
            if up.z < 0:
                up = -up
            lift = 0.0032 * (1 - smooth(f / 0.12))                 # on top of the tail feathers at first
            cx = r * (0.0030 + 0.0200 * smooth(f / 0.9))          # the two ribbons part as they go
            hw = 0.0050 * (0.60 + 0.35 * smooth(f / 0.25)) * (1 - 0.45 * smooth((f - 0.85) / 0.15))
            tw = r * math.radians(100) * smooth(f)                 # each ribbon twists, the two opposite ways
            off = (side * math.cos(tw) + up * math.sin(tw)) * (o * hw)
            verts.append(c + side * cx + up * lift + off)
            vw.append(chain_weights(s))
            if k:
                edges.append((base + k - 1, base + k))
tme = bpy.data.meshes.new("tail.thread"); tme.from_pydata([tuple(v) for v in verts], edges, [])
tob = bpy.data.objects.new("tail.thread", tme); sc.collection.objects.link(tob)
vw = np.array(vw)
for j, n in enumerate(TB):
    g = tob.vertex_groups.new(name=n)
    # Each half of the vertex buffer is one complete ribbon, including its four strands.
    other = tob.vertex_groups.new(name=spec.OTHER_RIBBON[j - 2]) if j >= 2 else g
    for i in np.where(vw[:, j] > 1e-4)[0]:
        (g if i < len(vw) // 2 else other).add([int(i)], float(vw[i, j]), 'REPLACE')
print("RIBBONS", len(edges), "edges", len(verts), "verts; length from the tail base", round(float(total), 3))

for ob in list(parts.values()) + [tob]:
    ob.parent = rig
    m = ob.modifiers.new("Armature", 'ARMATURE'); m.object = rig
rig["galley_parts"] = list(spec.PARTS)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "rig.blend"))
print("SAVED rig.blend")
