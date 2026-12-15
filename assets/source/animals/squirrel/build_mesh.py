"""Step 1 of the squirrel: the game mesh, built from nothing (shape.py's distance fields).

- Mesh the fields with surface nets, smooth a little, decimate to about 5,600 triangles (mirror-symmetric).
- Cut the part borders: each part's border is the line where its own field equals the nearest other part's, so
  borders follow the creases where a leg, the head or the tail meets the body. Cut the jaw free along the lip and
  hinge planes, and close both mouth holes with caps.
- UVs: the face (eyes, nose, mouth) is one island of its own, so each feature is one region in the mask.
- Paint the colour and the mask texel by texel from mask_fields.py.
Writes work/mesh.blend, work/squirrel_base.png, work/squirrel_mask.png.
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib, spec, shape, mask_fields
for m_ in (spec, shape, mask_fields):
    importlib.reload(m_)

TARGET_TRIS = 5600
TEX = 2048
WORK = os.path.join(HERE, "work")
os.makedirs(WORK, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


# ---------------------------------------------------------------- mesh the fields
V, Q = shape.mesh()
print("NETS verts", len(V), "quads", len(Q))
me = bpy.data.meshes.new("squirrel_low")
me.from_pydata(V.tolist(), [], Q.tolist())
me.update()
low = bpy.data.objects.new("squirrel_low", me)
sc.collection.objects.link(low)
activate(low)
m = low.modifiers.new("smooth", 'SMOOTH'); m.factor = 0.5; m.iterations = 2
bpy.ops.object.modifier_apply(modifier="smooth")
bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.mesh.quads_convert_to_tris(); bpy.ops.object.mode_set(mode='OBJECT')
tris0 = len(low.data.polygons)
m = low.modifiers.new("dec", 'DECIMATE'); m.decimate_type = 'COLLAPSE'; m.ratio = TARGET_TRIS / tris0
m.use_symmetry = True; m.symmetry_axis = 'X'; m.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier="dec")
print("DECIMATED", len(low.data.polygons))

# ---------------------------------------------------------------- part borders
bm = bmesh.new(); bm.from_mesh(low.data)
oncut = set()


def cut_by(fn, zone=None, name=""):
    """Cut the mesh along the zero line of a per-point field fn(points) -> values."""
    bm.verts.ensure_lookup_table()
    co = np.array([v.co[:] for v in bm.verts])
    f = fn(co)
    val = {v: (0.0 if abs(f[i]) < 1e-7 else float(f[i])) for i, v in enumerate(bm.verts)}
    zero = {v for v in bm.verts if val[v] == 0.0}
    # a crossing close to a vertex: move that vertex onto the line instead of splitting (no sliver faces)
    nsnap = 0
    for e in list(bm.edges):
        a, b = e.verts
        fa, fb = val[a], val[b]
        if fa * fb < 0:
            if zone is not None and not (zone(a.co) and zone(b.co)):
                continue
            t = fa / (fa - fb)
            if t < 0.22:
                a.co = a.co.lerp(b.co, t); val[a] = 0.0; zero.add(a); nsnap += 1
            elif t > 0.78:
                b.co = a.co.lerp(b.co, t); val[b] = 0.0; zero.add(b); nsnap += 1
    nsplit = 0
    for e in list(bm.edges):
        a, b = e.verts
        fa, fb = val[a], val[b]
        if fa * fb < 0:
            if zone is not None and not (zone(a.co) and zone(b.co)):
                continue
            t = fa / (fa - fb)
            pos = a.co.lerp(b.co, t)
            ne, nv = bmesh.utils.edge_split(e, a, t)
            nv.co = pos
            val[nv] = 0.0; zero.add(nv); nsplit += 1
    nface = 0; odd = 0
    for fc in list(bm.faces):
        vs = list(fc.verts)
        zs = [v for v in vs if v in zero]
        if len(zs) < 2:
            continue
        if not (any(val[v] > 0 for v in vs) and any(val[v] < 0 for v in vs)):
            continue
        if len(zs) != 2:
            odd += 1
            continue
        a, b = zs
        if any(set(e.verts) == {a, b} for e in fc.edges):
            continue
        bmesh.utils.face_split(fc, a, b)
        nface += 1
    oncut.update(zero)
    print("CUT", name, "snapped", nsnap, "edges split", nsplit, "faces split", nface, "odd", odd)
    return val


G = shape.GROUPS
for g in G[1:]:
    def fx(P, g=g):
        gd = shape.group_dist(P)
        others = np.min([gd[h] for h in G if h != g], 0)
        return gd[g] - others
    cut_by(fx, name=g)

pc, pn = Vector(spec.LIP_PLANE[0]), Vector(spec.LIP_PLANE[1]).normalized()
hy = spec.HINGE_Y


def lip(P):
    return (P - np.array(pc[:])) @ np.array(pn[:])


cut_by(lambda P: np.maximum(lip(P), P[:, 1] - hy), zone=lambda p: abs(p.x) < 0.045 and p.y < -0.10 and p.z > 0.075,
       name="jaw")

# ---- label faces: by the parts of their vertices that are off the cut lines
bm.verts.index_update(); bm.faces.index_update()
bm.faces.ensure_lookup_table(); bm.verts.ensure_lookup_table()
vco = np.array([v.co[:] for v in bm.verts])
gd = shape.group_dist(vco)
vlab = np.array(G)[np.argmin(np.stack([gd[g] for g in G], 1), 1)]
cen = np.array([f.calc_center_median()[:] for f in bm.faces])
gdc = shape.group_dist(cen)
clab = np.array(G)[np.argmin(np.stack([gdc[g] for g in G], 1), 1)]
pl = bm.faces.layers.int.new("part"); jl = bm.faces.layers.int.new("jaw"); cl = bm.faces.layers.int.new("cap")
PI = {n: i for i, n in enumerate(spec.PARTS)}
for f in bm.faces:
    labs = [vlab[v.index] for v in f.verts if v not in oncut]
    if labs:
        k = max(set(labs), key=labs.count)
    else:
        k = clab[f.index]
    c = cen[f.index]
    if k == "head" and c[1] < hy and lip(c[None])[0] < 0 and abs(c[0]) < 0.045:
        f[jl] = 1
        k = "jaw"
    f[pl] = PI[k]
cnt = {}
for f in bm.faces:
    cnt[spec.PARTS[f[pl]]] = cnt.get(spec.PARTS[f[pl]], 0) + 1
print("PART faces", cnt)

# ---- the jaw free, and caps over both mouth holes
cut = [e for e in bm.edges if len(e.link_faces) == 2 and (e.link_faces[0][jl] != e.link_faces[1][jl])]
bmesh.ops.split_edges(bm, edges=cut)
bnd = [e for e in bm.edges if e.is_boundary]
seen = set(); loops = []
for e0 in bnd:
    if e0 in seen:
        continue
    loop = [e0]; seen.add(e0)
    v = e0.verts[1]
    while True:
        nxt = [e for e in v.link_edges if e.is_boundary and e not in seen]
        if not nxt:
            break
        e = nxt[0]; seen.add(e); loop.append(e); v = e.other_vert(v)
    loops.append(loop)
for loop in loops:
    is_jaw = loop[0].link_faces[0][jl] == 1
    vs = []
    v = loop[0].verts[0]
    for e in loop:
        vs.append(v); v = e.other_vert(v)
    c = sum((x.co for x in vs), Vector()) / len(vs)
    cv = bm.verts.new(c)
    for a, b in zip(vs, vs[1:] + vs[:1]):
        f = bm.faces.new((a, b, cv))
        f[cl] = 1 if is_jaw else 2
        f[jl] = 1 if is_jaw else 0
        f[pl] = PI["jaw"] if is_jaw else PI["head"]
    print("CAP", "jaw" if is_jaw else "head", len(vs), "edges")
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
bm.to_mesh(low.data); bm.free()
low.data.update()
print("LOW tris", len(low.data.polygons), "verts", len(low.data.vertices))

# ---- face points on the surface
bvh = BVHTree.FromObject(low, bpy.context.evaluated_depsgraph_get())


def snap(p):
    return np.array(bvh.find_nearest(Vector(p))[0][:])


mask_fields.NOSE = snap(spec.NOSE)
mask_fields.MOUTH = [snap(p) for p in spec.MOUTH]
mask_fields.MOUTH[0][0] = mask_fields.MOUTH[1][0] = 0.0
print("SNAP nose", mask_fields.NOSE.round(4), "mouth", [p.round(4) for p in mask_fields.MOUTH])
low["face_points"] = str({"nose": mask_fields.NOSE.tolist(), "mouth": [p.tolist() for p in mask_fields.MOUTH]})

# ---------------------------------------------------------------- UVs
activate(low)
bpy.ops.object.mode_set(mode='EDIT')
ebm = bmesh.from_edit_mesh(low.data)
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
for f in ebm.faces:
    c = f.calc_center_median()
    f.select_set(f[pl_e] == PI["head"] and f[cap_e] == 0 and c.y < -0.106)
# the face island: a spherical projection from the middle of the skull (the front of the head is star-shaped from
# there, so the map is one to one; a conformal unwrap of this cap blows up the snout)
uvk = ebm.loops.layers.uv.verify()
SC = Vector((0, -0.119, 0.127))
for f in ebm.faces:
    if f.select:
        for lp in f.loops:
            d = (lp.vert.co - SC).normalized()
            lp[uvk].uv = (0.5 + math.atan2(d.x, -d.y) * 0.08, 0.5 + math.asin(max(-1, min(1, d.z))) * 0.08)
bmesh.update_edit_mesh(low.data)
bpy.ops.mesh.hide(unselected=False)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.mesh.reveal(select=True)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.average_islands_scale()
bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- colour and mask, texel by texel
me = low.data
uvl = me.uv_layers.active.data
vco = np.array([v.co[:] for v in me.vertices]); vn = np.array([v.normal[:] for v in me.vertices])
partA = np.array([d.value for d in me.attributes["part"].data]); capA = np.array([d.value for d in me.attributes["cap"].data])
PIX, PP, NN, PART, CAPS = [], [], [], [], []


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


nsliver = 0
for p in me.polygons:
    vs = list(p.vertices)
    t = np.array([uvl[li].uv[:] for li in p.loop_indices]) * TEX
    idx, w = tri_texels(t)
    if idx is None or not len(idx):
        # a sliver in UV space covers no texel centre: paint the texel under its centroid
        cx, cy = np.clip(np.floor(t.mean(0)).astype(int), 0, TEX - 1)
        idx, w = np.array([cy * TEX + cx]), np.full((1, 3), 1 / 3)
        nsliver += 1
    PIX.append(idx); PP.append(w @ vco[vs]); NN.append(w @ vn[vs])
    PART.append(np.full(len(idx), spec.PARTS[partA[p.index]], dtype=object)); CAPS.append(np.full(len(idx), capA[p.index]))
print("UV slivers", nsliver)
PIX = np.concatenate(PIX); PP = np.concatenate(PP); NN = np.concatenate(NN)
NN /= np.maximum(np.linalg.norm(NN, axis=1, keepdims=True), 1e-9)
PART = np.concatenate(PART).astype(str); CAPS = np.concatenate(CAPS)
R, Gr, Bv = mask_fields.fields(PP, NN, PART, CAPS)
COL = mask_fields.colour(PP, NN, PART, CAPS, R, Gr, Bv)
R8 = np.zeros(TEX * TEX); G8 = np.zeros(TEX * TEX); B8 = np.zeros(TEX * TEX); FILL = np.zeros(TEX * TEX, bool)
C8 = np.zeros((TEX * TEX, 3))
R8[PIX] = R; G8[PIX] = Gr; B8[PIX] = np.round(Bv * 3) / 3; FILL[PIX] = True; C8[PIX] = COL
R8, G8, B8, FILL = [a.reshape(TEX, TEX) for a in (R8, G8, B8, FILL)]
C8 = C8.reshape(TEX, TEX, 3)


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
            C8[y, x] = mask_fields.GREY
    print("MASK", name, "regions", len(regs), "kept", [len(r) for r in regs[:keep]], "dropped", [len(r) for r in regs[keep:]])
# grow every island by a few texels so filtering at island edges finds the same values
for _ in range(12):
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nF = np.roll(FILL, (dy, dx), (0, 1))
        grow = ~FILL & nF
        for A in (R8, G8, B8):
            A[grow] = np.roll(A, (dy, dx), (0, 1))[grow]
        C8[grow] = np.roll(C8, (dy, dx), (0, 1))[grow]
        FILL = FILL | grow
im = bpy.data.images.new("squirrel_base", TEX, TEX, alpha=False, float_buffer=True)
mim = bpy.data.images.new("squirrel_mask", TEX, TEX, alpha=False, float_buffer=True)
mim.colorspace_settings.name = "Non-Color"
base = np.ones((TEX, TEX, 4), np.float32); base[..., :3] = C8
mpx = np.ones((TEX, TEX, 4), np.float32); mpx[..., 0] = R8; mpx[..., 1] = G8; mpx[..., 2] = B8
im.pixels.foreach_set(base.ravel()); mim.pixels.foreach_set(mpx.ravel())
for imx in (im, mim):
    # 8-bit PNG through the render settings (a float image's own save writes 16 bits); Standard view, no look
    st = sc.render.image_settings
    st.file_format = 'PNG'; st.color_mode = 'RGB'; st.color_depth = '8'; st.compression = 90
    sc.display_settings.display_device = 'sRGB'
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    sc.view_settings.exposure = 0; sc.view_settings.gamma = 1
    imx.save_render(os.path.join(WORK, imx.name + ".png"), scene=sc)
    imx.use_fake_user = True

# a plain material with the colour, for looks in later steps
mat = bpy.data.materials.new("squirrel"); mat.use_nodes = True
tx = mat.node_tree.nodes.new("ShaderNodeTexImage")
tx.image = bpy.data.images.load(os.path.join(WORK, "squirrel_base.png"))
mat.node_tree.links.new(tx.outputs["Color"], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
mat.node_tree.nodes.active = tx
low.data.materials.append(mat)
for p in low.data.polygons:
    p.use_smooth = True
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
print("SAVED mesh.blend")
for lv in (1.0, 2 / 3, 1 / 3):
    sel = np.abs(np.round(Bv * 3) / 3 - lv) < 0.01
    print("DEBUG blue", round(lv, 2), int(sel.sum()), {p: int((PART[sel] == p).sum()) for p in set(PART[sel])})
