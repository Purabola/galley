"""Contact sheet of clips: each row a clip, columns evenly spaced frames. Side, three-quarter or front view.
blender -b work/anim.blend --python sheet.py -- <out.png> <side|q3|front> [clip,clip,...]
"""
import bpy, os, sys, ast
import numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
out, view = a[0], a[1]
only = a[2].split(",") if len(a) > 2 else None
sc = bpy.context.scene
rig = bpy.data.objects["squirrel"]
clips = ast.literal_eval(rig["galley_clips"])
names = [n for n in clips if not only or n in only]
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
import bmesh
me = bpy.data.meshes.new("g"); bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=0.6); bm.to_mesh(me)
g = bpy.data.objects.new("ground", me); sc.collection.objects.link(g)
mat = bpy.data.materials.new("g"); mat.diffuse_color = (0.25, 0.25, 0.27, 1); me.materials.append(mat)
for o in sc.objects:
    if o.name.endswith(".thread"):
        m2 = bpy.data.materials.new("t"); m2.diffuse_color = (0.95, 0.95, 1.0, 1); o.data.materials.clear(); o.data.materials.append(m2)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'; cam.data.ortho_scale = 0.50
tgt = Vector((0, 0.02, 0.13))
d = {"side": (1, 0, 0.05), "q3": (-0.8, -0.8, 0.4), "front": (0, -1, 0.15)}[view]
cam.location = tgt + Vector(d).normalized(); cam.rotation_euler = (tgt - cam.location).to_track_quat('-Z', 'Y').to_euler()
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
        im = bpy.data.images.load(tmp); px = np.array(im.pixels[:]).reshape(H, W, 4); bpy.data.images.remove(im)
        px[:2, :, :3] = 0.6
        px[:, :2, :3] = 0.6
        row.append(px)
    rows.append(np.concatenate(row, 1))
    print("ROW", n)
sheet = np.concatenate(rows[::-1], 0)
img = bpy.data.images.new("sheet", sheet.shape[1], sheet.shape[0], alpha=True)
img.pixels.foreach_set(sheet.ravel().astype(np.float32))
img.filepath_raw = out; img.file_format = 'PNG'; img.save()
os.remove(tmp)
print("SHEET", out, names)
