"""Looks at a work file: textured and part-coloured views (Workbench), whole body and head.

blender -b work/mesh.blend --python look.py -- <outdir> [clip:frame ...]
On mesh.blend the parts come from the face attribute `part`; on rig/anim.blend from the part objects.
"""
import bpy, os, sys, math
import numpy as np
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import spec
args = sys.argv[sys.argv.index("--") + 1:]
out = args[0]; os.makedirs(out, exist_ok=True)
sc = bpy.context.scene
WORK = os.path.join(HERE, "work")
base = bpy.data.images.load(os.path.join(WORK, "langur_base.png"), check_existing=True)
mat = bpy.data.materials.new("look"); mat.use_nodes = True
tex = mat.node_tree.nodes.new("ShaderNodeTexImage"); tex.image = base
mat.node_tree.links.new(tex.outputs[0], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
mat.node_tree.nodes.active = tex
COLS = [(0.8, 0.5, 0.2), (0.9, 0.8, 0.3), (0.9, 0.2, 0.2), (0.3, 0.8, 0.3), (0.3, 0.6, 0.9), (0.6, 0.3, 0.8),
        (0.2, 0.7, 0.7), (0.9, 0.5, 0.7), (0.5, 0.5, 0.2), (0.4, 0.4, 0.9)]
meshes = [o for o in sc.objects if o.type == 'MESH' and not o.name.endswith(".thread")]
for o in meshes:
    o.data.materials.clear(); o.data.materials.append(mat)
    if "part" in o.data.attributes:
        pa = np.array([d.value for d in o.data.attributes["part"].data])
        ca = o.data.color_attributes.new("pc", 'FLOAT_COLOR', 'CORNER')
        cols = np.zeros((len(o.data.loops), 4));
        for p in o.data.polygons:
            for li in p.loop_indices:
                cols[li, :3] = COLS[pa[p.index]]; cols[li, 3] = 1
        ca.data.foreach_set("color", cols.astype(np.float32).ravel())
    elif o.name in spec.PARTS:
        o.color = COLS[spec.PARTS.index(o.name)] + (1,)
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'


def shot(name, d, w, tgt, res):
    d = Vector(d).normalized(); loc = Vector(tgt) + d * 4
    cam.location = loc; cam.rotation_euler = (Vector(tgt) - loc).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w; sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(out, name + ".png"); bpy.ops.render.render(write_still=True)


def all_views(tag):
    for mode in ("tex", "part"):
        if mode == "tex":
            sh.color_type = 'TEXTURE'
        else:
            sh.color_type = 'VERTEX' if any("pc" in o.data.color_attributes for o in meshes) else 'OBJECT'
        shot(f"{tag}{mode}_side", (1, 0, 0.05), 1.75, (0, 0.22, 0.32), (1050, 500))
        shot(f"{tag}{mode}_q3", (-0.75, -0.8, 0.3), 1.3, (0, 0.05, 0.32), (900, 650))
        shot(f"{tag}{mode}_back", (0.6, 0.8, 0.5), 1.3, (0, 0.15, 0.32), (900, 650))
        shot(f"{tag}{mode}_under", (0.3, -0.2, -1), 1.3, (0, 0.15, 0.32), (900, 650))
    sh.color_type = 'TEXTURE'
    shot(f"{tag}head_front", (0, -1, 0.05), 0.24, (0, -0.5, 0.5), (500, 500))
    shot(f"{tag}head_q3", (-0.7, -1, 0.15), 0.26, (0, -0.48, 0.5), (500, 500))


rig = next((o for o in sc.objects if o.type == 'ARMATURE'), None)
if len(args) > 1 and rig:
    for a in args[1:]:
        clip, sec = a.split(":")
        rig.animation_data.action = bpy.data.actions[clip]
        sc.frame_set(int(round(float(sec) * 30)))
        all_views(f"{clip}_{sec}_")
else:
    all_views("")
