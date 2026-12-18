"""Step 3 of the tiger: armature from spec.py, skin weights, the contract's parts, whiskers. Writes work/rig.blend.

Deform joints: root, spine.0-2, neck, head, jaw, ear.L/R, tail.0-5, four bones a leg (31).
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
for n in ("tiger_src", "tiger_high"):
    if n in bpy.data.objects:
        bpy.data.objects.remove(bpy.data.objects[n])
low = bpy.data.objects["tiger_low"]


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
arm = bpy.data.armatures.new("tiger")
rig = bpy.data.objects.new("tiger", arm)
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
# ears: what stands above the skull follows the ear, blending into the head at the base
for s, sx in (("L", 1), ("R", -1)):
    h, t = np.array(spec.BONES[f"ear.{s}"][0]), np.array(spec.BONES[f"ear.{s}"][1])
    d = t - h; k = np.clip((co - h) @ d / (d @ d), 0, 1)
    dist = np.linalg.norm(co - (h + np.outer(k, d)), axis=1)
    sel = (co[:, 0] * sx > 0.06) & (dist < 0.07) & (co[:, 2] > 1.07) & (co[:, 1] > -0.80)
    w = np.clip((co[:, 2] - 1.075) / 0.04, 0, 1)
    Wt[sel] *= (1 - w[sel])[:, None]
    Wt[sel, col[f"ear.{s}"]] += w[sel]
    Wt[~sel, col[f"ear.{s}"]] = 0
# left stays left
for i, n in enumerate(names):
    if n.endswith(".L") or ".FL" in n or ".BL" in n:
        Wt[co[:, 0] < -0.02, i] = 0
    if n.endswith(".R") or ".FR" in n or ".BR" in n:
        Wt[co[:, 0] > 0.02, i] = 0
Wt[:, col["root"]] = 0
# the groin and belly between the hind legs follow the hips more than the thighs
mid = (np.abs(co[:, 0]) < 0.07) & (co[:, 1] > 0.45) & (co[:, 2] > 0.35)
for s_ in ("L", "R"):
    j = col[f"leg.B{s_}.0"]
    k = np.clip((np.abs(co[:, 0]) - 0.02) / 0.05, 0, 1) * 0.7
    take = np.where(mid, Wt[:, j] * (1 - k), 0)
    Wt[:, j] -= take; Wt[:, col["spine.0"]] += take
# each vertex may follow only the bones of the parts it belongs to
ALLOW = {
    "head": {"neck", "head", "ear.L", "ear.R"}, "jaw": {"jaw"}, "ear.L": {"head", "ear.L"}, "ear.R": {"head", "ear.R"},
    "body": {"spine.0", "spine.1", "spine.2", "neck", "head", "tail.0", "leg.FL.0", "leg.FR.0", "leg.BL.0", "leg.BR.0"},
    "tail": {"spine.0"} | {f"tail.{i}" for i in range(6)},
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
# Keep the bony face and the cheek pads together in a turn. Heat weights
# otherwise leave the lower part of each cheek behind on the neck.
for i, (x, y, z) in enumerate(co):
    if jaw_v[i] or z < .69 or y > -.615 or not allowed[i, col["head"]]:
        continue
    strength = min(1, (-y-.615)/.102) * min(1, (z-.69)/.096)
    if z > 1.07 and abs(x) > .063:
        continue
    Wt[i] *= 1-strength
    Wt[i, col["head"]] += strength

# Blend across the axilla. The heat solver gives two neighbouring rings
# almost entirely to the chest and elbow respectively. Relax along the
# connected skin only, never across the air gap between the legs.
edges = np.array([tuple(e.vertices) for e in me.edges])
a, b = np.concatenate((edges, edges[:, ::-1])).T
degree = np.bincount(a, minlength=nv)
x, y, z = co.T
# Let the elbow pull on the adjacent fold of skin even across the rigid
# part boundary. The opposite foreleg and distant belly stay independent.
fold = (y < .034) & (y > -.556) & (z > .29) & (z < .74)
for side, sign in (("L", 1), ("R", -1)):
    for bone in ("spine.2", f"leg.F{side}.0", f"leg.F{side}.1", f"leg.F{side}.2"):
        allowed[fold & (sign*x >= -.01), col[bone]] = True
relax = np.clip((.21 - np.abs(z-.51))/.105,0,1) * fold
relax *= np.clip((.287 - np.abs(y+.26))/.116,0,1)
for _ in range(10):
    total = np.zeros_like(Wt)
    np.add.at(total, a, Wt[b])
    mean = total / np.maximum(degree[:,None], 1)
    mean = np.where(allowed, mean, 0)
    mean /= np.maximum(mean.sum(1,keepdims=True), 1.e-9)
    Wt += .74 * relax[:,None] * (mean-Wt)

# The moving ridge over the shoulder follows the blade up to the withers.
for side, sign in (("L", 1), ("R", -1)):
    j = col[f"leg.F{side}.0"]
    w = .67*np.exp(-((y+.302)/.151)**2 - ((z-.97)/.165)**2)
    w *= np.clip((sign*x-.015)/.098, 0, 1)*allowed[:,j]
    Wt *= (1-w[:,None])
    Wt[:,j] += w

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

# Sculpt in the bind pose, before separating the skin. One deformation
# across part boundaries keeps shared points coincident, including the lips.
def sculpt(point):
    x, y, z = point
    def bell(a, radius):
        return math.exp(-(a/radius)**2)
    def ramp(a):
        a = min(1., max(0., a))
        return a*a*(3-2*a)
    head = ramp((-y-.465)/.238) * ramp((z-.55)/.22)
    ruff = bell(y+.703,.087)*bell(z-.917,.095)
    pad = bell(y+.897,.058)*bell(z-.898,.054)
    brow = bell(y+.823,.051)*bell(z-1.053,.033)
    blade = bell(y+.30,.152)*bell(z-.91,.226)
    haunch = bell(y-.669,.232)*bell(z-.83,.205)
    toe = ramp((.17-z)/.105)*ramp((.935-y)/.09)
    # Flared ruff, broad skull, a little more projection over the eyes.
    # The ruff flares below the temples. Pinch the bridge in front of
    # the brow and keep the two pads distinct as the head turns.
    bridge = bell(y+.88,.061)*bell(z-.97,.054)
    xx = x * (1 + .205*head + .42*ruff + .29*pad - .11*bridge + .115*blade + .085*haunch)
    yy = y + .13*(y+.65)*head - .024*brow - .027*pad - .018*bridge
    zz = z + head*(.20*(z-.96)-.055) - .026*ruff
    # Lift the withers and sacrum; tuck the flank behind the last rib.
    zz += .085*blade + .047*haunch + .065*bell(y-.34,.22)*bell(z-.48,.133)
    zz -= .029*bell(y-.04,.21)*bell(z-1.04,.115)
    if toe:
        axis = math.copysign(.155,x)
        xx += .225*(x-axis)*toe
        yy += .16*(y-(-.313 if y < 0 else .77))*toe
        zz += .17*toe*z
    return Vector((xx, yy, zz))


for vertex in me.vertices:
    vertex.co = sculpt(vertex.co)
me.update()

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

# ---------------------------------------------------------------- whiskers: loose edges on the head
wv, we = [], []
# Five arcing vibrissae per cheek. The outside pair dive below the chin.
for sx in (1, -1):
    for i, (reach, drop) in enumerate(((.132,-.016),(.160,.012),(.146,.052),(.119,.081),(.087,.093))):
        root = sculpt((sx*(.035+.004*i), -.924+.004*i, .895-.006*i))
        for j in range(6):
            t = j/5
            if j:
                we.append((len(wv)-1, len(wv)))
            wv.append(root + Vector((sx*reach*t, -.058*t + .082*t*t,
                                     (.132-.016*i)*t*(1-t)-drop*t*t)))
wme = bpy.data.meshes.new("head.thread"); wme.from_pydata([tuple(v) for v in wv], we, [])
wob = bpy.data.objects.new("head.thread", wme); sc.collection.objects.link(wob)
g = wob.vertex_groups.new(name="head"); g.add(list(range(len(wv))), 1.0, 'REPLACE')
for ob in list(parts.values()) + [wob]:
    ob.parent = rig
    mods = [m for m in ob.modifiers if m.type == 'ARMATURE']
    if not mods:
        m = ob.modifiers.new("Armature", 'ARMATURE'); m.object = rig
print("WHISKERS", len(we), "edges")
rig["galley_parts"] = list(P)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "rig.blend"))
print("SAVED rig.blend")
