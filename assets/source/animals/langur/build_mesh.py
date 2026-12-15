"""Step 2 of the langur: from work/shape.blend build the game mesh.

The closed surface from build_shape.py is decimated to about 5,600 triangles (mirrored), the jaw is cut free with
closed mouth caps, the part borders are cut along planes so each outline is a clean line, then every face is tagged
with its part. The face gets a UV island of its own; the rest is smart-projected. Colour and mask are painted texel by
texel from mask_fields.py (no bake: the langur's colours are flat by design).
Writes work/mesh.blend, work/langur_base.png, work/langur_mask.png.
"""
import bpy, bmesh, math, os, sys, importlib
import numpy as np
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec, mask_fields
importlib.reload(spec); importlib.reload(mask_fields)

TARGET_TRIS = 5600
TEX = 2048
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "shape.blend"))
sc = bpy.context.scene
src = bpy.data.objects["langur_high"]


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


# ---------------------------------------------------------------- decimate
low = src.copy(); low.data = src.data.copy(); low.name = low.data.name = "langur_low"
sc.collection.objects.link(low)
bpy.data.objects.remove(src)
activate(low)
tris0 = sum(len(p.vertices) - 2 for p in low.data.polygons)
m = low.modifiers.new("dec", 'DECIMATE'); m.decimate_type = 'COLLAPSE'; m.ratio = TARGET_TRIS / tris0
m.use_symmetry = True; m.symmetry_axis = 'X'; m.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier="dec")
print("DECIMATED", sum(len(p.vertices) - 2 for p in low.data.polygons))

bm = bmesh.new(); bm.from_mesh(low.data)
cap_layer = bm.faces.layers.int.new("cap")


def N(v):
    return Vector(v).normalized()


def side(co_, no_):
    c, n = Vector(co_), N(no_)
    return lambda p: (p - c).dot(n)


def cut(co_, no_, zone_fn):
    zone = [f for f in bm.faces if any(zone_fn(v.co) for v in f.verts)]
    geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(co_), plane_no=N(no_), dist=1e-5)


# ---------------------------------------------------------------- jaw and mouth caps
pc, pn = Vector(spec.LIP_PLANE[0]), N(spec.LIP_PLANE[1])
hy = spec.HINGE_Y


def below_lip(v):
    return (v - pc).dot(pn)


JAW_X = 0.12
cut(pc, pn, lambda p: p.y < hy + 0.03 and 0.38 < p.z < 0.52 and abs(p.x) < JAW_X + 0.02)
cut((0, hy, 0), (0, 1, 0), lambda p: abs(p.y - hy) < 0.04 and below_lip(p) < 0.02 and p.z > 0.38 and abs(p.x) < JAW_X + 0.02)
bm.faces.ensure_lookup_table()


def is_jaw(f):
    c = f.calc_center_median()
    return c.y < hy and below_lip(c) < 0 and c.z > 0.38 and abs(c.x) < JAW_X


jaw_faces = {f for f in bm.faces if is_jaw(f)}
border = [e for e in bm.edges if len(e.link_faces) == 2 and ((e.link_faces[0] in jaw_faces) != (e.link_faces[1] in jaw_faces))]
bmesh.ops.split_edges(bm, edges=border)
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
    print("CAPS", "jaw" if piece_is_jaw else "head", len(corners), "corners", len(bnd), "boundary edges")
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
jl = bm.faces.layers.int.new("jaw")
for f in bm.faces:
    if f[cap_layer] == 1 or (f[cap_layer] == 0 and is_jaw(f)):
        f[jl] = 1

# ---------------------------------------------------------------- part borders


def chain(names):
    return [Vector(spec.BONES[n][0]) for n in names] + [Vector(spec.BONES[names[-1]][1])]


def chain_dist(p, pts):
    best = 9.0
    for a, b in zip(pts, pts[1:]):
        d = b - a
        k = max(0.0, min(1.0, (p - a).dot(d) / d.length_squared))
        best = min(best, (p - a - d * k).length)
    return best


CUTS = {}
for s, sx in (("L", 1), ("R", -1)):
    arm = chain([f"leg.F{s}.1", f"leg.F{s}.2", f"leg.F{s}.3"])
    leg = chain([f"leg.B{s}.0", f"leg.B{s}.1", f"leg.B{s}.2", f"leg.B{s}.3"])
    CUTS[s] = dict(
        arm=arm, leg=leg,
        AP=((sx * 0.082, -0.29, 0.372), (sx * 0.55, 0, -0.85)), AX=((sx * 0.03, 0, 0), (sx, 0, 0)),
        LP=((sx * 0.07, 0.0, 0.382), (sx * 0.6, 0.15, -0.78)), LX=((sx * 0.015, 0, 0), (sx, 0, 0)),
        EP=((sx * 0.0705 * spec.HEAD_SCALE, 0, 0), (sx, 0, 0)), EC=Vector(spec.GROUPS[f"ear.{s}"][1][0][1]))
ARM_R, LEG_R = 0.085, 0.095
X_CUT_Z = 0.32          # the midline cuts (chest, groin) only matter above this height; below it a limb is a limb
head_pl = ((0, -0.40, 0.49), (0, 0.6, -0.8))
t0 = Vector(spec.TP[0]); t1 = Vector(spec.TP[1]); tdir = (t1 - t0).normalized()
tail_pl = (t0 + tdir * 0.048, tdir)
tail_pts = [Vector(p) for p in spec.TP]
H, TPL = side(*head_pl), side(*tail_pl)

cut(*head_pl, lambda p: -0.54 < p.y < -0.33 and p.z > 0.38 and not (p.y < hy and below_lip(p) < 0.005))
cut(*tail_pl, lambda p: p.y > 0.05 and chain_dist(p, tail_pts) < 0.05)
for s, sx in (("L", 1), ("R", -1)):
    C = CUTS[s]
    AP, AX, LP, LX, EP = (side(*C[k]) for k in ("AP", "AX", "LP", "LX", "EP"))
    cut(*C["EP"], lambda p, C=C: (p - C["EC"]).length < 0.054)
    cut(*C["AP"], lambda p, C=C, AX=AX: chain_dist(p, C["arm"]) < ARM_R + 0.01 and AX(p) > -0.01 and p.z > 0.25)
    cut(*C["AX"], lambda p, C=C, AP=AP: chain_dist(p, C["arm"]) < ARM_R + 0.01 and AP(p) > -0.01 and p.z > X_CUT_Z - 0.02)
    cut(*C["LP"], lambda p, C=C, LX=LX: chain_dist(p, C["leg"]) < LEG_R + 0.01 and LX(p) > -0.01 and p.z > 0.25)
    cut(*C["LX"], lambda p, C=C, LP=LP: chain_dist(p, C["leg"]) < LEG_R + 0.01 and LP(p) > -0.01 and p.z > X_CUT_Z - 0.02)
    C.update(APf=AP, AXf=AX, LPf=LP, LXf=LX, EPf=EP)

pl = bm.faces.layers.int.new("part")
PI = {n: i for i, n in enumerate(spec.PARTS)}
for f in bm.faces:
    c = f.calc_center_median()
    sname = "L" if c.x > 0 else "R"
    C = CUTS[sname]
    if f[jl]:
        k = "jaw"
    elif f[cap_layer] == 2:
        k = "head"
    elif C["EPf"](c) > 0 and (c - C["EC"]).length < 0.048 and c.z > 0.505:
        k = "ear." + sname
    elif H(c) < 0 and c.y < -0.33 and c.z > 0.38:
        k = "head"
    elif TPL(c) > 0 and chain_dist(c, tail_pts) < 0.04:
        k = "tail"
    elif C["APf"](c) > 0 and (C["AXf"](c) > 0 or c.z < X_CUT_Z) and chain_dist(c, C["arm"]) < ARM_R:
        k = "leg.F" + sname
    elif C["LPf"](c) > 0 and (C["LXf"](c) > 0 or c.z < X_CUT_Z) and chain_dist(c, C["leg"]) < LEG_R:
        k = "leg.B" + sname
    else:
        k = "body"
    f[pl] = PI[k]

# islands: a small patch of one part inside another becomes the part around it
bm.faces.ensure_lookup_table()
for it in range(3):
    seen = set(); moved = 0
    for f0 in bm.faces:
        if f0.index in seen:
            continue
        comp = [f0]; seen.add(f0.index); stack = [f0]
        while stack:
            f = stack.pop()
            for e in f.edges:
                for g in e.link_faces:
                    if g.index not in seen and g[pl] == f0[pl]:
                        seen.add(g.index); comp.append(g); stack.append(g)
        if len(comp) < 25 and f0[cap_layer] == 0:
            nb = {}
            for f in comp:
                for e in f.edges:
                    for g in e.link_faces:
                        if g[pl] != f0[pl]:
                            nb[g[pl]] = nb.get(g[pl], 0) + 1
            if nb and not any(f[jl] for f in comp):
                new = max(nb, key=nb.get)
                for f in comp:
                    f[pl] = new
                moved += len(comp)
    print("ISLANDS pass", it, "faces moved", moved)
cnt = {}
for f in bm.faces:
    cnt[spec.PARTS[f[pl]]] = cnt.get(spec.PARTS[f[pl]], 0) + 1
print("PART faces", cnt)
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bm.to_mesh(low.data); bm.free()
low.data.update()
print("LOW tris", len(low.data.polygons), "verts", len(low.data.vertices))

# ---------------------------------------------------------------- UVs: the face is one island of its own
# The mouth caps are unwrapped on their own too (smart project let them overlap the crown), then the rest.
activate(low)
bpy.ops.object.mode_set(mode='EDIT')
ebm = bmesh.from_edit_mesh(low.data)
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
face_y = spec.hs((0, -0.495, 0))[1]
for pick in ("caps", "face"):
    for f in ebm.faces:
        if f.hide:
            continue
        c = f.calc_center_median()
        if pick == "caps":
            f.select_set(f[cap_e] != 0)
        else:
            f.select_set(f[pl_e] == PI["head"] and f[cap_e] == 0 and c.y < face_y and f.normal.y < 0.2)
    bmesh.update_edit_mesh(low.data)
    bpy.ops.uv.unwrap(method='CONFORMAL', margin=0.002)
    bpy.ops.mesh.hide(unselected=False)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.mesh.reveal(select=True)
# faces the conformal unwrap collapsed (small pieces cut off by the jaw) get their own projection
ebm = bmesh.from_edit_mesh(low.data)
uvk = ebm.loops.layers.uv.active
nbad = 0
for f in ebm.faces:
    u = [l[uvk].uv for l in f.loops]
    a = abs((u[1] - u[0]).cross(u[2] - u[0])) if len(u) == 3 else 1
    bad = a < 1e-9 and f.calc_area() > 1e-8
    f.select_set(bad); nbad += bad
bmesh.update_edit_mesh(low.data)
print("UV collapsed faces re-projected:", nbad)
if nbad:
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.average_islands_scale()
bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- colour and mask, texel by texel
me = low.data
uvl = me.uv_layers.active.data
vco = np.array([v.co[:] for v in me.vertices]); vn = np.array([v.normal[:] for v in me.vertices])
partA = np.array([d.value for d in me.attributes["part"].data]); capA = np.array([d.value for d in me.attributes["cap"].data])
PIX, PP, NN, PART, CAP, FN = [], [], [], [], [], []


def tri_texels(t, pad=0.0):
    """Texels whose centres lie in the UV triangle t (pixels), or within pad pixels of it, with barycentric weights
    of the nearest point of the triangle."""
    x0, y0 = np.floor(t.min(0) - pad).astype(int); x1, y1 = np.ceil(t.max(0) + pad).astype(int)
    gx, gy = np.meshgrid(np.arange(max(x0, 0), min(x1 + 1, TEX)), np.arange(max(y0, 0), min(y1 + 1, TEX)))
    q = np.stack([gx.ravel() + 0.5, gy.ravel() + 0.5], 1)
    a, b, c = t
    den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
    if pad == 0.0:
        if abs(den) < 1e-12:
            return None, None
        w0 = ((b[1] - c[1]) * (q[:, 0] - c[0]) + (c[0] - b[0]) * (q[:, 1] - c[1])) / den
        w1 = ((c[1] - a[1]) * (q[:, 0] - c[0]) + (a[0] - c[0]) * (q[:, 1] - c[1])) / den
        w = np.stack([w0, w1, 1 - w0 - w1], 1)
        ins = (w >= -1e-6).all(1)
        return gy.ravel()[ins] * TEX + gx.ravel()[ins], w[ins]
    # padded: distance to each edge, weights of the nearest point on the nearest edge
    best = np.full(len(q), 9e9); W = np.zeros((len(q), 3))
    for i, j in ((0, 1), (1, 2), (2, 0)):
        p0, p1 = t[i], t[j]; d = p1 - p0; L2 = max(d @ d, 1e-12)
        k = np.clip(((q - p0) @ d) / L2, 0, 1)
        dist = np.linalg.norm(q - (p0 + np.outer(k, d)), axis=1)
        take = dist < best
        best = np.where(take, dist, best)
        w = np.zeros((len(q), 3)); w[:, i] = 1 - k; w[:, j] = k
        W = np.where(take[:, None], w, W)
    ok = best <= pad
    return gy.ravel()[ok] * TEX + gx.ravel()[ok], W[ok]


for pad in (0.75, 0.0):
    for p in me.polygons:
        vs = list(p.vertices)
        t = np.array([uvl[li].uv[:] for li in p.loop_indices]) * TEX
        idx, w = tri_texels(t, pad)
        if idx is None or not len(idx):
            continue
        PIX.append(idx); PP.append(w @ vco[vs]); NN.append(w @ vn[vs])
        PART.append(np.full(len(idx), spec.PARTS[partA[p.index]], dtype=object)); CAP.append(np.full(len(idx), capA[p.index]))
PIX = np.concatenate(PIX); PP = np.concatenate(PP); NN = np.concatenate(NN)
NN /= np.maximum(np.linalg.norm(NN, axis=1, keepdims=True), 1e-9)
PART = np.concatenate(PART).astype(str); CAP = np.concatenate(CAP)
R, G, Bv = mask_fields.fields(PP, NN, PART, CAP)
R8 = np.zeros(TEX * TEX); G8 = np.zeros(TEX * TEX); B8 = np.zeros(TEX * TEX); FILL = np.zeros(TEX * TEX, bool)
R8[PIX] = R; G8[PIX] = G; B8[PIX] = np.round(Bv * 3) / 3; FILL[PIX] = True
R8, G8, B8, FILL = [a.reshape(TEX, TEX) for a in (R8, G8, B8, FILL)]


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

# colour, from the same fields (B8 after clean-up, so a dropped speck is not painted)
Bt = B8.reshape(-1)[PIX]
COL = mask_fields.colour(PP, NN, PART, CAP, R, G, Bt)
base = np.zeros((TEX * TEX, 3), np.float32); base[PIX] = COL; base = base.reshape(TEX, TEX, 3)
# grow every island by a few texels so filtering at island edges finds the same values
for _ in range(12):
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nF = np.roll(FILL, (dy, dx), (0, 1))
        grow = ~FILL & nF
        for A in (R8, G8, B8):
            A[grow] = np.roll(A, (dy, dx), (0, 1))[grow]
        base[grow] = np.roll(base, (dy, dx), (0, 1))[grow]
        FILL = FILL | grow
print("MASK cover: red", round(float((R > 0.5).mean()), 3), "green", round(float((G > 0.5).mean()), 3))


def save8(name, px, data):
    im = bpy.data.images.new(name, TEX, TEX, alpha=False, float_buffer=True)
    im.colorspace_settings.name = "Non-Color" if data else "Linear Rec.709"
    a = np.ones((TEX, TEX, 4), np.float32); a[..., :3] = px
    im.pixels.foreach_set(a.ravel())
    st = sc.render.image_settings
    st.file_format = 'PNG'; st.color_mode = 'RGB'; st.color_depth = '8'; st.compression = 90
    sc.display_settings.display_device = 'sRGB'
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    sc.view_settings.exposure = 0; sc.view_settings.gamma = 1
    im.save_render(os.path.join(WORK, name + ".png"), scene=sc)


# base is sRGB values: store them linear so the Standard view writes them back as given
lin = np.where(base <= 0.04045, base / 12.92, ((base + 0.055) / 1.055) ** 2.4)
save8("langur_base", lin, False)
save8("langur_mask", np.stack([R8, G8, B8], -1), True)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
print("SAVED mesh.blend")
