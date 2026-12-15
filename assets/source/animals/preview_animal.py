"""Previews of an exported animal, rendered from the .glb itself (so they show what the engine gets).

blender -b --factory-startup --python preview_animal.py -- <key> [clip:frame ...]
Writes assets/previews/<key>_<view>_colour.png and _grey.png for front, q3 (three-quarter) and side, plus a contact
sheet of the given clip frames if any.
"""
import bpy, math, os, sys
from mathutils import Vector
ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.."))
args = sys.argv[sys.argv.index("--") + 1:]
key = args[0]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.join(ROOT, "assets/export/animals", key + ".glb"))
sc = bpy.context.scene
meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent and o.parent.type == 'ARMATURE']
for o in sc.objects:
    if o.type == 'MESH' and o not in meshes:
        o.hide_render = True
print("PREVIEW meshes", sorted(o.name for o in meshes))
arm = next((o for o in sc.objects if o.type == 'ARMATURE'), None)
if arm and arm.animation_data:
    arm.animation_data.action = None
for o in sc.objects:
    if o.type == 'ARMATURE':
        o.hide_render = True
# size and middle at rest
pts = [o.matrix_world @ Vector(c) for o in meshes if not o.name.endswith('.thread') for c in o.bound_box]   # threads (ribbons, whiskers) do not frame
mn = Vector([min(p[i] for p in pts) for i in range(3)]); mx = Vector([max(p[i] for p in pts) for i in range(3)])
ctr = (mn + mx) / 2
size = max(mx.y - mn.y, mx.z - mn.z, mx.x - mn.x)
print("PREVIEW bbox", [round(v, 3) for v in mn], [round(v, 3) for v in mx])

world = bpy.data.worlds.new("w"); sc.world = world; world.use_nodes = True
bg = world.node_tree.nodes["Background"]; bg.inputs[0].default_value = (0.012, 0.011, 0.010, 1); bg.inputs[1].default_value = 1
sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", 'SUN')); sc.collection.objects.link(sun)
sun.data.energy = 4.0; sun.rotation_euler = Vector((0.8, 0.55, -0.9)).to_track_quat('-Z', 'Y').to_euler()   # from the front left, high
fill = bpy.data.objects.new("fill", bpy.data.lights.new("fill", 'SUN')); sc.collection.objects.link(fill)
fill.data.energy = 0.8; fill.rotation_euler = Vector((-0.7, 0.3, -0.5)).to_track_quat('-Z', 'Y').to_euler()
amb = bpy.data.objects.new("amb", bpy.data.lights.new("amb", 'SUN')); sc.collection.objects.link(amb)
amb.data.energy = 0.5; amb.rotation_euler = (math.radians(-60), 0, math.radians(20))
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
cam.data.lens = 70
sc.view_settings.view_transform = 'Standard'
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
out = os.path.join(ROOT, "assets/previews"); os.makedirs(out, exist_ok=True)
# the model faces -Y in Blender (glTF +Z)
VIEWS = {"front": Vector((0, -1, 0.12)), "q3": Vector((-0.75, -0.8, 0.28)), "side": Vector((-1, 0, 0.08))}


def frame_cam(d):
    d = d.normalized()
    dist = size * 2.6
    cam.location = ctr + d * dist
    cam.rotation_euler = (ctr - cam.location).to_track_quat('-Z', 'Y').to_euler()


for name, d in VIEWS.items():
    frame_cam(d)
    sc.render.engine = 'BLENDER_EEVEE'
    sc.render.filepath = os.path.join(out, f"{key}_{name}_colour.png"); bpy.ops.render.render(write_still=True)
    sc.render.engine = 'BLENDER_WORKBENCH'
    sh = sc.display.shading; sh.light = 'FLAT'; sh.color_type = 'SINGLE'; sh.single_color = (0.55, 0.55, 0.55)
    sh.show_object_outline = True; sh.object_outline_color = (0, 0, 0); sh.background_type = 'WORLD'
    sc.render.filepath = os.path.join(out, f"{key}_{name}_grey.png"); bpy.ops.render.render(write_still=True)
    print("PREVIEW", name)

# clip frames, if asked: clip:seconds
for spec_ in args[1:]:
    clip, sec = spec_.split(":")
    act = bpy.data.actions.get(clip) or next((a for a in bpy.data.actions if a.name.startswith(clip)), None)
    if act is None:
        print("PREVIEW no clip", clip); continue
    arm.animation_data_create(); arm.animation_data.action = act
    if act.slots:
        arm.animation_data.action_slot = act.slots[0]
    sc.render.fps = 30
    sc.frame_set(int(round(float(sec) * 30)))
    frame_cam(VIEWS["q3"])
    sc.render.engine = 'BLENDER_EEVEE'
    sc.render.filepath = os.path.join(out, f"{key}_clip_{clip}_{sec}.png"); bpy.ops.render.render(write_still=True)
    print("PREVIEW clip", clip, sec, act.name)
