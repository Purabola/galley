"""The exported .glb with its thread lines shown as thin tubes (Eevee does not draw loose edges): head close-ups and
scene-size renders (about 60 columns for the 2x squirrel, cells 1:2).
blender -b --factory-startup --python look_tufts.py -- <outdir>
"""
import bpy, os, sys
from mathutils import Vector
out = sys.argv[sys.argv.index("--") + 1]
os.makedirs(out, exist_ok=True)
ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../.."))
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.join(ROOT, "assets/export/animals/squirrel.glb"))
sc = bpy.context.scene
for o in list(sc.objects):
    if o.type == 'MESH' and o.name.endswith(".thread"):
        bpy.context.view_layer.objects.active = o
        for x in sc.objects: x.select_set(x is o)
        bpy.ops.object.modifier_apply(modifier=o.modifiers[0].name) if o.modifiers else None
        bpy.ops.object.convert(target='CURVE')
        o.data.bevel_depth = 0.0010
        m = bpy.data.materials.new("tuftlook"); m.diffuse_color = (0.58, 0.58, 0.63, 1); o.data.materials.append(m)
    if o.type == 'ARMATURE':
        o.hide_render = True
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'TEXTURE'; sh.show_object_outline = True
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'


def shot(name, d, w, tgt, res):
    loc = Vector(tgt) + Vector(d).normalized()
    cam.location = loc; cam.rotation_euler = (Vector(tgt) - loc).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w; sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(out, name + ".png"); bpy.ops.render.render(write_still=True)


H = (0, 0.13, 0.15)   # glTF import: the head is at -Y in Blender again
H = (0, -0.12, 0.15)
shot("tuft_side", (1, 0, 0.05), 0.14, H, (700, 700))
shot("tuft_front", (0, -1, 0.15), 0.14, H, (700, 700))
shot("tuft_q3", (-0.8, -0.8, 0.35), 0.14, H, (700, 700))
sc.render.pixel_aspect_x, sc.render.pixel_aspect_y = 1, 2
sh.light = 'FLAT'
for n, d in (("side", (1, 0, 0.05)), ("q3", (-0.8, -0.8, 0.35)), ("front", (0, -1, 0.12))):
    shot("small_" + n, d, 0.5, (0, 0.02, 0.14), (64, 32))
