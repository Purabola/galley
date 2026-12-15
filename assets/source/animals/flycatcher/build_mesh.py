"""Step 2 of the flycatcher: from work/prep.blend build the game mesh.

- wings decimated (the source's wings are 12,400 triangles of the 15,700), the body kept as it is
- the bill cut along the gape into the upper mandible (head) and the lower mandible (jaw), mouth caps closed
- part borders cut along planes (head, tail, legs), the leg holes closed, the crest added to the head
- new UVs, the face (eyes, nostril, gape) on an island of its own at twice the texel density
- baseColor (white), the rufous variant and the mask painted texel by texel from paint.py
Writes work/mesh.blend and work/flycatcher_base.png, flycatcher_rufous.png, flycatcher_mask.png.
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib, spec, paint
importlib.reload(spec); importlib.reload(paint)

WING_TRIS = 1800        # both wings
TEX = 1024
FACE_SCALE = 2.0        # texel density of the face island against the rest
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "prep.blend"))
sc = bpy.context.scene
body = bpy.data.objects["fc_body"]
wings = bpy.data.objects["fc_wings"]
PI = {n: i for i, n in enumerate(spec.PARTS)}


def activate(ob, select=()):
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in select:
        o.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def tris(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


# ---------------------------------------------------------------- wings: decimate, tag left and right
for ob in (body, wings):
    while ob.data.uv_layers:
        ob.data.uv_layers.remove(ob.data.uv_layers[0])
    ob.data.materials.clear()
activate(wings)
m = wings.modifiers.new("dec", 'DECIMATE'); m.decimate_type = 'COLLAPSE'; m.ratio = WING_TRIS / tris(wings)
m.use_symmetry = True; m.symmetry_axis = 'X'; m.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier="dec")
bm = bmesh.new(); bm.from_mesh(wings.data)
pl = bm.faces.layers.int.new("part"); bm.faces.layers.int.new("cap"); bm.faces.layers.int.new("crest")
for f in bm.faces:
    f[pl] = PI["wing.L"] if f.calc_center_median().x > 0 else PI["wing.R"]
bm.to_mesh(wings.data); bm.free()
print("WINGS tris", tris(wings))

# ---------------------------------------------------------------- body: bill, part borders, crest
bm = bmesh.new(); bm.from_mesh(body.data)
pl = bm.faces.layers.int.new("part"); capl = bm.faces.layers.int.new("cap"); crl = bm.faces.layers.int.new("crest")
gc, gn = Vector(spec.GAPE_PLANE[0]), Vector(spec.GAPE_PLANE[1]).normalized()
hy = spec.HINGE_Y


def above_gape(p):
    return (p - gc).dot(gn)


def zone_cut(co_, no_, zone_fn):
    zone = [f for f in bm.faces if any(zone_fn(v.co) for v in f.verts)]
    geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(co_), plane_no=Vector(no_).normalized(), dist=1e-6)


zone_cut(gc, gn, lambda p: p.y < hy + 0.002 and abs(p.x) < 0.012 and 0.100 < p.z < 0.130)
zone_cut((0, hy, 0), (0, 1, 0), lambda p: abs(p.y - hy) < 0.004 and above_gape(p) < 0.0005 and abs(p.x) < 0.013 and p.z > 0.100)
bm.faces.ensure_lookup_table()


def is_jaw(f):
    c = f.calc_center_median()
    return c.y < hy and above_gape(c) < 0 and c.z > 0.100 and abs(c.x) < 0.013


jaw_faces = {f for f in bm.faces if is_jaw(f)}
cut = [e for e in bm.edges if len(e.link_faces) == 2 and ((e.link_faces[0] in jaw_faces) != (e.link_faces[1] in jaw_faces))]
bmesh.ops.split_edges(bm, edges=cut)
for piece_is_jaw in (True, False):
    bnd = [e for e in bm.edges if e.is_boundary and ((e.link_faces[0] in jaw_faces) == piece_is_jaw)
           and e.verts[0].co.y < hy + 0.003]
    vs = {v for e in bnd for v in e.verts}
    corners = [v for v in vs if abs(above_gape(v.co)) < 1e-5 and abs(v.co.y - hy) < 1e-5]
    corners.sort(key=lambda v: v.co.x)
    print("CAPS", "jaw" if piece_is_jaw else "head", len(corners), "corners", len(bnd), "edges")
    if len(corners) >= 2:
        a, b = corners[0], corners[-1]
        mid = bmesh.ops.create_vert(bm, co=(a.co + b.co) / 2)["vert"][0]
        e1 = bm.edges.new((a, mid)); e2 = bm.edges.new((mid, b))
        loopA = [e for e in bnd if all(abs(above_gape(v.co)) < 1e-5 for v in e.verts)] + [e1, e2]
        loopB = [e for e in bnd if all(abs(v.co.y - hy) < 1e-5 for v in e.verts)] + [e1, e2]
        for lp in (loopA, loopB):
            r = bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=lp)
            for f in r["geom"]:
                if isinstance(f, bmesh.types.BMFace):
                    f[capl] = 1 if piece_is_jaw else 2
                    if piece_is_jaw:
                        jaw_faces.add(f)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
for f in bm.faces:
    f[pl] = PI["jaw"] if (f in jaw_faces) else PI["body"]
print("JAW faces", len(jaw_faces))


def side(pl_):
    c, n = Vector(pl_[0]), Vector(pl_[1]).normalized()
    return lambda p: (p - c).dot(n)


H = side(spec.HEAD_PLANE)
zone_cut(spec.HEAD_PLANE[0], spec.HEAD_PLANE[1], lambda p: abs(H(p)) < 0.006 and p.y > -0.081)
zone_cut((0, spec.TAIL_PLANE_Y, 0), (0, 1, 0), lambda p: abs(p.y - spec.TAIL_PLANE_Y) < 0.006 and p.z > 0.075)
legzone = lambda p: p.z < 0.053 and abs(p.x) < 0.026 and -0.012 < p.y < 0.06
zone_cut((0, 0, spec.LEG_CUT_Z), (0, 0, 1), legzone)
for f in bm.faces:
    if f[pl] == PI["jaw"] or f[capl]:
        if f[capl] == 2:
            f[pl] = PI["head"]
        continue
    c = f.calc_center_median()
    if c.z < spec.LEG_CUT_Z and legzone(c):
        f[pl] = PI["leg.BL"] if c.x > 0 else PI["leg.BR"]
    elif H(c) < 0:
        f[pl] = PI["head"]
    elif c.y > spec.TAIL_PLANE_Y:
        f[pl] = PI["tail"]
    else:
        f[pl] = PI["body"]
# close the leg holes: split the leg tubes off the belly and fill both openings
legs = {f for f in bm.faces if f[pl] in (PI["leg.BL"], PI["leg.BR"])}
seam = [e for e in bm.edges if len(e.link_faces) == 2 and ((e.link_faces[0] in legs) != (e.link_faces[1] in legs))]
bmesh.ops.split_edges(bm, edges=seam)
holes = [e for e in bm.edges if e.is_boundary]          # the mouth is closed already: only the leg seams are open
r = bmesh.ops.holes_fill(bm, edges=holes, sides=64)
for f in r["faces"]:
    nb = [g for e in f.edges for g in e.link_faces if g is not f]
    f[pl] = nb[0][pl] if nb else PI["body"]
print("LEG holes filled", len(r["faces"]))

# the crest: a closed tuft, its root sunk in the crown
SEG = 10
rings = []
pts = [Vector(p) for p, _, _ in spec.CREST]
for i, (p, w, h) in enumerate(spec.CREST):
    c = Vector(p)
    t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
    u = t.cross(Vector((1, 0, 0))).normalized()
    if u.z < 0:
        u = -u
    if w == 0:
        rings.append([bm.verts.new(c)])
        continue
    rings.append([bm.verts.new(c + Vector((w * math.cos(2 * math.pi * k / SEG), 0, 0)) + u * h * math.sin(2 * math.pi * k / SEG))
                  for k in range(SEG)])
new_faces = []
front = bm.verts.new(pts[0] + (pts[0] - pts[1]).normalized() * 0.002)
for k in range(SEG):
    new_faces.append(bm.faces.new((front, rings[0][(k + 1) % SEG], rings[0][k])))
for a, b in zip(rings, rings[1:]):
    for k in range(SEG):
        if len(b) == 1:
            new_faces.append(bm.faces.new((a[k], a[(k + 1) % SEG], b[0])))
        else:
            new_faces.append(bm.faces.new((a[k], a[(k + 1) % SEG], b[(k + 1) % SEG], b[k])))
for f in new_faces:
    f[pl] = PI["head"]; f[crl] = 1
bmesh.ops.recalc_face_normals(bm, faces=new_faces)
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bm.to_mesh(body.data); bm.free()
body.data.update()

# ---------------------------------------------------------------- one mesh
activate(body, select=[wings])
bpy.ops.object.join()
low = bpy.context.object
low.name = low.data.name = "fc_low"
cnt = {}
pa = [d.value for d in low.data.attributes["part"].data]
for v in pa:
    cnt[spec.PARTS[v]] = cnt.get(spec.PARTS[v], 0) + 1
print("PART tris", cnt, "total", tris(low), "verts", len(low.data.vertices))

# ---------------------------------------------------------------- UVs
# The face (eyes, nostril, gape line) gets one island of its own, so each feature is one region in the mask. A
# conformal unwrap squeezes the bill (a cone sticking out of the face) to a sliver, so the face is projected from
# the middle of the head instead: azimuthal about the bill's axis, the radius stretched over the bill.
HEAD_C = Vector((0.0, -0.058, 0.120))
FWD = Vector((0.0, -1.0, -0.02)).normalized()


def face_uv(p):
    d = (p - HEAD_C).normalized()
    th = math.acos(max(-1.0, min(1.0, d.dot(FWD))))
    side = Vector((1, 0, 0)); up = FWD.cross(side).normalized()
    if up.z < 0:
        up = -up
    psi = math.atan2(d.dot(up), d.dot(side))
    r = 3.0 * th if th < 0.30 else 0.9 + (th - 0.30)       # the bill (theta under 0.3) gets 3x the radius
    return Vector((r * math.cos(psi), r * math.sin(psi)))


def in_face(f, pe, ce, cre):
    return f[pe] == PI["head"] and f[ce] == 0 and f[cre] == 0 and f.calc_center_median().y < -0.050


activate(low)
bpy.ops.object.mode_set(mode='EDIT')
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.uv.average_islands_scale()
ebm = bmesh.from_edit_mesh(low.data)
pe, ce, cre = (ebm.faces.layers.int.get(n) for n in ("part", "cap", "crest"))
uvl = ebm.loops.layers.uv.active


def uv_area(f):
    a, b, c = (l[uvl].uv for l in f.loops[:3])
    return abs((b - a).cross(c - a)) / 2


face = [f for f in ebm.faces if in_face(f, pe, ce, cre)]
rest = [f for f in ebm.faces if not in_face(f, pe, ce, cre)]
k_rest = sum(uv_area(f) for f in rest) / sum(f.calc_area() for f in rest)
for f in face:
    for l in f.loops:
        l[uvl].uv = face_uv(l.vert.co)
k_face = sum(uv_area(f) for f in face) / sum(f.calc_area() for f in face)
s_ = FACE_SCALE * math.sqrt(k_rest / k_face)
for f in face:
    for l in f.loops:
        l[uvl].uv = l[uvl].uv * s_ + Vector((0.5, 0.5))
flipped = sum(1 for f in face if ((f.loops[1][uvl].uv - f.loops[0][uvl].uv).cross(f.loops[2][uvl].uv - f.loops[0][uvl].uv) < 0)
              != ((face[0].loops[1][uvl].uv - face[0].loops[0][uvl].uv).cross(face[0].loops[2][uvl].uv - face[0].loops[0][uvl].uv) < 0))
print("FACE island faces", len(face), "flipped", flipped)
bmesh.update_edit_mesh(low.data)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.pack_islands(margin=0.006, rotate=True)
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- paint, texel by texel
me = low.data
uvd = me.uv_layers.active.data
vco = np.array([v.co[:] for v in me.vertices]); vn = np.array([v.normal[:] for v in me.vertices])
partA = np.array([d.value for d in me.attributes["part"].data])
capA = np.array([d.value for d in me.attributes["cap"].data])
crA = np.array([d.value for d in me.attributes["crest"].data])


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


PIX, PP, NN, PART, CAP, CR = [], [], [], [], [], []
for p in me.polygons:
    vs = list(p.vertices)
    t = np.array([uvd[li].uv[:] for li in p.loop_indices]) * TEX
    idx, w = tri_texels(t)
    if idx is None or not len(idx):
        continue
    # flat face normal for caps and the crest (their vertex normals are shared with nothing), smooth elsewhere
    PIX.append(idx); PP.append(w @ vco[vs]); NN.append(w @ vn[vs])
    PART.append(np.full(len(idx), spec.PARTS[partA[p.index]], dtype=object))
    CAP.append(np.full(len(idx), capA[p.index])); CR.append(np.full(len(idx), crA[p.index]))
cover = np.bincount(np.concatenate(PIX), minlength=TEX * TEX)
print("UV texels covered twice or more:", int((cover > 1).sum()), "of", int((cover > 0).sum()))
PIX = np.concatenate(PIX); PP = np.concatenate(PP); NN = np.concatenate(NN)
NN /= np.maximum(np.linalg.norm(NN, axis=1, keepdims=True), 1e-9)
PART = np.concatenate(PART).astype(str); CAP = np.concatenate(CAP); CR = np.concatenate(CR)
base, ruf, R, G, Bv = paint.fields(PP, NN, PART, CAP, CR)
IMG = {k: np.zeros((TEX * TEX, 3)) for k in ("base", "ruf", "mask")}
FILL = np.zeros(TEX * TEX, bool)
IMG["base"][PIX] = base; IMG["ruf"][PIX] = ruf
IMG["mask"][PIX] = np.stack([R, G, np.round(Bv * 3) / 3], 1)
FILL[PIX] = True
IMG = {k: v.reshape(TEX, TEX, 3) for k, v in IMG.items()}
FILL = FILL.reshape(TEX, TEX)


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


B8 = IMG["mask"][..., 2]
for level, keep, name in ((1.0, 2, "eye"), (2 / 3, 1, "nose"), (1 / 3, 1, "mouth")):
    regs = regions(np.abs(B8 - level) < 0.01)
    for reg in regs[keep:]:
        for (y, x) in reg:
            B8[y, x] = 0
    print("MASK", name, "regions", len(regs), "kept", [len(r) for r in regs[:keep]], "dropped", [len(r) for r in regs[keep:]])
# grow every island so filtering at island edges finds the same values
for _ in range(8):
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nF = np.roll(FILL, (dy, dx), (0, 1))
        grow = ~FILL & nF
        for A in IMG.values():
            A[grow] = np.roll(A, (dy, dx), (0, 1))[grow]
        FILL = FILL | grow


def lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


st = sc.render.image_settings
st.file_format = 'PNG'; st.color_mode = 'RGB'; st.color_depth = '8'; st.compression = 90
sc.display_settings.display_device = 'sRGB'
sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
sc.view_settings.exposure = 0; sc.view_settings.gamma = 1
for key, name, data in (("base", "flycatcher_base", True), ("ruf", "flycatcher_rufous", True), ("mask", "flycatcher_mask", False)):
    im = bpy.data.images.new(name, TEX, TEX, alpha=False, float_buffer=True)
    if not data:
        im.colorspace_settings.name = "Non-Color"
    px = np.ones((TEX, TEX, 4), np.float32)
    px[..., :3] = lin(IMG[key]) if data else IMG[key]
    im.pixels.foreach_set(px.ravel())
    im.save_render(os.path.join(WORK, name + ".png"), scene=sc)
    bpy.data.images.remove(im)
    print("SAVED", name)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
print("SAVED mesh.blend")
