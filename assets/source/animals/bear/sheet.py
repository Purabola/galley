"""Contact sheet of clips: each row a clip, columns evenly spaced frames. Side, three-quarter, front or back view.

blender -b work/anim.blend --python sheet.py -- <out.png> <side|q3|front|back> [clip,clip]"""
import bpy, math, os, sys, ast, bmesh
import numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
out, view = a[0], a[1]
only = a[2].split(",") if len(a) > 2 else None
sc = bpy.context.scene
rig = bpy.data.objects["bear"]
clips = ast.literal_eval(rig["galley_clips"])
names = [n for n in clips if not only or n in only]
im = bpy.data.images.load(os.path.join(os.path.dirname(bpy.data.filepath), "bear_base.png"))
for o in sc.objects:
    if o.type == 'MESH':
        for m in o.data.materials:
            for n in m.node_tree.nodes:
                if n.type == 'TEX_IMAGE':
                    n.image = im
                    m.node_tree.nodes.active = n
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
me = bpy.data.meshes.new("g"); bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=3); bm.to_mesh(me)
g = bpy.data.objects.new("ground", me); sc.collection.objects.link(g); g.color = (0.25, 0.25, 0.27, 1)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'; cam.data.ortho_scale = 2.6
tgt = Vector((0, 0.05, 0.75))
loc = {"side": (4, 0.05, 0.75), "q3": (-2.8, -2.8, 1.8), "front": (0.0, -4, 0.9), "back": (0.3, 4, 1.0)}[view]
cam.location = loc; cam.rotation_euler = (tgt - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
W, H = 300, 300
sc.render.resolution_x, sc.render.resolution_y = W, H
cols = 6
rows = []
tmp = os.path.join(os.path.dirname(out), "_tmp.png")
for n in names:
    act = bpy.data.actions[n]
    rig.animation_data.action = act
    if act.slots:
        rig.animation_data.action_slot = act.slots[0]
    f0, f1 = int(act.frame_start), int(act.frame_end)
    row = []
    for i in range(cols):
        f = round(f0 + (f1 - f0) * i / (cols - 1))
        sc.frame_set(f)
        sc.render.filepath = tmp; bpy.ops.render.render(write_still=True)
        imr = bpy.data.images.load(tmp); px = np.array(imr.pixels[:]).reshape(H, W, 4); bpy.data.images.remove(imr)
        px[:, :2, :3] = 0.5
        if i == 0:
            px[:3, :, :3] = 0.8
        row.append(px)
    rows.append(np.concatenate(row, 1))
    print("ROW", n)
sheet = np.concatenate(rows[::-1], 0)
img = bpy.data.images.new("sheet", sheet.shape[1], sheet.shape[0], alpha=True)
img.pixels.foreach_set(sheet.ravel().astype(np.float32))
img.filepath_raw = out; img.file_format = 'PNG'; img.save()
os.remove(tmp)
print("SHEET", out, names)
