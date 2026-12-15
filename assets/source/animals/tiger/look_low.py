"""Quick look at work/mesh.blend's LOW mesh with the baked base colour or mask (Workbench, flat)."""
import bpy, math, os, sys
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
which, outdir = a[0], a[1]
views = a[2].split(",") if len(a) > 2 else ["side", "q3", "front", "head"]
sc = bpy.context.scene
for o in sc.objects:
    o.hide_render = o.name not in ("tiger_low",) and not o.name.startswith("part.") and o.name != "head.thread"
low = [o for o in sc.objects if not o.hide_render and o.type == 'MESH']
im = bpy.data.images.load(os.path.join(os.path.dirname(bpy.data.filepath), "tiger_" + which + ".png"), check_existing=False)
if which == "mask": im.colorspace_settings.name = "Non-Color"
for o in low:
    for m in o.data.materials:
        for n in m.node_tree.nodes:
            if n.type == 'TEX_IMAGE':
                n.image = im; m.node_tree.nodes.active = n
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'FLAT' if which == "mask" else 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
V = {"headR": ((-1.6, -2.4, 1.2), 0.55, (900, 900)), "flank": ((3, 0.2, 0.65), 0.7, (900, 900)), "side": ((3, 0.15, 0.6), 2.5, (1200, 640)), "q3": ((-2.2, -2.2, 1.3), 2.6, (1200, 800)),
     "front": ((0, -3, 0.65), 1.4, (800, 800)), "head": ((1.6, -2.4, 1.2), 0.55, (900, 900)),
     "back": ((0.6, 3, 1.2), 1.6, (800, 800)), "top": ((0, 0.15, 3), 2.5, (1200, 640))}
tgt = {"head": Vector((0, -0.8, 0.95)), "headR": Vector((0, -0.8, 0.95)), "flank": Vector((0, 0.2, 0.65))}
for v in views:
    loc, w, res = V[v]
    cam.location = loc; t = tgt.get(v, Vector((0, 0.1, 0.55)))
    cam.rotation_euler = (t - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    cam.data.type = 'ORTHO'; cam.data.ortho_scale = w
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(outdir, f"{which}_{v}.png"); bpy.ops.render.render(write_still=True)
