"""Step 2 of the tiger: from work/prep.blend build the game mesh.

- LOW: the prep mesh decimated to about 7,000 triangles, mirrored, a jaw cut free with closed mouth caps,
  a clean UV layout, skinned to the armature in spec.py, then split into the contract's parts.
- HIGH: the prep mesh, subdivided, carrying the original texture plus the fields for bold stripes (red),
  pale areas (green) and face features (blue). Both images are baked from HIGH into LOW's new UV layout.
- head.thread: whiskers as loose edges.
Writes work/mesh.blend and work/tiger_base.png, work/tiger_mask.png.
"""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib, spec
importlib.reload(spec)

TARGET_TRIS = 6000
TEX = 2048
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "prep.blend"))
sc = bpy.context.scene
src = bpy.data.objects["tiger_src"]


def activate(ob, select=()):
    bpy.ops.object.mode_set(mode='OBJECT') if bpy.context.object and bpy.context.object.mode != 'OBJECT' else None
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


# ---------------------------------------------------------------- HIGH: fields on a subdivided copy
high = dup(src, "tiger_high")
activate(high)
m = high.modifiers.new("sub", 'SUBSURF'); m.subdivision_type = 'SIMPLE'; m.levels = m.render_levels = 1
bpy.ops.object.modifier_apply(modifier="sub")
me = high.data
nv = len(me.vertices)
co = np.zeros(nv * 3, dtype=np.float32); me.vertices.foreach_get("co", co); co = co.reshape(-1, 3).astype(np.float64)
nrm = np.zeros(nv * 3, dtype=np.float32); me.vertices.foreach_get("normal", nrm); nrm = nrm.reshape(-1, 3).astype(np.float64)
X, Y, Z = co[:, 0], co[:, 1], co[:, 2]
AX = np.abs(X)
E = np.zeros(len(me.edges) * 2, dtype=np.int32); me.edges.foreach_get("vertices", E); E = E.reshape(-1, 2)


def blur(f, it, keep=0.5):
    f = f.astype(np.float64).copy()
    deg = np.zeros(nv); np.add.at(deg, E[:, 0], 1); np.add.at(deg, E[:, 1], 1)
    for _ in range(it):
        s = np.zeros_like(f)
        np.add.at(s, E[:, 0], f[E[:, 1]]); np.add.at(s, E[:, 1], f[E[:, 0]])
        f = keep * f + (1 - keep) * s / np.maximum(deg, 1)[:, None] if f.ndim == 2 else keep * f + (1 - keep) * s / np.maximum(deg, 1)
    return f


def seg_param(p, a, b):
    """t along segment a-b and distance from its line, for points p."""
    a = np.array(a); b = np.array(b); d = b - a; L = np.linalg.norm(d); d = d / L
    t = (p - a) @ d
    perp = p - a - np.outer(t, d)
    return t / L, np.linalg.norm(perp, axis=1), perp


def bone_seg(name):
    h, t, _, _ = spec.BONES[name]
    return h, t


# region tags from the bones (nearest bone segment, a cheap stand-in for weights)
names = [n for n in spec.BONES if n != "root"]
dist = np.full((nv, len(names)), 9.0)
for j, n in enumerate(names):
    a, b = bone_seg(n)
    t, d, _ = seg_param(co, a, b)
    tc = np.clip(t, 0, 1)
    pa = np.array(a) + np.outer(tc, np.array(b) - np.array(a))
    dist[:, j] = np.linalg.norm(co - pa, axis=1)
near = np.array(names)[dist.argmin(1)]
is_tail = np.char.startswith(near.astype(str), "tail")
is_head = np.isin(near, ["head", "jaw", "ear.L", "ear.R"]) | ((Y < -0.62) & (Z > 0.78))
is_leg_f = np.char.startswith(near.astype(str), "leg.F") & ~np.isin(near, ["leg.FL.0", "leg.FR.0"])
is_leg_b = np.char.startswith(near.astype(str), "leg.B")
is_thigh = np.isin(near, ["leg.BL.0", "leg.BR.0"])
is_torso = ~(is_tail | is_head | is_leg_f | is_leg_b)

# ---- red: bold stripes, as a signed field (metres inside the mark; negative outside)
red = np.full(nv, -1.0)


def mark(mask, f):
    global red
    red = np.where(mask, np.maximum(red, f), red)


# torso: bands around the body, a function of the angle phi down from the spine (0) to the belly (pi)
zc = 0.62 + 0.05 * np.clip((0.2 - Y) / 0.6, 0, 1)           # the body's middle height, a little higher at the chest
phi = np.arctan2(AX, Z - zc)
rng = np.random.default_rng(7)
# (y at the spine, slant per radian, end angle, start angle, width): flank stripes, a few short ones between,
# and two on the shoulder;
# some reach over the spine, some do not; widths taper to the end
STRIPES = [
    (-0.30, 0.05, 1.05, 0.25, 0.020), (-0.17, 0.06, 1.35, 0.0, 0.022),
    (-0.03, 0.07, 1.75, 0.0, 0.026), (0.10, 0.06, 1.95, 0.15, 0.024), (0.235, 0.07, 2.05, 0.0, 0.028),
    (0.37, 0.05, 1.85, 0.0, 0.026), (0.50, 0.03, 2.0, 0.1, 0.027), (0.62, 0.0, 1.5, 0.0, 0.024),
    (0.73, -0.04, 1.2, 0.0, 0.022), (0.83, -0.08, 0.95, 0.0, 0.020),
    (0.165, 0.05, 1.70, 1.05, 0.014), (0.30, 0.06, 1.75, 1.15, 0.014), (0.435, 0.02, 1.6, 0.95, 0.013),
]
for side in (1, -1):
    sel = is_torso & (np.sign(X + 1e-9 * side) == side) & (Y > -0.42) & (Y < 0.97)
    for (y0, sl, pend, pst, w) in STRIPES:
        y0s = y0 + (0.012 * side)                              # left and right are not quite mirrors
        yc = y0s + sl * phi + 0.025 * np.sin(2.3 * phi + 5 * y0)
        taper = np.clip(1 - ((phi - pst) / (pend - pst)) ** 2, 0, 1) * (phi > pst - 0.08)
        ww = w * (0.35 + 0.65 * taper) * (phi < pend)
        mark(sel, ww - np.abs(Y - yc))
# neck: three stripes down the side of the neck, from the nape
for (y0, w, pend) in ((-0.46, 0.030, 1.3), (-0.56, 0.026, 1.1), (-0.39, 0.024, 1.5)):
    sel = (Y < -0.33) & (Y > -0.66) & ~is_leg_f & (Z > 0.62)
    yc = y0 + 0.06 * phi
    ww = w * np.clip(1 - (phi / pend) ** 2, 0, 1)
    mark(sel & ~is_head, ww - np.abs(Y - yc))
# hind thighs: three diagonal bands across the outside of the thigh and haunch
for s in ("L", "R"):
    sx = 1 if s == "L" else -1
    a, b = bone_seg(f"leg.B{s}.0")
    t, d, perp = seg_param(co, a, b)
    outside = (X * sx > 0.09) & (Y > 0.5) & (np.isin(near, [f"leg.B{s}.0", f"leg.B{s}.1"]) | (is_torso & (Z < 0.72)))
    # arcs that wrap the haunch around the hip, open to the front
    r = np.hypot(Y - 0.60, Z - 0.80)
    for (r0, w) in ((0.21, 0.020), (0.28, 0.022), (0.35, 0.020)):
        mark(outside & (Y > 0.6 + 0.0 * r), w - np.abs(r - r0))
    # shin and hock: two short bars on the back
    a, b = bone_seg(f"leg.B{s}.1")
    t, d, perp = seg_param(co, a, b)
    back = (near == f"leg.B{s}.1") & (nrm[:, 1] > 0.0)
    for (t0, w) in ((0.4, 0.018), (0.75, 0.016)):
        mark(back, w - np.abs((t - t0) * 0.34))
# fore legs: two thin bars on the back and inside of each forearm
for s in ("L", "R"):
    a, b = bone_seg(f"leg.F{s}.2")
    t, d, perp = seg_param(co, a, b)
    back = (near == f"leg.F{s}.2") & ((nrm[:, 1] > 0.2) | (nrm[:, 0] * (1 if s == "L" else -1) < -0.3))
    for (t0, w) in ((0.15, 0.016), (0.42, 0.014)):
        mark(back, w - np.abs((t - t0) * 0.34))
# tail: rings, getting wider and closer to the tip, and a black tip
tail_names = [f"tail.{i}" for i in range(6)]
lens = [np.linalg.norm(np.subtract(*bone_seg(n)[::-1])) for n in tail_names]
acc = np.concatenate([[0], np.cumsum(lens)])
s_tail = np.zeros(nv)
for i, n in enumerate(tail_names):
    a, b = bone_seg(n)
    t, d, _ = seg_param(co, a, b)
    selm = near == n
    s_tail[selm] = acc[i] + np.clip(t[selm], 0, 1) * lens[i]
total = acc[-1]
rings = [0.18, 0.30, 0.41, 0.51, 0.60, 0.68, 0.755, 0.825]
for k, r in enumerate(rings):
    w = 0.022 + 0.012 * k / len(rings)
    mark(is_tail, w - np.abs(s_tail - r))
mark(is_tail, s_tail - 0.885)                                    # the tip
# head: brow marks over the eyes, two bars across each cheek, the dark rim behind the cheek ruff


def yz_seg(p, q):
    t, d, _ = seg_param(np.stack([np.zeros(nv), Y, Z], 1), (0, p[0], p[1]), (0, q[0], q[1]))
    return t, d


for sx in (1, -1):
    side = X * sx
    # cheek bars: from behind the eye, sweeping down and back over the white cheek
    for (p, q, w) in (((-0.80, 0.99), (-0.715, 0.915), 0.0075), ((-0.765, 0.925), (-0.69, 0.865), 0.0075)):
        t, d = yz_seg(p, q)
        mark(is_head & (t > 0) & (t < 1) & (side > 0.075), w - d)
    # forehead: two short marks between the brows
    t, d = yz_seg((-0.83, 1.075), (-0.77, 1.11))
    mark(is_head & (t > 0) & (t < 1) & (side > 0.008) & (side < 0.03) & (nrm[:, 2] > 0.3), 0.008 - d)
# ear backs: dark, with the white spot (green) laid over them
for s, sx in (("L", 1), ("R", -1)):
    a, b = bone_seg(f"ear.{s}")
    t, d, _ = seg_param(co, a, b)
    ear = (near == f"ear.{s}") & (t > -0.1) & (nrm[:, 1] > 0.15)
    mark(ear, np.full(nv, 0.02))

# ---- green: pale areas (soft field 0..1)
green = np.zeros(nv)
bl = 1.9 + 0.12 * np.sin(Y * 6 + 1) + 0.25 * np.clip((Y - 0.45) / 0.3, 0, 1)
belly = is_torso & (phi > bl) & (Y > -0.5)
green = np.maximum(green, belly * 1.0)
# chest and throat: the front of the neck below the jaw line
throat = (Y < -0.36) & (Z < 0.84) & (AX < 0.12) & (nrm[:, 1] < -0.1) & ~is_leg_f & ~is_head
green = np.maximum(green, throat * 1.0)
# inner legs
for s, sx in (("L", 1), ("R", -1)):
    inner = (np.char.startswith(near.astype(str), f"leg.F{s}") | np.char.startswith(near.astype(str), f"leg.B{s}")) & (nrm[:, 0] * sx < -0.35)
    green = np.maximum(green, inner * 1.0)
# face: muzzle and whisker pads, chin, lower cheeks, the eyebrow spots, the ear spots
muz = is_head & (Y < -0.86) & (Z < 0.895) & (AX < 0.075)
green = np.maximum(green, muz * 1.0)
chin = (Y < -0.74) & (Z < 0.84) & (AX < 0.11)
green = np.maximum(green, chin * 1.0)
for sx in (1, -1):
    q = (co - np.array((0.10 * sx, -0.75, 0.905))) / np.array((0.09, 0.085, 0.06))
    cheek = is_head & (X * sx > 0.055) & (np.linalg.norm(q, axis=1) < 1)
    green = np.maximum(green, cheek * 1.0)
for sx in (1, -1):
    d = np.linalg.norm(co - np.array((0.06 * sx, -0.85, 1.055)), axis=1)
    green = np.maximum(green, (d < 0.016) * 1.0)
    a, b = bone_seg("ear.L" if sx > 0 else "ear.R")
    t, dd, _ = seg_param(co, a, b)
    spot = (nrm[:, 1] > 0.1) & (np.linalg.norm((co - np.array((0.15 * sx, -0.655, 1.158))) * np.array((1, 1.6, 1)), axis=1) < 0.028)
    green = np.maximum(green, spot * 1.0)
    ear_spots = spot if sx > 0 else (ear_spots | spot)
# stripes cut through the pale areas on the cheeks but not on the belly
red = np.where(belly & (green > 0.5), np.minimum(red, -0.001), red)
green = np.where(red > 0, 0, green)


# ---- blue: eye 1.0, nose 2/3, mouth 1/3
blue = np.zeros(nv)
for e in spec.EYES:
    d = np.linalg.norm(co - np.array(e), axis=1)
    blue = np.maximum(blue, np.where(d < 0.02, 1.0, 0))
d = np.linalg.norm((co - np.array(spec.NOSE)) * np.array((0.8, 1.0, 1.3)), axis=1)
blue = np.where((d < 0.028) & (blue == 0), 2 / 3, blue)
for sx in (1, -1):
    pts = [np.array((p[0] * sx, p[1], p[2])) for p in spec.LIP]
    for a, b in zip(pts, pts[1:]):
        t, dd, _ = seg_param(co, a, b)
        hit = (t >= 0) & (t <= 1) & (dd < 0.0065) & (blue == 0)
        blue = np.where(hit, 1 / 3, blue)

# ---- local fur colour: the texture's colour with the thin dark stripes taken out (for the clean base colour)
img = [i for i in bpy.data.images if "baseColor" in i.name][0]
W, H = img.size
px = np.array(img.pixels[:], dtype=np.float32).reshape(H, W, 4)[:, :, :3]
uv = np.zeros(len(me.loops) * 2, dtype=np.float32); me.uv_layers.active.data.foreach_get("uv", uv); uv = uv.reshape(-1, 2)
li = np.zeros(len(me.loops), dtype=np.int32); me.loops.foreach_get("vertex_index", li)
xs = np.clip((uv[:, 0] % 1) * W, 0, W - 1).astype(int); ys = np.clip((uv[:, 1] % 1) * H, 0, H - 1).astype(int)
c = px[ys, xs]
lum_l = c @ np.array([0.2126, 0.7152, 0.0722])
ok = (lum_l > 0.30).astype(np.float64)
col = np.zeros((nv, 3)); wsum = np.zeros(nv)
np.add.at(col, li, c * ok[:, None]); np.add.at(wsum, li, ok)
have = wsum > 0
col[have] /= wsum[have][:, None]
# fill vertices that only saw stripe texels from their neighbours, then smooth a little
for _ in range(40):
    if have.all():
        break
    s = np.zeros((nv, 3)); n = np.zeros(nv)
    np.add.at(s, E[:, 0], col[E[:, 1]] * have[E[:, 1]][:, None]); np.add.at(n, E[:, 0], have[E[:, 1]])
    np.add.at(s, E[:, 1], col[E[:, 0]] * have[E[:, 0]][:, None]); np.add.at(n, E[:, 1], have[E[:, 0]])
    new = (~have) & (n > 0)
    col[new] = s[new] / n[new][:, None]; have = have | new
fur = blur(col, 6)
fur = np.where(fur <= 0.04045, fur / 12.92, ((fur + 0.055) / 1.055) ** 2.4)

# smooth the signed stripe field a touch so bands have clean edges once thresholded at zero
red = blur(np.clip(red, -0.03, 0.05), 2, keep=0.6)
green = blur(green, 3, keep=0.6)
# the white spot on each ear back sits on the dark
red = np.where(ear_spots, -0.05, red); green = np.where(ear_spots, 1.0, green)
print('ear spot verts', int(ear_spots.sum()))


def put(name, rgb):
    a = me.color_attributes.new(name, 'FLOAT_COLOR', 'POINT')
    v = np.ones((nv, 4)); v[:, :3] = rgb
    a.data.foreach_set("color", v.astype(np.float32).ravel())


# store the signed field shifted into 0..1: 0.5 is the edge of a mark
put("mask_field", np.stack([np.clip(0.5 + red * 10, 0, 1), np.clip(green, 0, 1), blue], 1))
put("fur", fur)
# the face keeps its own texture (its dark marks are real); elsewhere thin stripes give way to the fur colour
keep = blur(((Y < -0.6) & (Z > 0.7)).astype(float), 3)
put("keep", np.stack([keep, keep, keep], 1))
print("HIGH verts", nv, "stripe cover", round(float((red > 0).mean()), 3), "pale", round(float((green > 0.5).mean()), 3))

# ---------------------------------------------------------------- LOW: decimate, jaw, caps
low = dup(src, "tiger_low")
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


zone = [f for f in bm.faces if any(v.co.y < hy + 0.03 and 0.65 < v.co.z < 1.0 and abs(v.co.x) < 0.16 for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=pc, plane_no=pn, dist=1e-5)
zone = [f for f in bm.faces if any(abs(v.co.y - hy) < 0.05 and below_lip(v.co) < 0.02 and v.co.z > 0.6 and abs(v.co.x) < 0.16 for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(0, hy, 0), plane_no=(0, 1, 0), dist=1e-5)
bm.faces.ensure_lookup_table()


def is_jaw(f):
    c = f.calc_center_median()
    return c.y < hy and below_lip(c) < 0 and c.z > 0.65 and abs(c.x) < 0.16


jaw_faces = {f for f in bm.faces if is_jaw(f)}
cut = [e for e in bm.edges if len(e.link_faces) == 2 and ((e.link_faces[0] in jaw_faces) != (e.link_faces[1] in jaw_faces))]
bmesh.ops.split_edges(bm, edges=cut)
# corners: where the lip plane, the hinge plane and the surface meet
caps = []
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
                    caps.append(f)
                    if piece_is_jaw:
                        jaw_faces.add(f)
    print("CAPS", "jaw" if piece_is_jaw else "head", len(corners), "corners")
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
# keep a face tag for the jaw
jl = bm.faces.layers.int.new("jaw")
njaw = 0
for f in bm.faces:
    if f[cap_layer] == 1 or (f[cap_layer] == 0 and is_jaw(f)):
        f[jl] = 1; njaw += 1
print("JAW faces", njaw)

# ---- parts: cut the borders along planes, so each part's outline is a clean line, then tag every face


def N(v):
    v = Vector(v); return v.normalized()


def cut(co_, no_, zone_fn):
    zone = [f for f in bm.faces if any(zone_fn(v.co) for v in f.verts)]
    geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(co_), plane_no=N(no_), dist=1e-5)


def side(co_, no_):
    c, n = Vector(co_), N(no_)
    return lambda p: (p - c).dot(n)


head_pl = ((0, -0.67, 0.95), (0, 0.925, -0.381))
fdiag = ((0, -0.47, 0.70), (0, 0.43, 0.903))   # passes well above the elbow
bdiag = ((0, 0.48, 0.45), (0, -0.64, 0.768))
tail_pl = ((0, 0.92, 0.875), (0, 0.4326, -0.9013))
tail_pts = [Vector(spec.BONES[f"tail.{i}"][0]) for i in range(6)] + [Vector(spec.BONES["tail.5"][1])]


def tail_dist(p):
    best = 9
    for a, b in zip(tail_pts, tail_pts[1:]):
        d = b - a; k = max(0, min(1, (p - a).dot(d) / d.length_squared)); best = min(best, (p - a - d * k).length)
    return best


H, FD, BD, TP = side(*head_pl), side(*fdiag), side(*bdiag), side(*tail_pl)
cut(*head_pl, lambda p: -0.85 < p.y < -0.45 and p.z > 0.7 and not (p.y < hy and below_lip(p) < 0.01))
for sx in (1, -1):
    ear_pl = ((sx * 0.11, -0.69, 1.10), (sx * 0.30, 0, 0.954))
    cut(*ear_pl, lambda p, sx=sx: p.x * sx > 0.04 and p.z > 1.0 and -0.78 < p.y < -0.58)
    cut(*fdiag, lambda p, sx=sx: p.x * sx > 0.03 and -0.6 < p.y < 0.0 and 0.3 < p.z < 0.85)
    cut((0, -0.02, 0), (0, 1, 0), lambda p, sx=sx: p.x * sx > 0.03 and abs(p.y + 0.02) < 0.05 and FD(p) < 0.03 and p.z > 0.25)
    cut((sx * 0.055, 0, 0), (sx, 0, 0), lambda p, sx=sx: FD(p) < 0.03 and abs(p.x - sx * 0.055) < 0.04 and -0.6 < p.y < 0.0 and p.z > 0.33)
    cut(*bdiag, lambda p, sx=sx: p.x * sx > 0.03 and 0.35 < p.y < 1.05)
    cut((sx * 0.045, 0, 0), (sx, 0, 0), lambda p, sx=sx: BD(p) < 0.03 and abs(p.x - sx * 0.045) < 0.04 and p.y > 0.4 and p.z > 0.33)
cut(*tail_pl, lambda p: p.y > 0.85 and abs(p.x) < 0.09 and p.z > 0.6)
pl = bm.faces.layers.int.new("part")
PI = {n: i for i, n in enumerate(spec.PARTS)}
jl = bm.faces.layers.int["jaw"]
for f in bm.faces:
    c = f.calc_center_median()
    if f[jl]:
        k = "jaw"
    elif f[cap_layer] == 2:
        k = "head"
    elif c.z > 0.95 and -0.74 < c.y < -0.6 and abs(c.x) > 0.05 and side((0.11 if c.x > 0 else -0.11, -0.69, 1.10), (0.30 if c.x > 0 else -0.30, 0, 0.954))(c) > 0:
        k = "ear.L" if c.x > 0 else "ear.R"
    elif H(c) < 0:
        k = "head"
    elif TP(c) > 0 and c.y > 0.85 and tail_dist(c) < 0.07:
        k = "tail"
    elif FD(c) < 0 and (abs(c.x) > 0.055 or c.z < 0.36) and c.y < -0.02:
        k = "leg.FL" if c.x > 0 else "leg.FR"
    elif BD(c) < 0 and (abs(c.x) > 0.045 or c.z < 0.36) and c.y > 0.35:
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
# The face (eyes, nose, lip line) gets one island of its own, so each feature is one region in the mask.
activate(low)
bpy.ops.object.mode_set(mode='EDIT')
ebm = bmesh.from_edit_mesh(low.data)
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
for f in ebm.faces:
    c = f.calc_center_median()
    f.select_set(f[pl_e] == spec.PARTS.index("head") and f[cap_e] == 0 and c.y < -0.775)
bmesh.update_edit_mesh(low.data)
bpy.ops.uv.unwrap(method='CONFORMAL', margin=0.002)
bpy.ops.mesh.hide(unselected=False)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.mesh.reveal(select=True)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.average_islands_scale()
bpy.ops.uv.pack_islands(margin=0.004, rotate=True)


# Repair: the unwraps above leave some faces collapsed to a line (zero UV area: they sample one texel and bake flat
# patches) and give a few tiny folds at the mouth corners huge islands. Re-unwrap just the faces whose texel density
# is far from the median, then scale and pack again.
def bad_uv_faces(lo=0.08, hi=6.0):
    ebm = bmesh.from_edit_mesh(low.data); uvl = ebm.loops.layers.uv.active
    r = []
    for f in ebm.faces:
        u = [l[uvl].uv for l in f.loops]
        a = sum(0.5 * abs((u[i] - u[0]).cross(u[i + 1] - u[0])) for i in range(1, len(u) - 1))
        r.append((f, a / max(f.calc_area(), 1e-12)))
    med = float(np.median([x for _, x in r]))
    return ebm, [f for f, x in r if x < med * lo or x > med * hi]


for it in range(3):
    ebm, bad = bad_uv_faces()
    print("UV repair pass", it, "bad faces", len(bad))
    if not bad:
        break
    for f in ebm.faces:
        f.select_set(False)
    for f in bad:
        f.select_set(True)
    bmesh.update_edit_mesh(low.data)
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0, correct_aspect=True)
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.average_islands_scale()
    bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
# what average_islands_scale will not fix (single tiny folds at the mouth corners): shrink each to the median
# density about its own centre, then pack again
ebm, bad = bad_uv_faces()
if bad:
    uvl = ebm.loops.layers.uv.active
    dens = []
    for f in ebm.faces:
        u = [l[uvl].uv for l in f.loops]
        dens.append(sum(0.5 * abs((u[i] - u[0]).cross(u[i + 1] - u[0])) for i in range(1, len(u) - 1)) / max(f.calc_area(), 1e-12))
    med = float(np.median(dens))
    for f in bad:
        u = [l[uvl].uv.copy() for l in f.loops]
        a = sum(0.5 * abs((u[i] - u[0]).cross(u[i + 1] - u[0])) for i in range(1, len(u) - 1))
        k = math.sqrt(med * f.calc_area() / max(a, 1e-12))
        c = sum(u, Vector((0, 0))) / len(u)
        for l, uu in zip(f.loops, u):
            l[uvl].uv = c + (uu - c) * k
    bmesh.update_edit_mesh(low.data)
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
    print("UV shrunk", len(bad), "faces; left after pack", len(bad_uv_faces()[1]))
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- bake the cleaned colour from HIGH
im = bpy.data.images.new("tiger_base", TEX, TEX, alpha=False, float_buffer=True)
im.use_fake_user = True
hm = bpy.data.materials.new("high_bake"); hm.use_nodes = True
nt = hm.node_tree; nt.nodes.clear()
out = nt.nodes.new("ShaderNodeOutputMaterial"); emi = nt.nodes.new("ShaderNodeEmission")
nt.links.new(emi.outputs[0], out.inputs["Surface"])
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = img
furn = nt.nodes.new("ShaderNodeVertexColor"); furn.layer_name = "fur"
# the texture where it is not a thin stripe, else the local fur colour
lum = nt.nodes.new("ShaderNodeRGBToBW"); nt.links.new(tex.outputs["Color"], lum.inputs[0])
thin = nt.nodes.new("ShaderNodeMapRange"); thin.inputs[1].default_value = 0.025; thin.inputs[2].default_value = 0.07
thin.inputs[3].default_value = 1.0; thin.inputs[4].default_value = 0.0
nt.links.new(lum.outputs[0], thin.inputs[0])
kp = nt.nodes.new("ShaderNodeVertexColor"); kp.layer_name = "keep"
kps = nt.nodes.new("ShaderNodeSeparateColor"); nt.links.new(kp.outputs["Color"], kps.inputs[0])
fac = nt.nodes.new("ShaderNodeMath"); fac.operation = 'MULTIPLY'
inv = nt.nodes.new("ShaderNodeMath"); inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1.0
nt.links.new(kps.outputs[0], inv.inputs[1]); nt.links.new(thin.outputs[0], fac.inputs[0]); nt.links.new(inv.outputs[0], fac.inputs[1])
mix1 = nt.nodes.new("ShaderNodeMix"); mix1.data_type = 'RGBA'
nt.links.new(fac.outputs[0], mix1.inputs["Factor"]); nt.links.new(tex.outputs["Color"], mix1.inputs[6]); nt.links.new(furn.outputs["Color"], mix1.inputs[7])
nt.links.new(mix1.outputs[2], emi.inputs["Color"])
high.data.materials.clear(); high.data.materials.append(hm)
lm = bpy.data.materials.new("tiger"); lm.use_nodes = True
tnode = lm.node_tree.nodes.new("ShaderNodeTexImage"); tnode.image = im
lm.node_tree.nodes.active = tnode
low.data.materials.append(lm)
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = 4
sc.render.bake.use_selected_to_active = True
sc.render.bake.cage_extrusion = 0.02; sc.render.bake.max_ray_distance = 0.05; sc.render.bake.margin = 12
activate(low, select=[high])
bpy.ops.object.bake(type='EMIT')
print("BAKED tiger_base")

# ---------------------------------------------------------------- the mask, texel by texel on the final mesh
import mask_fields
importlib.reload(mask_fields)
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


for level, keep, name in ((1.0, 2, "eye"), (2 / 3, 1, "nose"), (1 / 3, 1, "lip")):
    regs = regions(np.abs(B8 - level) < 0.01)
    for reg in regs[keep:]:
        for (y, x) in reg:
            B8[y, x] = 0
    print("MASK", name, "regions", len(regs), "kept", [len(r) for r in regs[:keep]], "dropped", [len(r) for r in regs[keep:]])
# grow every island by a few texels so filtering at island edges finds the same values
for _ in range(12):
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nF = np.roll(FILL, (dy, dx), (0, 1))
        grow = ~FILL & nF
        for A in (R8, G8, B8):
            A[grow] = np.roll(A, (dy, dx), (0, 1))[grow]
        FILL = FILL | grow
# the stripes into the colour: near black, warm
base = np.array(im.pixels[:], dtype=np.float32).reshape(TEX, TEX, 4)
base[R8 > 0.5, :3] = (0.018, 0.010, 0.006)
mim = bpy.data.images.new("tiger_mask", TEX, TEX, alpha=False, float_buffer=True)
mim.colorspace_settings.name = "Non-Color"; mim.use_fake_user = True
mpx = np.ones((TEX, TEX, 4), np.float32); mpx[..., 0] = R8; mpx[..., 1] = G8; mpx[..., 2] = B8
# paint the mouth caps: dark red-brown in the colour (the mask is already zero there)
for p in me.polygons:
    if capA[p.index] == 0:
        continue
    t = np.array([uvl[li].uv[:] for li in p.loop_indices]) * TEX
    # exact size: the face island may sit right next to a cap
    idx, w = tri_texels(t)
    if idx is not None and len(idx):
        base.reshape(-1, 4)[idx, :3] = (0.06, 0.012, 0.01)
im.pixels.foreach_set(base.ravel()); mim.pixels.foreach_set(mpx.ravel())
for name in ("tiger_base", "tiger_mask"):
    imx = bpy.data.images[name]
    # 8-bit PNG through the render settings (a float image's own save writes 16 bits); Standard view, no look
    st = sc.render.image_settings
    st.file_format = 'PNG'; st.color_mode = 'RGB'; st.color_depth = '8'; st.compression = 90
    sc.display_settings.display_device = 'sRGB'
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    sc.view_settings.exposure = 0; sc.view_settings.gamma = 1
    imx.save_render(os.path.join(WORK, name + ".png"), scene=sc)

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
print("SAVED mesh.blend")
