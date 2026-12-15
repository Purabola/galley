"""Orthographic reference views with a 10 cm grid (5 cm on close-ups), for placing bones and face points."""
import bpy, math, os, sys
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
blend = sys.argv[sys.argv.index("--") + 1]
outdir = sys.argv[sys.argv.index("--") + 2]
bpy.ops.wm.open_mainfile(filepath=blend)
sc = bpy.context.scene
os.makedirs(outdir, exist_ok=True)
def grid(name, axis, at, step, lo, hi, color):
    import bmesh
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    n = int(round((hi[0] - lo[0]) / step)); m = int(round((hi[1] - lo[1]) / step))
    def P(a, b):
        if axis == 'X': return (at, a, b)
        if axis == 'Y': return (a, at, b)
        return (a, b, at)
    for i in range(n + 1):
        a = lo[0] + i * step; v1 = bm.verts.new(P(a, lo[1])); v2 = bm.verts.new(P(a, hi[1])); bm.edges.new((v1, v2))
    for j in range(m + 1):
        b = lo[1] + j * step; v1 = bm.verts.new(P(lo[0], b)); v2 = bm.verts.new(P(hi[0], b)); bm.edges.new((v1, v2))
    bm.to_mesh(me); ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob)
    mod = ob.modifiers.new("w", 'SKIN') if False else None
    ob.color = color
    return ob
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.render.film_transparent = False
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
views = {
  # name: (cam location, look dir, ortho width, res, grid axis, grid at, step, lo, hi)
  'side':  ((3, 0.2, 0.6), (-1, 0, 0), 2.4, (1600, 800), 'X', -0.4, 0.1, (-1.1, -0.1), (1.3, 1.3)),
  'front': ((0, -3, 0.6), (0, 1, 0), 1.3, (1000, 1000), 'Y', 1.3, 0.1, (-0.6, -0.1), (0.6, 1.3)),
  'top':   ((0, 0.2, 3), (0, 0, -1), 2.4, (1600, 600), 'Z', -0.05, 0.1, (-0.5, -1.1), (0.5, 1.3)),
  'head_side': ((3, -0.72, 0.9), (-1, 0, 0), 0.6, (1200, 1200), 'X', -0.4, 0.05, (-1.1, 0.4), (-0.4, 1.3)),
  'head_front': ((0, -3, 0.9), (0, 1, 0), 0.6, (1200, 1200), 'Y', 0.0, 0.05, (-0.3, 0.5), (0.3, 1.2)),
}
only = sys.argv[sys.argv.index("--") + 3].split(",") if len(sys.argv) > sys.argv.index("--") + 3 else list(views)
for name in only:
    loc, d, w, res, ax, at, st, lo, hi = views[name]
    g = grid('grid_' + name, ax, at, st, lo, hi, (1, 0, 0, 1))
    cam.location = loc; cam.rotation_euler = Vector(d).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(outdir, name + '.png')
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(g)
    print('VIEW', name, 'centre', loc, 'width_m', w, 'px', res, 'm_per_px', w / max(res))
