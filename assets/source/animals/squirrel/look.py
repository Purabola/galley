"""Looks at work/mesh.blend (or rig/anim .blend): parts in flat colours, the colour texture and the mask.

blender -b work/mesh.blend --python look.py -- <outdir> [object-name]
"""
import bpy, os, sys
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
outdir = a[0]
os.makedirs(outdir, exist_ok=True)
sc = bpy.context.scene
HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(HERE, "work")
obs = [o for o in sc.objects if o.type == 'MESH' and not o.name.endswith("thread")]
cols = [(0.8, 0.5, 0.2), (0.9, 0.8, 0.3), (0.9, 0.2, 0.2), (0.3, 0.8, 0.3), (0.3, 0.6, 0.9), (0.6, 0.3, 0.8),
        (0.2, 0.7, 0.7), (0.9, 0.5, 0.7), (0.5, 0.5, 0.2), (0.4, 0.4, 0.9)]
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'


def shot(name, d, w, tgt=(0, 0.02, 0.14), res=(800, 800)):
    loc = Vector(tgt) + Vector(d).normalized()
    cam.location = loc; cam.rotation_euler = (Vector(tgt) - loc).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w; sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(outdir, name + ".png"); bpy.ops.render.render(write_still=True)


def set_image(path, noncolor=False):
    img = bpy.data.images.load(path, check_existing=True)
    if noncolor:
        img.colorspace_settings.name = "Non-Color"
    for o in obs:
        for m in o.data.materials:
            for n in m.node_tree.nodes:
                if n.type == 'TEX_IMAGE':
                    n.image = img; m.node_tree.nodes.active = n


HEAD = (0, -0.13, 0.12)
VIEWS = {"side": (1, 0, 0), "q3": (-0.8, -0.8, 0.35), "front": (0, -1, 0.1), "back": (0.3, 1, 0.5), "top": (0, 0.01, 1),
         "under": (0.2, 0.1, -1)}
# parts
if "part" in obs[0].data.attributes and len(obs) == 1:
    sh.color_type = 'VERTEX'
    me = obs[0].data
    ca = me.color_attributes.new("pc", 'BYTE_COLOR', 'CORNER')
    pa = me.attributes["part"].data
    for p in me.polygons:
        c = cols[pa[p.index].value]
        for li in p.loop_indices:
            ca.data[li].color = c + (1,)
    me.color_attributes.active_color = ca
else:
    sh.color_type = 'OBJECT'
    parts = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]
    for o in obs:
        if o.name in parts:
            o.color = cols[parts.index(o.name)] + (1,)
for n, d in VIEWS.items():
    shot("parts_" + n, d, 0.42)
shot("parts_head", (-0.6, -1, 0.4), 0.11, HEAD)
sh.color_type = 'TEXTURE'
set_image(os.path.join(WORK, "squirrel_base.png"))
for n, d in VIEWS.items():
    shot("base_" + n, d, 0.42)
shot("base_head", (-0.6, -1, 0.4), 0.11, HEAD)
shot("base_headside", (1, -0.2, 0.1), 0.11, HEAD)
sh.light = 'FLAT'
set_image(os.path.join(WORK, "squirrel_mask.png"), True)
for n in ("q3", "top", "under", "back"):
    shot("mask_" + n, VIEWS[n], 0.42)
shot("mask_head", (-0.6, -1, 0.4), 0.11, HEAD)
shot("mask_headfront", (0, -1, 0.1), 0.11, HEAD)
