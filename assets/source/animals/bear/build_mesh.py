"""Step 2 of the bear: from work/prep.blend build the game mesh.

- HIGH: the prep mesh (smoothed source, source UVs, source colour texture).
- LOW: HIGH decimated to about 5,500 triangles (mirror-symmetric), a jaw cut free with closed mouth caps, plane-cut
  part borders, a new UV layout with the face (eyes, nose, mouth line) on one island of its own.
- Colour: the source texture baked from HIGH into LOW's UVs, then recoloured per texel for each coat (cinnamon, the
  default; black; blond): coat, tan muzzle,
  dark paws, nose, eyes, mouth line and mouth caps, keeping the source fur's light and dark detail.
- Mask: analytic, per texel (mask_fields.py), hard 0/255.
Writes work/mesh.blend and work/bear_base.png (cinnamon), bear_black.png, bear_blond.png, bear_mask.png.
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib, spec, mask_fields
importlib.reload(spec); importlib.reload(mask_fields)

TARGET_TRIS = 5400
TEX = 2048
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "prep.blend"))
sc = bpy.context.scene
src = bpy.data.objects["bear_src"]


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def dup(ob, name):
    n = ob.copy(); n.data = ob.data.copy(); n.name = n.data.name = name
    sc.collection.objects.link(n)
    return n


high = src
high.name = high.data.name = "bear_high"
img = next(i for i in bpy.data.images if "baseColor" in i.name)

# ---------------------------------------------------------------- LOW: decimate, jaw, caps
low = dup(high, "bear_low")
activate(low)
while low.data.uv_layers:
    low.data.uv_layers.remove(low.data.uv_layers[0])
low.data.materials.clear()
tris0 = sum(len(p.vertices) - 2 for p in low.data.polygons)
m = low.modifiers.new("dec", 'DECIMATE'); m.decimate_type = 'COLLAPSE'; m.ratio = TARGET_TRIS / tris0
m.use_symmetry = True; m.symmetry_axis = 'X'; m.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier="dec")

bm = bmesh.new(); bm.from_mesh(low.data)
cap_layer = bm.faces.layers.int.new("cap")
pc, pn = Vector(spec.LIP_PLANE[0]), Vector(spec.LIP_PLANE[1]).normalized()
hy = spec.HINGE_Y


def below_lip(v):
    return (v - pc).dot(pn)


def in_mouth_zone(co):
    return 0.33 < co.z < 0.52 and abs(co.x) < 0.10


zone = [f for f in bm.faces if any(v.co.y < hy + 0.03 and in_mouth_zone(v.co) for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=pc, plane_no=pn, dist=1e-5)
zone = [f for f in bm.faces if any(abs(v.co.y - hy) < 0.05 and below_lip(v.co) < 0.02 and in_mouth_zone(v.co) for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(0, hy, 0), plane_no=(0, 1, 0), dist=1e-5)
bm.faces.ensure_lookup_table()


def is_jaw(f):
    c = f.calc_center_median()
    return c.y < hy and below_lip(c) < 0 and in_mouth_zone(c)


jaw_faces = {f for f in bm.faces if is_jaw(f)}
cutE = [e for e in bm.edges if len(e.link_faces) == 2 and ((e.link_faces[0] in jaw_faces) != (e.link_faces[1] in jaw_faces))]
bmesh.ops.split_edges(bm, edges=cutE)
# caps: close the jaw and the head where they were cut apart (corners where lip plane, hinge plane and skin meet)
for piece_is_jaw in (True, False):
    bnd = [e for e in bm.edges if e.is_boundary and ((e.link_faces[0] in jaw_faces) == piece_is_jaw)]
    vs = {v for e in bnd for v in e.verts}
    corners = [v for v in vs if abs(below_lip(v.co)) < 1e-4 and abs(v.co.y - hy) < 1e-4]
    corners.sort(key=lambda v: v.co.x)
    if len(corners) >= 2:
        a, b = corners[0], corners[-1]
        mid = bmesh.ops.create_vert(bm, co=(a.co + b.co) / 2)["vert"][0]
        e1 = bm.edges.new((a, mid)); e2 = bm.edges.new((mid, b))
        loopA = [e for e in bnd if all(abs(below_lip(v.co)) < 1e-4 for v in e.verts)] + [e1, e2]
        loopB = [e for e in bnd if all(abs(v.co.y - hy) < 1e-4 for v in e.verts)] + [e1, e2]
        for lp in (loopA, loopB):
            r = bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=lp)
            for f in r["geom"]:
                if isinstance(f, bmesh.types.BMFace):
                    f[cap_layer] = 1 if piece_is_jaw else 2
                    if piece_is_jaw:
                        jaw_faces.add(f)
    print("CAPS", "jaw" if piece_is_jaw else "head", len(corners), "corners", "boundary edges", len(bnd))
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
jl = bm.faces.layers.int.new("jaw")
njaw = 0
for f in bm.faces:
    if f[cap_layer] == 1 or (f[cap_layer] == 0 and f in jaw_faces):
        f[jl] = 1; njaw += 1
print("JAW faces", njaw, "open boundary edges left", sum(1 for e in bm.edges if e.is_boundary))

# ---- parts: cut the borders along planes, so each part's outline is a clean line, then tag every face


def N(v):
    return Vector(v).normalized()


def cut(co_, no_, zone_fn):
    zone = [f for f in bm.faces if any(zone_fn(v.co) for v in f.verts)]
    geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(co_), plane_no=N(no_), dist=1e-5)


def side(co_, no_):
    c, n = Vector(co_), N(no_)
    return lambda p: (p - c).dot(n)


def ear_pl(sx):
    (x, y, z), (nx, ny, nz) = spec.EAR_PL
    return (sx * x, y, z), (sx * nx, ny, nz)


H, FD, BD = side(*spec.HEAD_PL), side(*spec.FDIAG), side(*spec.BDIAG)
cut(*spec.HEAD_PL, lambda p: -0.62 < p.y < -0.30 and p.z > 0.36 and not (p.y < hy and below_lip(p) < 0.01))
for sx in (1, -1):
    cut(*ear_pl(sx), lambda p, sx=sx: p.x * sx > 0.04 and p.z > 0.60 and -0.58 < p.y < -0.40)
    cut((0, spec.EAR_BACK_Y, 0), (0, 1, 0), lambda p, sx=sx: p.x * sx > 0.04 and p.z > 0.62 and abs(p.y - spec.EAR_BACK_Y) < 0.04 and side(*ear_pl(sx))(p) > -0.02)
    cut(*spec.FDIAG, lambda p, sx=sx: p.x * sx > 0.03 and -0.40 < p.y < 0.15 and 0.25 < p.z < 0.70)
    cut((0, spec.F_BACK_Y, 0), (0, 1, 0), lambda p, sx=sx: p.x * sx > 0.03 and abs(p.y - spec.F_BACK_Y) < 0.06 and FD(p) < 0.03 and p.z > 0.2)
    cut((0, spec.F_FRONT_Y, 0), (0, 1, 0), lambda p, sx=sx: p.x * sx > 0.03 and abs(p.y - spec.F_FRONT_Y) < 0.06 and FD(p) < 0.03 and p.z > 0.3)
    cut((sx * spec.F_IN_X, 0, 0), (sx, 0, 0), lambda p, sx=sx: FD(p) < 0.03 and abs(p.x - sx * spec.F_IN_X) < 0.04 and -0.40 < p.y < 0.1 and p.z > 0.3)
    cut(*spec.BDIAG, lambda p, sx=sx: p.x * sx > 0.03 and 0.30 < p.y < 0.85)
    cut((sx * spec.B_IN_X, 0, 0), (sx, 0, 0), lambda p, sx=sx: BD(p) < 0.03 and abs(p.x - sx * spec.B_IN_X) < 0.04 and p.y > 0.3 and p.z > 0.25)
cut((0, spec.TAIL_Y, 0), (0, 1, 0), lambda p: abs(p.y - spec.TAIL_Y) < 0.03 and abs(p.x) < 0.07 and 0.42 < p.z < 0.66)


def ear_dist(p, sx):
    h, t = Vector(spec.BONES["ear.L"][0]), Vector(spec.BONES["ear.L"][1])
    h.x *= sx; t.x *= sx
    d = (t - h).normalized()
    r = p - h
    return (r - d * r.dot(d)).length


pl = bm.faces.layers.int.new("part")
PI = {n: i for i, n in enumerate(spec.PARTS)}
for f in bm.faces:
    c = f.calc_center_median()
    sx = 1 if c.x > 0 else -1
    if f[jl]:
        k = "jaw"
    elif f[cap_layer] == 2:
        k = "head"
    elif c.z > 0.60 and -0.60 < c.y < -0.40 and abs(c.x) > 0.04 and side(*ear_pl(sx))(c) > 0 and ear_dist(c, sx) < spec.EAR_R and c.y < spec.EAR_BACK_Y:
        k = "ear.L" if c.x > 0 else "ear.R"
    elif H(c) < 0:
        k = "head"
    elif c.y > spec.TAIL_Y and abs(c.x) < 0.05 and 0.44 < c.z < 0.64:
        k = "tail"
    elif FD(c) < 0 and (abs(c.x) > spec.F_IN_X or c.z < 0.38) and (c.y > spec.F_FRONT_Y or c.z < 0.3) and c.y < spec.F_BACK_Y:
        k = "leg.FL" if c.x > 0 else "leg.FR"
    elif BD(c) < 0 and (abs(c.x) > spec.B_IN_X or c.z < 0.30) and c.y > 0.30:
        k = "leg.BL" if c.x > 0 else "leg.BR"
    else:
        k = "body"
    f[pl] = PI[k]
cnt = {}
for f in bm.faces:
    cnt[spec.PARTS[f[pl]]] = cnt.get(spec.PARTS[f[pl]], 0) + 1
print("PART faces", cnt)
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bm.to_mesh(low.data); bm.free()
low.data.update()
print("LOW tris", sum(len(p.vertices) - 2 for p in low.data.polygons), "verts", len(low.data.vertices))

# ---------------------------------------------------------------- UVs
# The face (eyes, nose, mouth line) gets one island of its own, so each feature is one region in the mask.
activate(low)
bpy.ops.object.mode_set(mode='EDIT')
ebm = bmesh.from_edit_mesh(low.data)
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
# everything by smart projection first, then the face re-unwrapped on its own (a selection unwraps as its own island)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.mesh.select_all(action='DESELECT')
for f in ebm.faces:
    c = f.calc_center_median()
    f.select_set(f[pl_e] == spec.PARTS.index("head") and f[cap_e] == 0 and c.y < -0.60)
bmesh.update_edit_mesh(low.data)
bpy.ops.uv.unwrap(method='CONFORMAL', margin=0.002)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.average_islands_scale()
bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- bake the source colour from HIGH
im = bpy.data.images.new("bear_bake", TEX, TEX, alpha=False, float_buffer=True)
hm = bpy.data.materials.new("high_bake"); hm.use_nodes = True
nt = hm.node_tree; nt.nodes.clear()
out = nt.nodes.new("ShaderNodeOutputMaterial"); emi = nt.nodes.new("ShaderNodeEmission")
nt.links.new(emi.outputs[0], out.inputs["Surface"])
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = img
nt.links.new(tex.outputs["Color"], emi.inputs["Color"])
high.data.materials.clear(); high.data.materials.append(hm)
lm = bpy.data.materials.new("bear"); lm.use_nodes = True
tnode = lm.node_tree.nodes.new("ShaderNodeTexImage"); tnode.image = im
lm.node_tree.nodes.active = tnode
low.data.materials.append(lm)
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = 4
sc.render.bake.use_selected_to_active = True
sc.render.bake.cage_extrusion = 0.02; sc.render.bake.max_ray_distance = 0.05; sc.render.bake.margin = 12
activate(low, select=[high])
bpy.ops.object.bake(type='EMIT')
print("BAKED source colour")

# ---------------------------------------------------------------- per texel: mask and colour on the final mesh
me = low.data
uvl = me.uv_layers.active.data
vco = np.array([v.co[:] for v in me.vertices]); vn = np.array([v.normal[:] for v in me.vertices])
partA = np.array([d.value for d in me.attributes["part"].data]); capA = np.array([d.value for d in me.attributes["cap"].data])
PIX, PP, NN, PART, CAP = [], [], [], [], []


def tri_texels(t):
    x0, y0 = np.floor(t.min(0)).astype(int); x1, y1 = np.ceil(t.max(0)).astype(int)
    gx, gy = np.meshgrid(np.arange(max(x0, 0), min(x1 + 1, TEX)), np.arange(max(y0, 0), min(y1 + 1, TEX)))
    q = np.stack([gx.ravel() + 0.5, gy.ravel() + 0.5], 1)
    a, b, c = t
    den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
    if abs(den) < 1e-12:
        return None, None
    w0 = ((b[1] - c[1]) * (q[:, 0] - c[0]) + (c[0] - b[0]) * (q[:, 1] - c[1])) / den
    w1 = ((c[1] - a[1]) * (q[:, 0] - c[0]) + (a[0] - c[0]) * (q[:, 1] - c[1])) / den
    w = np.stack([w0, w1, 1 - w0 - w1], 1)
    ins = (w >= -1e-6).all(1)
    return gy.ravel()[ins] * TEX + gx.ravel()[ins], w[ins]


for p in me.polygons:
    vs = list(p.vertices)
    t = np.array([uvl[li].uv[:] for li in p.loop_indices]) * TEX
    idx, w = tri_texels(t)
    if idx is None or not len(idx):
        continue
    PIX.append(idx); PP.append(w @ vco[vs]); NN.append(w @ vn[vs])
    PART.append(np.full(len(idx), spec.PARTS[partA[p.index]], dtype=object)); CAP.append(np.full(len(idx), capA[p.index]))
PIX = np.concatenate(PIX); PP = np.concatenate(PP); NN = np.concatenate(NN)
NN /= np.maximum(np.linalg.norm(NN, axis=1, keepdims=True), 1e-9)
PART = np.concatenate(PART).astype(str); CAP = np.concatenate(CAP)
R, G, Bv = mask_fields.fields(PP, NN, PART, CAP)
COATS = list(mask_fields.COATS)                       # cinnamon first: the default, bear_base.png
TINT = {c: mask_fields.tint(PP, NN, PART, CAP, c) for c in COATS}
DET = TINT[COATS[0]][1]
R8 = np.zeros(TEX * TEX); G8 = np.zeros(TEX * TEX); B8 = np.zeros(TEX * TEX); FILL = np.zeros(TEX * TEX, bool)
T8 = {c: np.zeros((TEX * TEX, 3)) for c in COATS}; D8 = np.zeros(TEX * TEX)
R8[PIX] = R; G8[PIX] = G; B8[PIX] = np.round(Bv * 3) / 3; FILL[PIX] = True
for c in COATS:
    T8[c][PIX] = TINT[c][0]
D8[PIX] = DET
R8, G8, B8, FILL, D8 = [a.reshape(TEX, TEX) for a in (R8, G8, B8, FILL, D8)]
T8 = {c: a.reshape(TEX, TEX, 3) for c, a in T8.items()}


def regions(maskarr):
    """Connected regions (4-neighbour) of a boolean image, as lists of (y, x)."""
    ys, xs = np.nonzero(maskarr)
    todo = set(zip(ys.tolist(), xs.tolist())); out = []
    while todo:
        s0 = todo.pop(); stack = [s0]; reg = [s0]
        while stack:
            y, x = stack.pop()
            for q in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if q in todo:
                    todo.remove(q); stack.append(q); reg.append(q)
        out.append(reg)
    return sorted(out, key=len, reverse=True)


for level, keep, name in ((1.0, 2, "eye"), (2 / 3, 1, "nose"), (1 / 3, 1, "mouth")):
    regs = regions(np.abs(B8 - level) < 0.01)
    for reg in regs[keep:]:
        for (y, x) in reg:
            B8[y, x] = 0
    print("MASK", name, "regions", len(regs), "kept", [len(r) for r in regs[:keep]], "dropped", [len(r) for r in regs[keep:]])
# the source fur's own detail: its brightness against the typical brightness of its region (coat or muzzle)
bake = np.array(im.pixels[:], dtype=np.float32).reshape(TEX, TEX, 4)[..., :3].astype(np.float64)
L = bake @ np.array([0.2126, 0.7152, 0.0722])
detail = np.ones((TEX, TEX))
for sel in (FILL & (G8 < 0.5), FILL & (G8 > 0.5)):
    med = np.median(L[sel])
    detail[sel] = np.clip(((L[sel] + 1e-4) / (med + 1e-4)) ** 0.33, 0.72, 1.28)
print("DETAIL coat median", round(float(np.median(L[FILL & (G8 < 0.5)])), 4), "muzzle median", round(float(np.median(L[FILL & (G8 > 0.5)])), 4))
fac = 1 + D8 * (detail - 1)
BASE = {c: T8[c] * fac[..., None] for c in COATS}
# grow every island by a few texels so filtering at island edges finds the same values
for _ in range(12):
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nF = np.roll(FILL, (dy, dx), (0, 1))
        grow = ~FILL & nF
        for A in (R8, G8, B8):
            A[grow] = np.roll(A, (dy, dx), (0, 1))[grow]
        for c in COATS:
            BASE[c][grow] = np.roll(BASE[c], (dy, dx), (0, 1))[grow]
        FILL = FILL | grow
FILE = {"cinnamon": "bear_base", "black": "bear_black", "blond": "bear_blond"}
cims = []
for c in COATS:
    BASE[c][~FILL] = mask_fields.srgb_to_lin(mask_fields.COATS[c]["coat"])
    bim = bpy.data.images.new(FILE[c], TEX, TEX, alpha=False, float_buffer=True)
    bpx = np.ones((TEX, TEX, 4), np.float32); bpx[..., :3] = BASE[c]
    bim.pixels.foreach_set(bpx.ravel())
    cims.append(bim)
mim = bpy.data.images.new("bear_mask", TEX, TEX, alpha=False, float_buffer=True)
mim.colorspace_settings.name = "Non-Color"
mpx = np.ones((TEX, TEX, 4), np.float32); mpx[..., 0] = R8; mpx[..., 1] = G8; mpx[..., 2] = B8
mim.pixels.foreach_set(mpx.ravel())
st = sc.render.image_settings
st.file_format = 'PNG'; st.color_mode = 'RGB'; st.color_depth = '8'; st.compression = 90
sc.render.dither_intensity = 0.0
sc.display_settings.display_device = 'sRGB'
sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
sc.view_settings.exposure = 0; sc.view_settings.gamma = 1
for imx in cims + [mim]:
    # 8-bit PNG through the render settings (a float image's own save writes 16 bits); Standard view, no look.
    # The mask is Non-Color, so its values are written as they are.
    imx.save_render(os.path.join(WORK, imx.name + ".png"), scene=sc)
print("COVER red", round(float((R8 > 0.5).mean()), 4), "green", round(float((G8 > 0.5).mean()), 4))

# the low mesh keeps the final colour for the next steps (reloaded from disk there)
tnode.image = bpy.data.images.load(os.path.join(WORK, "bear_base.png"), check_existing=False)
bpy.data.objects.remove(high)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
print("SAVED mesh.blend")
