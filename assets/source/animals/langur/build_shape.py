"""Step 1 of the langur: the body as one closed surface, from the signed distance field in sdf.py (spec.GROUPS).

The field is sampled on a 3 mm grid and turned into a mesh by OpenVDB (bundled with Blender). Writes
work/shape.blend with the object `langur_high`, and with `-- views` also grey views into the scratch folder given.
"""
import bpy, bmesh, os, sys, math, importlib
import numpy as np
import openvdb
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec, sdf
importlib.reload(spec); importlib.reload(sdf)
WORK = os.path.join(HERE, "work")
os.makedirs(WORK, exist_ok=True)
VOX = 0.003
LO = np.array((-0.15, -0.62, -0.012))
HI = np.array((0.15, 1.08, 0.72))

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
n = np.ceil((HI - LO) / VOX).astype(int) + 1
# keep x symmetric: an odd count with x = 0 on the middle sample
if n[0] % 2 == 0:
    n[0] += 1
LO[0] = -VOX * (n[0] // 2)
xs, ys, zs = [LO[i] + VOX * np.arange(n[i]) for i in range(3)]
grid = np.empty(n, np.float32)
X, Z = np.meshgrid(xs, zs, indexing="ij")
for j, y in enumerate(ys):
    P = np.stack([X, np.full_like(X, y), Z], -1)
    grid[:, j, :] = sdf.field(P)
print("SDF grid", n, "inside", int((grid < 0).sum()))
g = openvdb.FloatGrid(0.05)
g.copyFromArray(grid)
pts, tris, quads = g.convertToPolygons(isovalue=0.0, adaptivity=0.0)
pts = np.asarray(pts, float) * VOX + LO
faces = [tuple(t) for t in np.asarray(tris).tolist()] + [tuple(q) for q in np.asarray(quads).tolist()]
me = bpy.data.meshes.new("langur_high")
me.from_pydata(pts.tolist(), [], faces)
me.validate()
ob = bpy.data.objects.new("langur_high", me)
sc.collection.objects.link(ob)
bm = bmesh.new(); bm.from_mesh(me)
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
bm.to_mesh(me); bm.free()
print("HIGH verts", len(me.vertices), "faces", len(me.polygons))
mn = pts.min(0); mx = pts.max(0)
print("BBOX", np.round(mn, 3), np.round(mx, 3))
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "shape.blend"))
print("SAVED shape.blend")

if "--" in sys.argv and len(sys.argv) > sys.argv.index("--") + 1:
    out = sys.argv[sys.argv.index("--") + 1]
    os.makedirs(out, exist_ok=True)
    sc.render.engine = 'BLENDER_WORKBENCH'
    sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'SINGLE'; sh.single_color = (0.7, 0.68, 0.62)
    sh.show_object_outline = True
    sc.view_settings.view_transform = 'Standard'
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.type = 'ORTHO'

    def shot(name, d, w, tgt, res=(900, 600)):
        d = Vector(d).normalized(); loc = Vector(tgt) + d * 4
        cam.location = loc; cam.rotation_euler = (Vector(tgt) - loc).to_track_quat('-Z', 'Y').to_euler()
        cam.data.ortho_scale = w; sc.render.resolution_x, sc.render.resolution_y = res
        sc.render.filepath = os.path.join(out, name + ".png"); bpy.ops.render.render(write_still=True)
    shot("shape_side", (1, 0, 0), 1.75, (0, 0.22, 0.35), (1050, 500))
    shot("shape_front", (0, -1, 0), 0.8, (0, 0, 0.36), (600, 600))
    shot("shape_q3", (-0.75, -0.8, 0.3), 1.6, (0, 0.15, 0.35), (900, 600))
    shot("shape_head", (0, -1, 0.05), 0.24, (0, -0.5, 0.505), (600, 600))
    shot("shape_head_q3", (-0.7, -1, 0.15), 0.28, (0, -0.48, 0.505), (600, 600))
    shot("shape_top", (0, 0, 1), 1.75, (0, 0.22, 0.35), (1050, 400))
