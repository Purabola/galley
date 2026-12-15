"""Orthographic reference views with a 1 cm grid (5 mm on close-ups), for placing bones and face points.
blender -b --factory-startup --python refviews.py -- <file.blend> <outdir> [view,view]"""
import bpy, os, sys
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
blend, outdir = a[0], a[1]
bpy.ops.wm.open_mainfile(filepath=blend)
sc = bpy.context.scene
os.makedirs(outdir, exist_ok=True)


def grid(name, axis, at, step, lo, hi):
    import bmesh
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    n = int(round((hi[0] - lo[0]) / step)); m = int(round((hi[1] - lo[1]) / step))
    def P(u, v):
        return (at, u, v) if axis == 'X' else (u, at, v) if axis == 'Y' else (u, v, at)
    for i in range(n + 1):
        u = lo[0] + i * step; bm.edges.new((bm.verts.new(P(u, lo[1])), bm.verts.new(P(u, hi[1]))))
    for j in range(m + 1):
        v = lo[1] + j * step; bm.edges.new((bm.verts.new(P(lo[0], v)), bm.verts.new(P(hi[0], v))))
    bm.to_mesh(me); ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob)
    return ob


sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'OBJECT'; sh.show_object_outline = True
for o in sc.objects:
    if o.type == 'MESH':
        o.color = (0.8, 0.8, 0.8, 1)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
views = {
    'side': ((0.4, 0.05, 0.07), (-1, 0, 0), 0.36, (1800, 900), 'X', -0.1, 0.01, (-0.12, -0.01), (0.24, 0.17)),
    'front': ((0, -0.5, 0.07), (0, 1, 0), 0.16, (1000, 1000), 'Y', 0.3, 0.01, (-0.08, -0.01), (0.08, 0.16)),
    'top': ((0, 0.05, 0.5), (0, 0, -1), 0.36, (1800, 700), 'Z', -0.01, 0.01, (-0.07, -0.12), (0.07, 0.24)),
    'head_side': ((0.4, -0.06, 0.11), (-1, 0, 0), 0.09, (1200, 1200), 'X', -0.1, 0.005, (-0.11, 0.06), (-0.01, 0.16)),
    'head_front': ((0, -0.5, 0.11), (0, 1, 0), 0.09, (1200, 1200), 'Y', 0.3, 0.005, (-0.045, 0.06), (0.045, 0.16)),
    'head_top': ((0, -0.06, 0.5), (0, 0, -1), 0.09, (1200, 1200), 'Z', -0.01, 0.005, (-0.045, -0.11), (0.045, -0.01)),
}
only = a[2].split(",") if len(a) > 2 else list(views)
for name in only:
    loc, d, w, res, ax, at, st, lo, hi = views[name]
    g = grid('grid_' + name, ax, at, st, lo, hi); g.color = (1, 0, 0, 1)
    cam.location = loc; cam.rotation_euler = Vector(d).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(outdir, name + '.png')
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(g)
    print('VIEW', name, 'centre', loc, 'width_m', w)
