"""Close renders of chosen clip frames, several views each, tiled into one image (for judging poses).

blender -b work/anim.blend --python poses.py -- <out.png> <view,view> <clip:seconds> [clip:seconds ...]"""
import bpy, os, sys, bmesh
import numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
out, views, shots = a[0], a[1].split(","), a[2:]
sc = bpy.context.scene
rig = bpy.data.objects["bear"]
im = bpy.data.images.load(os.path.join(os.path.dirname(bpy.data.filepath), "bear_base.png"))
for o in sc.objects:
    if o.type == 'MESH':
        for m in o.data.materials:
            for n in m.node_tree.nodes:
                if n.type == 'TEX_IMAGE':
                    n.image = im; m.node_tree.nodes.active = n
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
me = bpy.data.meshes.new("g"); bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=12, y_segments=12, size=1.5); bm.to_mesh(me)
g = bpy.data.objects.new("ground", me); sc.collection.objects.link(g)
gi = bpy.data.images.new("gtex", 2, 2); gi.pixels.foreach_set([0.18, 0.2, 0.18, 1] * 4)
gm = bpy.data.materials.new("gm"); gm.use_nodes = True
t = gm.node_tree.nodes.new("ShaderNodeTexImage"); t.image = gi; gm.node_tree.nodes.active = t
me.materials.append(gm)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
VIEWS = {"side": ((4, 0.0, 0.8), (0, 0.0, 0.8), 2.2), "q3": ((-2.6, -2.8, 1.7), (0, 0.0, 0.7), 2.2),
         "front": ((0.0, -4, 0.9), (0, 0, 0.8), 2.0), "back": ((0.6, 4, 1.2), (0, 0, 0.8), 2.0),
         "q3r": ((2.6, -2.8, 1.7), (0, 0.0, 0.7), 2.2), "top": ((0, 0.0, 4), (0, 0.01, 0), 2.2),
         "q3h": ((-1.6, -2.0, 1.3), (0, -0.40, 0.55), 1.0), "chest": ((-0.8, -3, 1.1), (0, 0.1, 1.05), 1.3)}
W, H = 520, 520
sc.render.resolution_x, sc.render.resolution_y = W, H
tmp = os.path.join(os.path.dirname(out), "_tmp_pose.png")
rows = []
for shot in shots:
    clip, sec = shot.split(":")
    act = bpy.data.actions[clip]; rig.animation_data.action = act
    if act.slots:
        rig.animation_data.action_slot = act.slots[0]
    sc.frame_set(int(round(float(sec) * 30)))
    row = []
    for v in views:
        loc, tgt, w = VIEWS[v]
        cam.location = loc; cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
        cam.data.ortho_scale = w
        sc.render.filepath = tmp; bpy.ops.render.render(write_still=True)
        imr = bpy.data.images.load(tmp); px = np.array(imr.pixels[:]).reshape(H, W, 4); bpy.data.images.remove(imr)
        px[:, :2, :3] = 0.5; px[:2, :, :3] = 0.5
        row.append(px)
    rows.append(np.concatenate(row, 1))
sheet = np.concatenate(rows[::-1], 0)
img = bpy.data.images.new("sheet", sheet.shape[1], sheet.shape[0], alpha=True)
img.pixels.foreach_set(sheet.ravel().astype(np.float32))
img.filepath_raw = out; img.file_format = 'PNG'; img.save()
os.remove(tmp)
print("POSES", out)
