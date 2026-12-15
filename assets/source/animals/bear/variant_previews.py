"""One three-quarter still per coat, rendered from the exported .glb with the same camera and lights as
../preview_animal.py: the material's texture is swapped for each variant's embedded image.
Writes assets/previews/bear_variant_<name>.png.

blender -b --factory-startup --python variant_previews.py"""
import bpy, math, os, sys
from mathutils import Vector
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool
GLB = os.path.join(ROOT, "assets/export/animals/bear.glb")
doc, bn = glb_tool.read(GLB)
mat = next(m for m in doc["materials"] if m.get("name") == "bear")
variants = mat["extras"]["galley"]["variants"]
tmpdir = "/private/tmp/claude-501/s/121326196043/scratchpad/bear"
os.makedirs(tmpdir, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=GLB)
sc = bpy.context.scene
meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent and o.parent.type == 'ARMATURE']
for o in sc.objects:
    if o.type == 'MESH' and o not in meshes:
        o.hide_render = True
    if o.type == 'ARMATURE':
        o.hide_render = True
        if o.animation_data:
            o.animation_data.action = None
pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
mn = Vector([min(p[i] for p in pts) for i in range(3)]); mx = Vector([max(p[i] for p in pts) for i in range(3)])
ctr = (mn + mx) / 2
size = max(mx.y - mn.y, mx.z - mn.z, mx.x - mn.x)
world = bpy.data.worlds.new("w"); sc.world = world; world.use_nodes = True
bg = world.node_tree.nodes["Background"]; bg.inputs[0].default_value = (0.012, 0.011, 0.010, 1); bg.inputs[1].default_value = 1
for name, e, d in (("sun", 4.0, (0.8, 0.55, -0.9)), ("fill", 0.8, (-0.7, 0.3, -0.5))):
    l = bpy.data.objects.new(name, bpy.data.lights.new(name, 'SUN')); sc.collection.objects.link(l)
    l.data.energy = e; l.rotation_euler = Vector(d).to_track_quat('-Z', 'Y').to_euler()
amb = bpy.data.objects.new("amb", bpy.data.lights.new("amb", 'SUN')); sc.collection.objects.link(amb)
amb.data.energy = 0.5; amb.rotation_euler = (math.radians(-60), 0, math.radians(20))
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
cam.data.lens = 70
d = Vector((-0.75, -0.8, 0.28)).normalized()
cam.location = ctr + d * size * 2.6
cam.rotation_euler = (ctr - cam.location).to_track_quat('-Z', 'Y').to_euler()
sc.view_settings.view_transform = 'Standard'
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
sc.render.engine = 'BLENDER_EEVEE'
texnodes = [n for m in bpy.data.materials if m.node_tree for n in m.node_tree.nodes
            if n.type == 'TEX_IMAGE' and n.image and n.image.name.startswith("bear_base")]
for name, v in variants.items():
    im = doc["images"][v["baseColor"]]
    view = doc["bufferViews"][im["bufferView"]]
    ext = ".jpg" if im["mimeType"] == "image/jpeg" else ".png"
    f = os.path.join(tmpdir, f"variant_{name}{ext}")
    open(f, "wb").write(bn[view.get("byteOffset", 0): view.get("byteOffset", 0) + view["byteLength"]])
    img = bpy.data.images.load(f, check_existing=False); img.colorspace_settings.name = "sRGB"
    for n in texnodes:
        n.image = img
    sc.render.filepath = os.path.join(ROOT, "assets/previews", f"bear_variant_{name}.png")
    bpy.ops.render.render(write_still=True)
    print("VARIANT", name, "image", v["baseColor"], im["name"], len(texnodes), "texture nodes")
