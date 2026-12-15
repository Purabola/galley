"""Step 3 of the jay: from work/shape.blend build the game mesh, its UVs, colour and mask.

- shell: the lower mandible cut free (gape and hinge planes, with closed caps), the head cut from the body along a
  plane through the nape and throat. Tiger pipeline (tiger/build_mesh.py), adapted.
- crest: a new fin from the whole crown to a tall tip (spec.CREST_*), its base sunk into the skull.
- wing.L, wing.R: new folded wings, lens-shaped slabs laid on the flanks (spec.WING_*), the body found by ray casts.
- tail: a new closed tail (spec.TAIL_*), its root under the rump.
- legs: the source's legs and feet (build_shape.py).
Every face carries `part` (index in spec.PARTS) and `cap` (1 jaw cap, 2 head cap); the new pieces carry a second UV
layer `param` (crest: height t; wings: s along, h across, h+10 on the inner side; tail: t along, u across, u+10
underneath). One UV layout `UVMap`, the face (eyes, bill, forehead) as its own island at twice the texel density.
Colour and mask are evaluated per texel from position, normal, part and param (mask_fields.py): no bake.
Writes work/mesh.blend (object `jay_low`) and work/jay_base.png, work/jay_mask.png.
"""
import bpy, bmesh, math, os, sys, importlib
import numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec, mask_fields
importlib.reload(spec); importlib.reload(mask_fields)

TEX = 1024
WORK = os.path.join(HERE, "work")
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "shape.blend"))
sc = bpy.context.scene
for n in ("jay_src",):
    if n in bpy.data.objects:
        bpy.data.objects.remove(bpy.data.objects[n])
shell = bpy.data.objects["shell"]
legs = bpy.data.objects["legs"]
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


def make(name, verts, faces, params, part):
    """A mesh object from vertices, faces and one param (u, v) per face corner; every face tagged `part`."""
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], [tuple(f) for f in faces])
    me.validate()
    pu = me.uv_layers.new(name="param")
    k = 0
    for p, prm in zip(me.polygons, params):
        for li, uv in zip(p.loop_indices, prm):
            pu.data[li].uv = uv
    a = me.attributes.new("part", 'INT', 'FACE'); a.data.foreach_set("value", [part] * len(me.polygons))
    me.attributes.new("cap", 'INT', 'FACE')
    ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob)
    bm = bmesh.new(); bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me); bm.free()
    return ob


def lens_grid(P_out, P_in, prm_out, prm_in):
    """A closed lens from two (nu, nv) grids that share their border: outer faces, inner faces reversed."""
    nu, nv = P_out.shape[:2]
    idx = {}
    verts, faces, params = [], [], []

    def vid(side, i, j):
        border = i in (0, nu - 1) or j in (0, nv - 1)
        key = ("b", i, j) if border else (side, i, j)
        if key not in idx:
            idx[key] = len(verts)
            verts.append((P_out if side == "o" or border else P_in)[i, j])
        return idx[key]

    for side, prm in (("o", prm_out), ("i", prm_in)):
        for i in range(nu - 1):
            for j in range(nv - 1):
                q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
                if side == "i":
                    q = q[::-1]
                f = [vid(side, a, b) for a, b in q]
                # drop collapsed corners (a lens border may meet itself at a point)
                ff, pp = [], []
                for (a, b), v in zip(q, f):
                    if v not in ff:
                        ff.append(v); pp.append(prm[a, b])
                if len(ff) >= 3:
                    faces.append(ff); params.append(pp)
    return np.array(verts), faces, params


def bez(a, c, b, t):
    a, c, b = np.array(a), np.array(c), np.array(b)
    return (1 - t) ** 2 * a + 2 * (1 - t) * t * c + t ** 2 * b


# ---------------------------------------------------------------- crest
NT, NPHI = 13, 16
verts, faces, params = [], [], []
ring_t = np.linspace(0, 1, NT) ** 0.9
for k, t in enumerate(ring_t[:-1]):
    fe = bez(spec.CREST_FRONT, spec.CREST_FRONT_CTRL, spec.CREST_TIP, t)
    be = bez(spec.CREST_BACK, spec.CREST_BACK_CTRL, spec.CREST_TIP, t)
    m = (fe + be) / 2; h = (fe - be) / 2
    w = spec.CREST_HALF_W * (1 - t) ** 0.8 + 0.0006
    for j in range(NPHI):
        ph = 2 * math.pi * j / NPHI
        verts.append((w * math.sin(ph), m[0] + h[0] * math.cos(ph), m[1] + h[1] * math.cos(ph)))
tip = len(verts); verts.append((0.0, spec.CREST_TIP[0], spec.CREST_TIP[1]))
fe0, be0 = np.array(spec.CREST_FRONT), np.array(spec.CREST_BACK)
base = len(verts); verts.append((0.0, (fe0[0] + be0[0]) / 2, (fe0[1] + be0[1]) / 2 - 0.004))
for k in range(NT - 2):
    for j in range(NPHI):
        a, b = k * NPHI + j, k * NPHI + (j + 1) % NPHI
        faces.append([a, b, b + NPHI, a + NPHI]); params.append([(ring_t[k], 0), (ring_t[k], 0), (ring_t[k + 1], 0), (ring_t[k + 1], 0)])
k = NT - 2
for j in range(NPHI):
    a, b = k * NPHI + j, k * NPHI + (j + 1) % NPHI
    faces.append([a, b, tip]); params.append([(ring_t[k], 0), (ring_t[k], 0), (1, 0)])
    faces.append([(j + 1) % NPHI, j, base]); params.append([(0, 0), (0, 0), (0, 0)])
crest = make("crest", verts, faces, params, PI["crest"])
print("CREST tris", sum(len(p.vertices) - 2 for p in crest.data.polygons))

# ---------------------------------------------------------------- wings
dg = bpy.context.evaluated_depsgraph_get()
bvh = BVHTree.FromObject(shell, dg)
WT, WB = np.array(spec.WING_TOP), np.array(spec.WING_BOT)
y0, y1 = spec.WING_Y
NU, NV = 20, 8


def wing_edges(y):
    yr = WT[1, 0]                                    # the round front ends here
    top = np.interp(y, WT[:, 0], WT[:, 1]); bot = np.interp(y, WB[:, 0], WB[:, 1])
    if y < yr:
        c = WT[0, 1]
        e = math.sqrt(max(0.0, 1 - ((yr - y) / (yr - y0)) ** 2))
        tr, br = np.interp(yr, WT[:, 0], WT[:, 1]), np.interp(yr, WB[:, 0], WB[:, 1])
        top, bot = c + (tr - c) * e, c + (br - c) * e
    yt = spec.WING_TIP_ROUND
    if y > yt:
        tt, bt = np.interp(yt, WT[:, 0], WT[:, 1]), np.interp(yt, WB[:, 0], WB[:, 1])
        c = (top + bot) / 2
        e = math.sqrt(max(0.0, 1 - ((y - yt) / (y1 - yt)) ** 2))
        half = (tt - bt) / 2 * e
        top, bot = c + half, c - half
    return top, bot


s_ = (1 - np.cos(np.linspace(0, math.pi, NU))) / 2           # finer at the round front and at the tip
h_ = (1 - np.cos(np.linspace(0, math.pi, NV))) / 2
Ys = y0 + (y1 - y0) * s_
G = np.zeros((NU, NV, 3)); XB = np.full((NU, NV), np.nan)
for i, y in enumerate(Ys):
    top, bot = wing_edges(y)
    for j, h in enumerate(h_):
        z = bot + (top - bot) * h
        G[i, j] = (0, y, z)
        hit = bvh.ray_cast(Vector((0.2, y, z)), Vector((-1, 0, 0)))
        if hit[0] is not None:
            XB[i, j] = hit[0].x
# where the body is not under the wing (over the rump and tail), carry the last body x down to the tip
for j in range(NV):
    last = None
    for i in range(NU):
        if np.isnan(XB[i, j]):
            XB[i, j] = last if last is not None else 0.02
        else:
            last = XB[i, j]
for j in range(NV):
    lastok = max([i for i in range(NU) if s_[i] < 0.8] or [0])
for i in range(NU):
    fade = np.clip((s_[i] - 0.70) / 0.30, 0, 1)
    XB[i] = XB[i] * (1 - fade) + 0.008 * fade                  # the tips come in over the tail
raw = XB.copy()
for _ in range(6):
    S = XB.copy()
    S[1:-1, 1:-1] = (XB[:-2, 1:-1] + XB[2:, 1:-1] + XB[1:-1, :-2] + XB[1:-1, 2:] + 4 * XB[1:-1, 1:-1]) / 8
    XB = S
XB = np.maximum(XB, raw * (s_[:, None] < 0.7))                # never into the body
thick = spec.WING_THICK[0] + (spec.WING_THICK[1] - spec.WING_THICK[0]) * s_[:, None]
bump = np.sqrt(np.sin(math.pi * h_))[None, :] * np.sqrt(np.clip(np.sin(math.pi * s_) * 1.6, 0, 1))[:, None]
Pin = G.copy(); Pout = G.copy()
Pin[..., 0] = XB + spec.WING_GAP
Pout[..., 0] = XB + spec.WING_GAP + thick * bump
prm_o = np.stack(np.meshgrid(s_, h_, indexing="ij"), -1)
prm_i = prm_o.copy(); prm_i[..., 1] += 10
wings = {}
for side, sx in (("L", 1), ("R", -1)):
    Po, Pi_ = Pout.copy(), Pin.copy()
    Po[..., 0] *= sx; Pi_[..., 0] *= sx
    if sx < 0:      # mirrored: swap which grid is "outer" in winding terms (recalc_face_normals fixes facing)
        pass
    v, f, p = lens_grid(Po, Pi_, prm_o, prm_i)
    wings[side] = make(f"wing.{side}", v, f, p, PI[f"wing.{side}"])
    print("WING", side, "tris", sum(len(q.vertices) - 2 for q in wings[side].data.polygons))

# ---------------------------------------------------------------- tail
TL = np.array(spec.TAIL_LINE); TW = np.array(spec.TAIL_HALF_W)
seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(TL, axis=0), axis=1))]
NTL, NTU = 18, 9
t_ = (1 - np.cos(np.linspace(0, math.pi, NTL))) / 2
t_ = 0.5 * t_ + 0.5 * np.linspace(0, 1, NTL)
u_ = -np.cos(np.linspace(0, math.pi, NTU))
Ptop = np.zeros((NTL, NTU, 3)); Pbot = np.zeros((NTL, NTU, 3))
for i, t in enumerate(t_):
    d = t * seg[-1]
    y = np.interp(d, seg, TL[:, 0]); z = np.interp(d, seg, TL[:, 1])
    hw = np.interp(t, TW[:, 0], TW[:, 1])
    tr = 0.88
    if t > tr:
        hw *= math.sqrt(max(0.0, 1 - ((t - tr) / (1 - tr)) ** 2)) * 0.85 + 0.15 * (1 - (t - tr) / (1 - tr))
    th = spec.TAIL_THICK[0] + (spec.TAIL_THICK[1] - spec.TAIL_THICK[0]) * t
    end = math.sqrt(min(1.0, t / 0.06))
    for j, u in enumerate(u_):
        b = math.sqrt(max(0.0, 1 - u * u)) * end
        ridge = 0.0026 * (1 - u * u) * end                # a shallow ridge down the middle (closed tail feathers)
        x = hw * u
        # the tip end: the outline closes in along y as well, so the last row is one rounded edge
        yy = y
        if t >= 1.0:
            yy = y - 0.0 * (1 - abs(u))
        Ptop[i, j] = (x, yy, z + ridge + th / 2 * b)
        Pbot[i, j] = (x, yy, z + ridge - th / 2 * b)
# the last row: pull the corners back so the tip is round in plan
last = t_[-1]
for j, u in enumerate(u_):
    Ptop[-1, j, 1] -= 0.010 * (abs(u) ** 2); Pbot[-1, j, 1] -= 0.010 * (abs(u) ** 2)
prm_t = np.stack(np.meshgrid(t_, u_, indexing="ij"), -1)
prm_b = prm_t.copy(); prm_b[..., 1] += 10
v, f, p = lens_grid(Ptop, Pbot, prm_t, prm_b)
tail = make("tail", v, f, p, PI["tail"])
print("TAIL tris", sum(len(q.vertices) - 2 for q in tail.data.polygons))

# ---------------------------------------------------------------- legs: part by side
me = legs.data
pa = me.attributes.new("part", 'INT', 'FACE')
pa.data.foreach_set("value", [PI["leg.BL"] if p.center.x > 0 else PI["leg.BR"] for p in me.polygons])
me.attributes.new("cap", 'INT', 'FACE')
pu = me.uv_layers.new(name="param")

# ---------------------------------------------------------------- shell: jaw, caps, head border (tiger build_mesh.py)
bm = bmesh.new(); bm.from_mesh(shell.data)
cap_layer = bm.faces.layers.int.new("cap")
pc, pn = Vector(spec.GAPE_PLANE[0]), Vector(spec.GAPE_PLANE[1]).normalized()
hy = spec.HINGE_Y


def below_gape(v):
    return (v - pc).dot(pn)


zone = [f for f in bm.faces if any(v.co.y < hy + 0.006 and v.co.z > spec.CHIN_Z - 0.01 for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=pc, plane_no=pn, dist=1e-6)
zone = [f for f in bm.faces if any(abs(v.co.y - hy) < 0.008 and below_gape(v.co) < 0.003 and v.co.z > spec.CHIN_Z - 0.01 for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(0, hy, 0), plane_no=(0, 1, 0), dist=1e-6)
bm.faces.ensure_lookup_table()


def is_jaw(f):
    c = f.calc_center_median()
    return c.y < hy and below_gape(c) < 0 and c.z > spec.CHIN_Z


jaw_faces = {f for f in bm.faces if is_jaw(f)}
cut = [e for e in bm.edges if len(e.link_faces) == 2 and ((e.link_faces[0] in jaw_faces) != (e.link_faces[1] in jaw_faces))]
bmesh.ops.split_edges(bm, edges=cut)
for piece_is_jaw in (True, False):
    bnd = [e for e in bm.edges if e.is_boundary and ((e.link_faces[0] in jaw_faces) == piece_is_jaw)]
    vs = {v for e in bnd for v in e.verts}
    corners = [v for v in vs if abs(below_gape(v.co)) < 1e-5 and abs(v.co.y - hy) < 1e-5]
    corners.sort(key=lambda v: v.co.x)
    if len(corners) >= 2:
        a, b = corners[0], corners[-1]
        mid = bmesh.ops.create_vert(bm, co=(a.co + b.co) / 2)["vert"][0]
        e1 = bm.edges.new((a, mid)); e2 = bm.edges.new((mid, b))
        loopA = [e for e in bnd if all(abs(below_gape(v.co)) < 1e-5 for v in e.verts)] + [e1, e2]
        loopB = [e for e in bnd if all(abs(v.co.y - hy) < 1e-5 for v in e.verts)] + [e1, e2]
        for lp in (loopA, loopB):
            r = bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=lp)
            for f in r["geom"]:
                if isinstance(f, bmesh.types.BMFace):
                    f[cap_layer] = 1 if piece_is_jaw else 2
                    if piece_is_jaw:
                        jaw_faces.add(f)
    print("CAPS", "jaw" if piece_is_jaw else "head", len(corners), "corners", len(bnd), "border edges")
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
print("SHELL open edges after caps", sum(1 for e in bm.edges if e.is_boundary))
jl = bm.faces.layers.int.new("jaw")
for f in bm.faces:
    f[jl] = 1 if (f[cap_layer] == 1 or (f[cap_layer] == 0 and is_jaw(f))) else 0
# the head border
hc, hn = Vector(spec.HEAD_PLANE[0]), Vector(spec.HEAD_PLANE[1]).normalized()


def H(p):
    return (p - hc).dot(hn)


zone = [f for f in bm.faces if any(abs(H(v.co)) < 0.006 and v.co.y < 0.01 and v.co.z > 0.09 for v in f.verts)]
geom = list({x for f in zone for x in (list(f.verts) + list(f.edges) + [f])})
bmesh.ops.bisect_plane(bm, geom=geom, plane_co=hc, plane_no=hn, dist=1e-6)
pl = bm.faces.layers.int.new("part")
jl = bm.faces.layers.int["jaw"]; cap_layer = bm.faces.layers.int["cap"]
for f in bm.faces:
    c = f.calc_center_median()
    if f[jl]:
        k = "jaw"
    elif f[cap_layer] == 2 or (H(c) > 0 and c.y < 0.01 and c.z > 0.09):
        k = "head"
    else:
        k = "body"
    f[pl] = PI[k]
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bm.to_mesh(shell.data); bm.free()
shell.data.update()
if "jaw" in shell.data.attributes:
    shell.data.attributes.remove(shell.data.attributes["jaw"])
shell.data.uv_layers.new(name="param")
cnt = {}
for d in shell.data.attributes["part"].data:
    cnt[spec.PARTS[d.value]] = cnt.get(spec.PARTS[d.value], 0) + 1
print("SHELL parts", cnt)

# ---------------------------------------------------------------- one mesh
for ob in (crest, wings["L"], wings["R"], tail, legs):
    for uv in list(ob.data.uv_layers):
        if uv.name != "param":
            ob.data.uv_layers.remove(uv)
activate(shell, select=[crest, wings["L"], wings["R"], tail, legs])
bpy.ops.object.join()
low = shell
low.name = low.data.name = "jay_low"
bm = bmesh.new(); bm.from_mesh(low.data)
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bm.to_mesh(low.data); bm.free()
me = low.data
activate(low)
bpy.ops.object.shade_smooth_by_angle(angle=math.radians(50))       # smooth normals, creases (caps, lens rims) kept
partA = np.array([d.value for d in me.attributes["part"].data])
print("LOW tris", len(me.polygons), "verts", len(me.vertices), {p: int((partA == i).sum()) for i, p in enumerate(spec.PARTS)})

# ---------------------------------------------------------------- UVs
# The face (eyes, forehead) is one island, unwrapped conformally; the upper bill in front of the feathers is a
# second face island, projected onto a cylinder round the bill (a conformal unwrap shrinks a long cone's tip to
# nothing). Both at twice the texel density of the rest, which is smart-projected.
BILL_BASE = Vector((0.0, spec.BILL_FEATHER_Y, 0.1555)); BILL_AX = (Vector(spec.BILL_TIP) - BILL_BASE).normalized()


def face_kind(f, pl_e, cap_e):
    if f[pl_e] != PI["head"] or f[cap_e] != 0:
        return 0
    c = f.calc_center_median()
    if c.y < spec.BILL_FEATHER_Y:
        return 2
    return 1 if c.y < -0.046 else 0


uvmap = me.uv_layers.new(name="UVMap")
me.uv_layers.active = uvmap
activate(low)
bpy.ops.object.mode_set(mode='EDIT')
ebm = bmesh.from_edit_mesh(me)
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
for f in ebm.faces:
    f.select_set(face_kind(f, pl_e, cap_e) == 1)
bmesh.update_edit_mesh(me)
bpy.ops.uv.unwrap(method='CONFORMAL', margin=0.002)
ebm = bmesh.from_edit_mesh(me)
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
for f in ebm.faces:
    f.select_set(face_kind(f, pl_e, cap_e) > 0)
bmesh.update_edit_mesh(me)
bpy.ops.mesh.hide(unselected=False)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.004, area_weight=0.0, correct_aspect=True)
bpy.ops.mesh.reveal(select=True)
ebm = bmesh.from_edit_mesh(me)
uvl = ebm.loops.layers.uv["UVMap"]
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
up = Vector((0, 0, 1)); up = (up - BILL_AX * up.dot(BILL_AX)).normalized(); side = BILL_AX.cross(up)
for f in ebm.faces:
    if face_kind(f, pl_e, cap_e) != 2:
        continue
    uvs = []
    for l in f.loops:
        d = l.vert.co - BILL_BASE
        v = d.dot(BILL_AX); r = d - BILL_AX * v
        uvs.append([math.atan2(r.dot(side), r.dot(up)), v])
    phis = [u[0] for u in uvs]
    if max(phis) - min(phis) > math.pi:
        for u in uvs:
            u[0] += 2 * math.pi if u[0] < 0 else 0
    for l, (ph, v) in zip(f.loops, uvs):
        l[uvl].uv = (ph * 0.0045, v)
bmesh.update_edit_mesh(me)
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.average_islands_scale()
ebm = bmesh.from_edit_mesh(me)
uvl = ebm.loops.layers.uv["UVMap"]
pl_e = ebm.faces.layers.int.get("part"); cap_e = ebm.faces.layers.int.get("cap")
for kind in (1, 2):
    fs = [f for f in ebm.faces if face_kind(f, pl_e, cap_e) == kind]
    cuv = np.mean([l[uvl].uv[:] for f in fs for l in f.loops], 0)
    for f in fs:
        for l in f.loops:
            l[uvl].uv = Vector(cuv) + (l[uvl].uv - Vector(cuv)) * 2.0
bmesh.update_edit_mesh(me)
bpy.ops.uv.pack_islands(margin=0.006, rotate=True)
bpy.ops.object.mode_set(mode='OBJECT')

# ---------------------------------------------------------------- colour and mask, texel by texel
me = low.data
uvl = me.uv_layers["UVMap"].data
prl = me.uv_layers["param"].data
vco = np.array([v.co[:] for v in me.vertices]); vn = np.array([v.normal[:] for v in me.vertices])
partA = np.array([d.value for d in me.attributes["part"].data]); capA = np.array([d.value for d in me.attributes["cap"].data])
PIX, PP, NN, PART, CAP, PRM = [], [], [], [], [], []


def tri_texels(t):
    x0, y0_ = np.floor(t.min(0)).astype(int); x1, y1_ = np.ceil(t.max(0)).astype(int)
    gx, gy = np.meshgrid(np.arange(max(x0, 0), min(x1 + 1, TEX)), np.arange(max(y0_, 0), min(y1_ + 1, TEX)))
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
    PRM.append(w @ np.array([prl[li].uv[:] for li in p.loop_indices]))
    PART.append(np.full(len(idx), spec.PARTS[partA[p.index]], dtype=object)); CAP.append(np.full(len(idx), capA[p.index]))
PIX = np.concatenate(PIX); PP = np.concatenate(PP); NN = np.concatenate(NN); PRM = np.concatenate(PRM)
NN /= np.maximum(np.linalg.norm(NN, axis=1, keepdims=True), 1e-9)
PART = np.concatenate(PART).astype(str); CAP = np.concatenate(CAP)
R, Gc, Bv = mask_fields.fields(PP, NN, PART, CAP, PRM)
COL = mask_fields.colour(PP, NN, PART, CAP, PRM, R, Gc)
R8 = np.zeros(TEX * TEX); G8 = np.zeros(TEX * TEX); B8 = np.zeros(TEX * TEX); FILL = np.zeros(TEX * TEX, bool)
C8 = np.zeros((TEX * TEX, 3))
R8[PIX] = R; G8[PIX] = Gc; B8[PIX] = np.round(Bv * 3) / 3; FILL[PIX] = True; C8[PIX] = COL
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
    print("MASK", name, "regions", len(regs), "kept", [len(r) for r in regs[:keep]], "dropped", [len(r) for r in regs[keep:]])
# grow every island by a few texels so filtering at island edges finds the same values
def shift(A, dy, dx):
    """A moved by (dy, dx) with no wrap round the image edges (np.roll would carry marks to the far side)."""
    out = np.zeros_like(A)
    ys, yd = (slice(0, TEX - dy), slice(dy, TEX)) if dy >= 0 else (slice(-dy, TEX), slice(0, TEX + dy))
    xs, xd = (slice(0, TEX - dx), slice(dx, TEX)) if dx >= 0 else (slice(-dx, TEX), slice(0, TEX + dx))
    out[yd, xd] = A[ys, xs]
    return out


for _ in range(8):
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        grow = ~FILL & shift(FILL, dy, dx)
        for A in (R8, G8, B8):
            A[grow] = shift(A, dy, dx)[grow]
        C8[grow] = shift(C8, dy, dx)[grow]
        FILL = FILL | grow
for level, keep, name in ((1.0, 2, "eye"), (2 / 3, 1, "nose"), (1 / 3, 1, "mouth")):
    regs = regions(np.abs(B8 - level) < 0.01)
    print("MASK after growing", name, "regions", len(regs), [len(r) for r in regs])
    assert len(regs) == keep
im = bpy.data.images.new("jay_base", TEX, TEX, alpha=False, float_buffer=True)
mim = bpy.data.images.new("jay_mask", TEX, TEX, alpha=False, float_buffer=True)
mim.colorspace_settings.name = "Non-Color"
base = np.ones((TEX, TEX, 4), np.float32); base[..., :3] = C8
mpx = np.ones((TEX, TEX, 4), np.float32); mpx[..., 0] = R8; mpx[..., 1] = G8; mpx[..., 2] = B8
im.pixels.foreach_set(base.ravel()); mim.pixels.foreach_set(mpx.ravel())
for imx in (im, mim):
    imx.use_fake_user = True
    st = sc.render.image_settings
    st.file_format = 'PNG'; st.color_mode = 'RGB'; st.color_depth = '8'; st.compression = 90
    sc.display_settings.display_device = 'sRGB'
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    sc.view_settings.exposure = 0; sc.view_settings.gamma = 1
    imx.save_render(os.path.join(WORK, imx.name + ".png"), scene=sc)
# a material that shows the colour (for looks from this file)
mat = bpy.data.materials.new("jay"); mat.use_nodes = True
tn = mat.node_tree.nodes.new("ShaderNodeTexImage"); tn.image = im
mat.node_tree.links.new(tn.outputs["Color"], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
mat.node_tree.nodes.active = tn
me.materials.clear(); me.materials.append(mat)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "mesh.blend"))
print("SAVED mesh.blend")
