"""Contact sheet of clips from work/anim.blend: each row a clip, columns evenly spaced frames. The ribbon lines get a
thin skin (look only) so they show. blender -b work/anim.blend --python sheet.py -- <out.png> <side|q3|front|top> [clip,clip]"""
import bpy, os, sys, ast
import numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]
out, view = a[0], a[1]
only = a[2].split(",") if len(a) > 2 else None
sc = bpy.context.scene
rig = bpy.data.objects["flycatcher"]
clips = ast.literal_eval(rig["galley_clips"])
names = [n for n in clips if not only or n in only]
work = os.path.dirname(bpy.data.filepath)
img = bpy.data.images.load(os.path.join(work, "flycatcher_base.png"))
mat = bpy.data.materials.new("look"); mat.use_nodes = True
tn = mat.node_tree.nodes.new("ShaderNodeTexImage"); tn.image = img; mat.node_tree.nodes.active = tn
mat.node_tree.links.new(tn.outputs[0], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
thr = bpy.data.materials.new("thread"); thr.diffuse_color = (0.9, 0.9, 0.88, 1)
for o in sc.objects:
    if o.type == 'MESH' and o.parent is rig:
        o.data.materials.clear()
        if o.name.endswith(".thread"):
            o.data.materials.append(thr)
            m = o.modifiers.new("skin", 'SKIN')
            for i, v in enumerate(o.data.skin_vertices[0].data):
                v.radius = (0.0008, 0.0008)
                v.use_root = (i % 44 == 0)            # one root per strand (44 points each)
        else:
            o.data.materials.append(mat)
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
import bmesh
me = bpy.data.meshes.new("perch"); bm = bmesh.new()
bmesh.ops.create_cone(bm, cap_ends=True, segments=8, radius1=0.004, radius2=0.004, depth=0.3)
bm.to_mesh(me); g = bpy.data.objects.new("perch", me); sc.collection.objects.link(g)
g.rotation_euler = (0, 1.5708, 0); g.location = (0, 0.025, -0.004)
pm = bpy.data.materials.new("p"); pm.diffuse_color = (0.45, 0.4, 0.25, 1); me.materials.append(pm)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'; cam.data.ortho_scale = 0.62
ctr = Vector((0, 0.16, 0.06))
d = Vector({"side": (1, 0, 0.05), "q3": (0.75, -0.75, 0.35), "front": (0, -1, 0.1), "top": (0.0, 0.02, 1)}[view]).normalized()
cam.location = ctr + d * 2; cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
W, H = 330, 300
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
        px[:, :2, :3] = 0.35
        row.append(px)
    rows.append(np.concatenate(row, 1))
    print("ROW", n)
sheet = np.concatenate(rows[::-1], 0)
im = bpy.data.images.new("sheet", sheet.shape[1], sheet.shape[0], alpha=True)
im.pixels.foreach_set(sheet.ravel().astype(np.float32))
im.filepath_raw = out; im.file_format = 'PNG'; im.save()
os.remove(tmp)
print("SHEET", out, names)
