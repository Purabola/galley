"""Step 1 of the bear: import ucdavisterc's "American Black Bear" (CC-BY 4.0) in its bind pose, weld, stand it Z up
facing -Y (glTF +Z), scale to a 1.5 m body (nose to rump), origin on the ground under the middle of the body.
Then bigger round ears, a 10% bigger head, 15% longer legs, one level of Catmull-Clark.
Writes work/prep.blend (object bear_src, with the source UVs and the source colour texture)."""
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "source_ucdavisterc/scene.gltf")
FLIP = float(os.environ.get("BEAR_FLIP", "1"))     # which end is the nose, read off the first side view
os.makedirs(os.path.join(HERE, "work"), exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
ob = next(o for o in bpy.data.objects if o.type == 'MESH' and o.parent and o.parent.type == 'ARMATURE')
mw = ob.matrix_world.copy()
for o in list(bpy.data.objects):
    if o is not ob:
        bpy.data.objects.remove(o)
ob.modifiers.clear()
ob.vertex_groups.clear()
ob.parent = None
ob.data.transform(mw)
ob.matrix_world = Matrix()
ob.name = ob.data.name = "bear_src"
# keep the first UV map (the colour texture's); drop the second
while len(ob.data.uv_layers) > 1:
    ob.data.uv_layers.remove(ob.data.uv_layers[-1])
bm = bmesh.new(); bm.from_mesh(ob.data)
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
# the source stands with its up along +Y and its length along Z: turn it Z up, nose to -Y
M = Matrix(((1, 0, 0), (0, 0, -FLIP), (0, 1, 0)))
for v in bm.verts:
    v.co = M @ v.co
co = np.array([v.co[:] for v in bm.verts])
zmin = co[:, 2].min(); H = co[:, 2].max() - zmin
W = co[:, 0].max() - co[:, 0].min()
nose = co[:, 1].min()
# rump: the farthest-back slice still tall and wide like the body (the tail is a small stub)
ys = np.linspace(nose, co[:, 1].max(), 300); rump = nose
for y in ys:
    s = co[np.abs(co[:, 1] - y) < 0.006]
    if len(s) and s[:, 2].max() - s[:, 2].min() > H * 0.30 and s[:, 0].max() - s[:, 0].min() > W * 0.35:
        rump = y
L = rump - nose
k = 1.5 / L
mid = (nose + rump) / 2
xc = (co[:, 0].max() + co[:, 0].min()) / 2
for v in bm.verts:
    v.co = Vector(((v.co.x - xc) * k, (v.co.y - mid) * k, (v.co.z - zmin) * k))

# ---- shape changes (in the 1.5 m frame; measured on work/ref of the plain import)
P = np.array([v.co[:] for v in bm.verts])


def sstep(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


# ears: bigger and rounder (black bears have big round ears; the source's are small and pointed). Scaled about the
# middle of each ear's base, more across than up, so the tip comes out round rather than long.
for sx in (1, -1):
    c = np.array((0.105 * sx, -0.487, 0.622))
    d = np.linalg.norm((P - c) * np.array((1, 1, 0.8)), axis=1)
    w = (1 - sstep(d, 0.050, 0.075)) * sstep(P[:, 2], 0.600, 0.625)
    rel = P - c
    S = np.array((1.65, 1.55, 1.40))
    P = P + w[:, None] * (rel * S - rel)
# head: 10% bigger about the back of the skull, blending out down the neck (ASCII art rewards a slightly big head)
c = np.array((0.0, -0.46, 0.52))
w = 1 - sstep(P[:, 1], -0.50, -0.38)
P = P + w[:, None] * (P - c) * 0.10
# legs: 15% longer below the belly line, so the shoulder stands near 0.9 m and the body is not a low box;
# the head rides up with the neck
zz = np.linspace(-0.1, 1.5, 3201)
g = np.concatenate([[0], np.cumsum((1 + 0.15 * (1 - sstep(zz, 0.34, 0.46)))[:-1] * np.diff(zz))]) + zz[0]
g -= np.interp(0.0, zz, g)                       # the soles stay on the ground
lift = np.interp(P[:, 2], zz, g) - P[:, 2]
top = float(np.interp(1.4, zz, g) - 1.4)
wb = sstep(P[:, 1], -0.52, -0.40)
P[:, 2] += wb * lift + (1 - wb) * top
for v, p in zip(bm.verts, P):
    v.co = Vector(p)
print("PREP lift", round(top, 3))
bm.to_mesh(ob.data); bm.free()
ob.data.update()
# one level of Catmull-Clark: a round silhouette instead of the source's facets (build_mesh decimates it again)
bpy.context.view_layer.objects.active = ob; ob.select_set(True)
m = ob.modifiers.new("sub", 'SUBSURF'); m.levels = m.render_levels = 1; m.uv_smooth = 'PRESERVE_BOUNDARIES'
bpy.ops.object.modifier_apply(modifier="sub")
co = np.array([v.co[:] for v in ob.data.vertices])
print("PREP scale", round(k, 4), "body", round(L * k, 3), "bbox", co.min(0).round(3), co.max(0).round(3), "verts", len(co),
      "tris", sum(len(p.vertices) - 2 for p in ob.data.polygons))
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "work/prep.blend"))
