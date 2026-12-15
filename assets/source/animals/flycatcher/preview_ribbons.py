"""Previews of the exported flycatcher with its ribbons visible (look only, never exported).

Renders skip loose edges, so preview_animal.py shows no ribbons. This pass imports assets/export/animals/flycatcher.glb,
gives tail.thread a thin skin (0.45 mm tubes) and renders, framed on everything including the ribbons:
  assets/previews/flycatcher_ribbons_<front|q3|side>_<colour|grey>.png   perched (idle, first frame)
  assets/previews/flycatcher_ribbons_head_colour.png                    face close-up
  assets/previews/flycatcher_ribbons_rufous_q3_colour.png               the rufous baseColor variant
  assets/previews/flycatcher_ribbons_clip_<clip>_<seconds>.png          clip frames (three-quarter view)
blender -b --factory-startup --python preview_ribbons.py -- [clip:seconds ...]
"""
import bpy, math, os, sys
import numpy as np
from mathutils import Vector
ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../.."))
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.join(ROOT, "assets/previews")
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.join(ROOT, "assets/export/animals/flycatcher.glb"))
sc = bpy.context.scene
arm = next(o for o in sc.objects if o.type == 'ARMATURE')
arm.hide_render = True
meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent is arm]
thread = next(o for o in meshes if o.name.startswith("tail.thread"))
m = thread.modifiers.new("look_tubes", 'SKIN')
import bmesh
_bm = bmesh.new(); _bm.from_mesh(thread.data)
_seen = set()
for v in thread.data.skin_vertices[0].data:
    v.radius = (0.00045, 0.00045); v.use_root = False
for v in _bm.verts:                                    # one skin root per strand, or the skin drops strands
    if v.index in _seen:
        continue
    stack = [v]; _seen.add(v.index)
    thread.data.skin_vertices[0].data[v.index].use_root = True
    while stack:
        x = stack.pop()
        for e in x.link_edges:
            y = e.other_vert(x)
            if y.index not in _seen:
                _seen.add(y.index); stack.append(y)
_bm.free()
world = bpy.data.worlds.new("w"); sc.world = world; world.use_nodes = True
bg = world.node_tree.nodes["Background"]; bg.inputs[0].default_value = (0.012, 0.011, 0.010, 1); bg.inputs[1].default_value = 1
for name, e, d in (("sun", 4.0, (0.8, 0.55, -0.9)), ("fill", 0.8, (-0.7, 0.3, -0.5))):
    L = bpy.data.objects.new(name, bpy.data.lights.new(name, 'SUN')); sc.collection.objects.link(L)
    L.data.energy = e; L.rotation_euler = Vector(d).to_track_quat('-Z', 'Y').to_euler()
amb = bpy.data.objects.new("amb", bpy.data.lights.new("amb", 'SUN')); sc.collection.objects.link(amb)
amb.data.energy = 0.5; amb.rotation_euler = (math.radians(-60), 0, math.radians(20))
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
sc.view_settings.view_transform = 'Standard'
sc.render.resolution_x, sc.render.resolution_y = 1400, 1000
sc.render.fps = 30
VIEWS = {"front": Vector((0, -1, 0.12)), "q3": Vector((-0.75, -0.8, 0.28)), "side": Vector((-1, 0, 0.08))}


def set_clip(name, sec):
    act = bpy.data.actions.get(name) or next(a for a in bpy.data.actions if a.name.startswith(name))
    arm.animation_data_create(); arm.animation_data.action = act
    if act.slots:
        arm.animation_data.action_slot = act.slots[0]
    sc.frame_set(int(round(sec * 30)))


def frame(d, only=None, pad=1.15):
    dg = bpy.context.evaluated_depsgraph_get()
    pts = []
    for o in (only or meshes):
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        pts += [o.matrix_world @ v.co for v in me.vertices]
        ev.to_mesh_clear()
    P = np.array([p[:] for p in pts])
    d = d.normalized()
    rot = d.to_track_quat('Z', 'Y')                          # camera looks along -d
    R = np.array(rot.to_matrix())
    loc = P @ R                                              # camera-space x, y
    lo, hi = loc.min(0), loc.max(0)
    ctr = Vector(R @ ((lo + hi) / 2))
    w = max(hi[0] - lo[0], (hi[1] - lo[1]) * 1.4)
    cam.data.ortho_scale = w * pad
    cam.location = ctr + d * 2.0
    cam.rotation_euler = rot.to_euler()


def render(path, grey=False):
    if grey:
        sc.render.engine = 'BLENDER_WORKBENCH'
        sh = sc.display.shading; sh.light = 'FLAT'; sh.color_type = 'SINGLE'; sh.single_color = (0.55, 0.55, 0.55)
        sh.show_object_outline = True; sh.object_outline_color = (0, 0, 0); sh.background_type = 'WORLD'
    else:
        sc.render.engine = 'BLENDER_EEVEE'
    sc.render.filepath = path; bpy.ops.render.render(write_still=True)
    print("PREVIEW", os.path.basename(path))


set_clip("idle", 0)
for name, d in VIEWS.items():
    frame(d)
    render(os.path.join(OUT, f"flycatcher_ribbons_{name}_colour.png"))
    render(os.path.join(OUT, f"flycatcher_ribbons_{name}_grey.png"), grey=True)
head = [o for o in meshes if o.name.startswith(("head", "jaw"))]
frame(Vector((-0.9, -0.8, 0.3)), only=head, pad=1.6)
render(os.path.join(OUT, "flycatcher_ribbons_head_colour.png"))
# the rufous plumage: swap the material's image for the embedded variant
# (the importer loads only images a material uses: take the rufous PNG out of the .glb's binary chunk)
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool
doc, bn = glb_tool.read(os.path.join(ROOT, "assets/export/animals/flycatcher.glb"))
gi = next(i for i in doc["images"] if i.get("name") == "flycatcher_rufous")
bv = doc["bufferViews"][gi["bufferView"]]
tmp = os.path.join(bpy.app.tempdir, "flycatcher_rufous.png")
open(tmp, "wb").write(bn[bv.get("byteOffset", 0): bv.get("byteOffset", 0) + bv["byteLength"]])
ruf = bpy.data.images.load(tmp)
for mat in bpy.data.materials:
    if mat.node_tree:
        for n in mat.node_tree.nodes:
            if n.type == 'TEX_IMAGE' and n.image and n.image.name.startswith("flycatcher_base"):
                n.image = ruf
            if n.type == 'BSDF_PRINCIPLED' and mat.name.startswith("flycatcher_ribbon"):
                n.inputs["Base Color"].default_value = (0.40, 0.068, 0.010, 1)
frame(VIEWS["q3"])
render(os.path.join(OUT, "flycatcher_ribbons_rufous_q3_colour.png"))
base = next(i for i in bpy.data.images if i.name.startswith("flycatcher_base"))
for mat in bpy.data.materials:
    if mat.node_tree:
        for n in mat.node_tree.nodes:
            if n.type == 'TEX_IMAGE' and n.image is ruf:
                n.image = base
            if n.type == 'BSDF_PRINCIPLED' and mat.name.startswith("flycatcher_ribbon"):
                n.inputs["Base Color"].default_value = (0.86, 0.86, 0.84, 1)
for spec_ in args:
    clip, sec = spec_.split(":")
    set_clip(clip, float(sec))
    frame(VIEWS["q3"])
    render(os.path.join(OUT, f"flycatcher_ribbons_clip_{clip}_{sec}.png"))
