"""Step 2 of the jay: the body shell and the legs, at real size. Reads work/prep.blend, writes work/shape.blend.

- shell: the source's belly, back and head, with the wing flaps, tail plate, mouth lining and legs taken off and the
  holes closed; the head (and bill) enlarged by HEAD_GROW about the skull for a slight caricature; then voxel
  remeshed, made exactly symmetric and decimated to about SHELL_TRIS.
- legs: the source's bare legs and feet, decimated, each leg's top ring pushed up into the body and capped.
Then everything is scaled so bill tip to tail tip is 0.30 m and moved so the origin is on the ground (the lowest toe)
under the middle of the body. The tail tip is the source's (the new tail in build_mesh.py ends there).
"""
import bpy, bmesh, math, os
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(HERE, "work")
LABELS = ["belly", "back", "head", "mouth", "wing", "tail", "leg", "foot"]
HEAD_GROW = 1.16
SKULL = Vector((0.0, -0.052, 0.158))          # skull centre in prep.blend coordinates
VOXEL = 0.001
SHELL_TRIS = 3000
LEG_TRIS = 560                                 # both legs
TORSO_X = 0.84                                 # torso width kept
LEG_X = 0.78                                   # legs moved in with it
LENGTH = 0.30                                  # bill tip to tail tip

bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "prep.blend"))
sc = bpy.context.scene
src = bpy.data.objects["jay_src"]


def activate(ob):
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def new_obj(name, bm):
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob)
    return ob


def piece(keep):
    bm = bmesh.new(); bm.from_mesh(src.data)
    lab = bm.faces.layers.int["src"]
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if LABELS[f[lab]] not in keep], context='FACES')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    return bm


# the tail tip of the source: the far end of the tail plate (kept as the bird's length end)
bm = piece(("tail",))
tail_tip = max((v.co.copy() for v in bm.verts), key=lambda p: p.y)
tail_base = min((v.co.copy() for v in bm.verts), key=lambda p: p.y)
bm.free()

# ---------------------------------------------------------------- shell
bm = piece(("belly", "back", "head"))
bmesh.ops.holes_fill(bm, edges=[e for e in bm.edges if e.is_boundary], sides=64)
print("SHELL boundary after fill", sum(1 for e in bm.edges if e.is_boundary))
for v in bm.verts:
    p = v.co
    w = np.clip((p.z - 0.105) / 0.035, 0, 1) * np.clip((-0.005 - p.y) / 0.03, 0, 1)
    w = w * w * (3 - 2 * w)
    v.co = SKULL + (p - SKULL) * (1 + (HEAD_GROW - 1) * w)
# the torso is slimmer than the source's (whose wing flaps sat outside it): narrow it, not the head
for v in bm.verts:
    p = v.co
    hw = np.clip((p.z - 0.105) / 0.035, 0, 1) * np.clip((-0.005 - p.y) / 0.03, 0, 1)
    v.co.x *= 1 - (1 - TORSO_X) * (1 - hw * hw * (3 - 2 * hw))
# as a signed distance field: blurred hard over the flanks (the old wing roots left dents and creases there), a
# little elsewhere, not at all on the face; made exactly symmetric; meshed again
import openvdb
P = np.array([v.co[:] for v in bm.verts])
T = np.array([[v.index for v in f.verts] for f in bmesh.ops.triangulate(bm, faces=bm.faces[:])["faces"]], dtype=np.uint32)
bm.free()
nx = int(np.ceil(np.abs(P[:, 0]).max() / VOXEL)) + 14
lo = np.array([-nx, int(np.floor(P[:, 1].min() / VOXEL)) - 14, int(np.floor(P[:, 2].min() / VOXEL)) - 14])
hi = np.array([nx, int(np.ceil(P[:, 1].max() / VOXEL)) + 14, int(np.ceil(P[:, 2].max() / VOXEL)) + 14])
HW = 12.0
g = openvdb.FloatGrid.createLevelSetFromPolygons((P / VOXEL - lo).astype(np.float32), triangles=T, halfWidth=HW)
F = np.zeros(tuple(hi - lo + 1), np.float32)
g.copyToArray(F)
F = np.where(np.isfinite(F), F, HW)
F = 0.5 * (F + F[::-1])


def gauss(A, sig):
    r = int(3 * sig); k = np.exp(-0.5 * (np.arange(-r, r + 1) / sig) ** 2); k /= k.sum()
    for ax in range(3):
        A = np.apply_along_axis(lambda m: np.convolve(np.pad(m, r, mode='edge'), k, mode='valid'), ax, A)
    return A


ii, jj, kk = np.meshgrid(*[np.arange(n) for n in F.shape], indexing="ij")
X = (ii + lo[0]) * VOXEL; Y = (jj + lo[1]) * VOXEL; Z = (kk + lo[2]) * VOXEL
flank = (np.clip((np.abs(X) - 0.008) / 0.012, 0, 1) * np.clip((Y + 0.05) / 0.025, 0, 1) * np.clip((0.125 - Y) / 0.03, 0, 1)
         * np.clip((Z - 0.035) / 0.02, 0, 1) * np.clip((0.16 - Z) / 0.03, 0, 1))
face = np.clip((Z - 0.12) / 0.02, 0, 1) * np.clip((-0.03 - Y) / 0.02, 0, 1)
F1 = gauss(F, 1.2)
F4 = gauss(F, 4.0)
F = F * face + F1 * (1 - face)
F = F * (1 - flank) + F4 * flank
g2 = openvdb.FloatGrid(HW); g2.copyFromArray(F.astype(np.float32))
pts, tris, quads = g2.convertToPolygons(isovalue=0.0, adaptivity=0.0)
pts = (np.asarray(pts, float) + lo) * VOXEL
faces = [tuple(t) for t in np.asarray(tris).tolist()] + [tuple(q) for q in np.asarray(quads).tolist()]
me = bpy.data.meshes.new("shell"); me.from_pydata(pts.tolist(), [], faces)
shell = bpy.data.objects.new("shell", me); sc.collection.objects.link(shell)
bm = bmesh.new(); bm.from_mesh(me)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
bm.to_mesh(me); bm.free()
activate(shell)
x = np.array([v.co.x for v in shell.data.vertices]); print("SHELL symmetric x", x.min().round(4), x.max().round(4))
tris0 = sum(len(p.vertices) - 2 for p in shell.data.polygons)
m = shell.modifiers.new("dec", 'DECIMATE'); m.decimate_type = 'COLLAPSE'; m.ratio = SHELL_TRIS / tris0
m.use_symmetry = True; m.symmetry_axis = 'X'; m.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier="dec")
print("SHELL tris", tris0, "->", len(shell.data.polygons))

# ---------------------------------------------------------------- legs
bm = piece(("leg", "foot"))
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
for v in bm.verts:
    v.co.x *= LEG_X
legs = new_obj("legs", bm)
activate(legs)
tris0 = sum(len(p.vertices) - 2 for p in legs.data.polygons)
m = legs.modifiers.new("dec", 'DECIMATE'); m.decimate_type = 'COLLAPSE'; m.ratio = LEG_TRIS / tris0
m.use_symmetry = True; m.symmetry_axis = 'X'; m.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier="dec")
bm = bmesh.new(); bm.from_mesh(legs.data)
top = [e for e in bm.edges if e.is_boundary and min(v.co.z for v in e.verts) > 0.03]
r = bmesh.ops.extrude_edge_only(bm, edges=top)
nv = [g for g in r["geom"] if isinstance(g, bmesh.types.BMVert)]
for v in nv:
    v.co.z += 0.012
bmesh.ops.holes_fill(bm, edges=[e for e in bm.edges if e.is_boundary], sides=32)
bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
print("LEGS boundary", sum(1 for e in bm.edges if e.is_boundary), "tris", len(bm.faces))
bm.to_mesh(legs.data); bm.free()

# ---------------------------------------------------------------- size and origin
co = np.array([v.co[:] for v in shell.data.vertices])
bill = co[co[:, 1].argmin()]
L = tail_tip.y - bill[1]
k = LENGTH / L
ground = min(v.co.z for v in legs.data.vertices)
# the middle of the body: halfway from the breast to the base of the tail, below the bulk of the torso
torso = co[(co[:, 2] < 0.12)]
front = torso[:, 1].min()
mid_y = (front + tail_base.y) / 2
M = Matrix.Scale(k, 4) @ Matrix.Translation((0, -mid_y, -ground))
for ob in (shell, legs):
    ob.data.transform(M)
    ob.data.update()
src.data.transform(M)
tt = M @ tail_tip; tb = M @ tail_base
sc["tail_tip"] = list(tt); sc["tail_base"] = list(tb)
sc["scale"] = k
print("SIZE scale", round(k, 4), "bill y", round((M @ Vector(bill)).y, 4), "tail tip", [round(v, 4) for v in tt],
      "tail base", [round(v, 4) for v in tb])
for ob in (shell, legs):
    c = np.array([v.co[:] for v in ob.data.vertices]); print("BBOX", ob.name, c.min(0).round(4), c.max(0).round(4))
src.hide_render = True
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "shape.blend"))
print("SAVED shape.blend")
