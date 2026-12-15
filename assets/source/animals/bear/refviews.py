"""Orthographic reference views with a 10 cm grid (5 cm on close-ups), for placing bones and face points.

blender -b --factory-startup --python refviews.py -- <file.blend> <outdir> [view,view]"""
import bpy, math, os, sys, bmesh
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
blend, outdir = a[0], a[1]
bpy.ops.wm.open_mainfile(filepath=blend)
sc = bpy.context.scene
os.makedirs(outdir, exist_ok=True)
HEAD_Y = float(os.environ.get("HEAD_Y", "-0.62")); HEAD_Z = float(os.environ.get("HEAD_Z", "0.6"))


def grid(name, axis, at, step, lo, hi, th=0.0012):
    """Grid lines as thin quads (Workbench does not draw loose edges)."""
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    n = int(round((hi[0] - lo[0]) / step)); m = int(round((hi[1] - lo[1]) / step))

    def P(u, w):
        return (at, u, w) if axis == 'X' else (u, at, w) if axis == 'Y' else (u, w, at)
    for i in range(n + 1):
        u = lo[0] + i * step; t = th * (2.5 if abs(u * 10 - round(u * 10)) < 1e-6 else 1)
        bm.faces.new([bm.verts.new(P(*q)) for q in ((u - t, lo[1]), (u + t, lo[1]), (u + t, hi[1]), (u - t, hi[1]))])
    for j in range(m + 1):
        w = lo[1] + j * step; t = th * (2.5 if abs(w * 10 - round(w * 10)) < 1e-6 else 1)
        bm.faces.new([bm.verts.new(P(*q)) for q in ((lo[0], w - t), (hi[0], w - t), (hi[0], w + t), (lo[0], w + t))])
    bm.to_mesh(me); ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob)
    return ob


sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sh.show_backface_culling = False
sh.show_xray = os.environ.get("XRAY") == "1"
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
hy, hz = HEAD_Y, HEAD_Z
views = {
    'side':  ((3, 0.05, 0.5), (-1, 0, 0), 2.0, (1600, 900), 'X', -0.4, 0.1, (-0.9, -0.1), (1.0, 1.1)),
    'front': ((0, -3, 0.5), (0, 1, 0), 1.2, (1000, 1000), 'Y', 1.0, 0.1, (-0.6, -0.1), (0.6, 1.1)),
    'top':   ((0, 0.05, 3), (0, 0, -1), 2.0, (900, 1600), 'Z', -0.05, 0.1, (-0.5, -0.9), (0.5, 1.0)),
    'back':  ((0, 3, 0.5), (0, -1, 0), 1.2, (1000, 1000), 'Y', -1.0, 0.1, (-0.6, -0.1), (0.6, 1.1)),
    'head_side': ((3, hy, hz), (-1, 0, 0), 0.6, (1200, 1200), 'X', -0.4, 0.05, (hy - 0.3, hz - 0.3), (hy + 0.3, hz + 0.3)),
    'head_front': ((0, -3, hz), (0, 1, 0), 0.6, (1200, 1200), 'Y', 0.3, 0.05, (-0.3, hz - 0.3), (0.3, hz + 0.3)),
    'head_top': ((0, hy, 3), (0, 0, -1), 0.6, (1200, 1200), 'Z', -0.05, 0.05, (-0.3, hy - 0.3), (0.3, hy + 0.3)),
}
only = a[2].split(",") if len(a) > 2 else list(views)
for name in only:
    loc, d, w, res, ax, at, st, lo, hi = views[name]
    g = grid('grid_' + name, ax, at, st, lo, hi, th=w * 0.0006)
    cam.location = loc; cam.rotation_euler = Vector(d).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(outdir, name + '.png')
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(g)
    print('VIEW', name, 'centre', loc, 'width_m', w, 'px', res, 'm_per_px', w / max(res))
