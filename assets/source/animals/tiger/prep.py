"""Step 1 of the tiger: import Vavtrudner's "Tiger" (CC-BY 4.0), weld, face -Y (glTF +Z), scale to a 1.9 m body,
origin on the ground under the middle of the body. Writes work/prep.blend."""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "candidates/a_vavtrudner/scene.gltf")
os.makedirs(os.path.join(HERE, "work"), exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
mw = ob.matrix_world.copy()
for o in list(bpy.data.objects):
    if o is not ob: bpy.data.objects.remove(o)
ob.parent = None
ob.data.transform(mw)
ob.matrix_world = Matrix()
ob.name = ob.data.name = "tiger_src"
bm = bmesh.new(); bm.from_mesh(ob.data)
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
# the source faces +X; turn it to face -Y (glTF +Z)
bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.radians(-90), 3, 'Z'))
co = np.array([v.co[:] for v in bm.verts])
zmin, zmax = co[:, 2].min(), co[:, 2].max(); H = zmax - zmin
W = co[:, 0].max() - co[:, 0].min()
nose = co[:, 1].min()
# rump: the farthest-back slice still tall and wide like the body (the tail is thin across, even where it hangs)
ys = np.linspace(nose, co[:, 1].max(), 200); rump = nose
for y in ys:
    s = co[np.abs(co[:, 1] - y) < 0.004]
    if len(s) and s[:, 2].max() - s[:, 2].min() > H * 0.33 and s[:, 0].max() - s[:, 0].min() > W * 0.4: rump = y
L = rump - nose
k = 1.9 / L
mid = (nose + rump) / 2
xc = (co[:, 0].max() + co[:, 0].min()) / 2
for v in bm.verts:
    v.co = Vector(((v.co.x - xc) * k, (v.co.y - mid) * k, (v.co.z - zmin) * k))
bm.to_mesh(ob.data); bm.free()
ob.data.update()
co = np.array([v.co[:] for v in ob.data.vertices])
print("PREP scale", round(k, 4), "body", round(L * k, 3), "bbox", co.min(0).round(3), co.max(0).round(3), "verts", len(co), "tris", sum(len(p.vertices) - 2 for p in ob.data.polygons))
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "work/prep.blend"))
