"""Look at work/mesh.blend (one mesh, part tags) or work/rig.blend: colour, mask or part views.

blender -b --factory-startup --python look.py -- <blend> <out_prefix> <colour|mask|parts> [views]"""
import bpy, os, sys, math
import numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
blend, prefix, mode = a[0], a[1], a[2]
views = a[3].split(",") if len(a) > 3 else ["front", "side", "q3", "back", "under", "head"]
bpy.ops.wm.open_mainfile(filepath=blend)
WORK = os.path.dirname(os.path.abspath(blend))
sc = bpy.context.scene
obs = [o for o in sc.objects if o.type == 'MESH']
PAL = [(0.6, 0.6, 0.6), (0.9, 0.3, 0.2), (0.2, 0.9, 0.3), (0.2, 0.4, 1.0), (1.0, 0.9, 0.1), (0.9, 0.2, 0.9),
       (0.1, 0.9, 0.9), (1.0, 0.55, 0.1), (0.5, 0.2, 0.9), (0.2, 0.5, 0.2)]
import importlib
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spec
if mode in ("colour", "mask"):
    im = bpy.data.images.load(os.path.join(WORK, "bear_base.png" if mode == "colour" else "bear_mask.png"))
    if mode == "mask":
        im.colorspace_settings.name = "Non-Color"
    mat = bpy.data.materials.new("look"); mat.use_nodes = True
    t = mat.node_tree.nodes.new("ShaderNodeTexImage"); t.image = im; t.interpolation = 'Closest'
    mat.node_tree.links.new(t.outputs[0], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
    mat.node_tree.nodes.active = t
    for o in obs:
        o.data.materials.clear(); o.data.materials.append(mat)
else:
    for o in obs:
        me = o.data
        if "part" in me.attributes:
            pa = np.array([d.value for d in me.attributes["part"].data])
            me.materials.clear()
            for i, c in enumerate(PAL):
                m = bpy.data.materials.new(f"p{i}"); m.diffuse_color = (*c, 1); me.materials.append(m)
            for p in me.polygons:
                p.material_index = int(pa[p.index])
        elif o.name in spec.PARTS:
            m = bpy.data.materials.new(o.name); m.diffuse_color = (*PAL[spec.PARTS.index(o.name)], 1)
            o.data.materials.clear(); o.data.materials.append(m)
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'
sh.color_type = 'TEXTURE' if mode in ("colour", "mask") else 'MATERIAL'
sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
V = {"front": ((0, -3, 0.5), (0, 0, 0.45), 1.2), "side": ((3, 0, 0.5), (0, 0.02, 0.45), 1.8),
     "q3": ((-2.2, -2.4, 1.3), (0, -0.05, 0.45), 1.8), "back": ((0.4, 3, 0.8), (0, 0, 0.45), 1.3),
     "under": ((1.0, 0.0, -2.5), (0, 0, 0.4), 1.8), "head": ((-1.0, -2.0, 0.9), (0, -0.6, 0.56), 0.5),
     "headside": ((2, -0.6, 0.56), (0, -0.6, 0.56), 0.45), "top": ((0, 0, 3), (0, 0, 0.5), 1.8),
     "earback": ((0.9, 0.9, 1.5), (0, -0.48, 0.70), 0.55)}
sc.render.resolution_x, sc.render.resolution_y = 1000, 800
for v in views:
    loc, tgt, w = V[v]
    cam.location = loc; cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w
    sc.render.filepath = f"{prefix}_{mode}_{v}.png"
    bpy.ops.render.render(write_still=True)
print("LOOK done")
