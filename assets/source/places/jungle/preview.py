"""Preview renders of the Jungle layout from camera.hero, with two tigers to show the framing.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python preview.py

Opens jungle.blend (made by build.py) and writes assets/previews/jungle_hero_colour.png (Eevee, real colours) and
assets/previews/jungle_hero_grey.png (Workbench, flat grey with outlines). Nothing here is saved back to the blend
or the .glb: the tigers (imported from assets/export/animals/tiger.glb) and the tubes that stand in for the
loose-edge lines (render engines do not draw loose edges) exist only for these renders.
"""
import bpy, math, os, sys
from mathutils import Vector
from bpy_extras.object_utils import world_to_camera_view

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
OUT = os.path.join(ROOT, "assets/previews")
bpy.ops.wm.open_mainfile(filepath=os.path.join(HERE, "jungle.blend"))
sc = bpy.context.scene
cam = sc.objects["camera.hero"]


def B(x, y, z):
    return Vector((x, -z, y))


# loose edges -> thin tubes, for the renders only
WIDTH = {"trunk": 0.016, "foliage": 0.009, "grass": 0.005}
for o in list(sc.objects):
    if o.type == 'MESH' and len(o.data.polygons) == 0 and len(o.data.edges) > 0:
        kind = o.name.split(".")[0]
        c = o.copy()
        c.data = o.data.copy()
        sc.collection.objects.link(c)
        o.hide_render = True
        bpy.ops.object.select_all(action='DESELECT')
        c.select_set(True)
        bpy.context.view_layer.objects.active = c
        bpy.ops.object.convert(target='CURVE')
        c.data.bevel_depth = WIDTH.get(kind, 0.01)
        c.data.materials.clear()
        c.data.materials.append(o.data.materials[0])
        c.data.bevel_resolution = 1

# two tigers: one walking the midground on the far side of the pool, one at lm.lookout.0 looking at the eye
TIGER = os.path.join(ROOT, "assets/export/animals/tiger.glb")


def tiger(at, yaw_deg, clip, sec):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=TIGER)
    new = [o for o in bpy.data.objects if o not in before]
    arm = next(o for o in new if o.type == 'ARMATURE')
    root = arm
    for o in new:
        if o.type == 'MESH' and o.parent is None:   # bone-shape helpers from the importer
            o.hide_render = True
    root.location = at
    root.rotation_mode = 'XYZ'
    root.rotation_euler = (0, 0, math.radians(yaw_deg))
    act = next((a for a in bpy.data.actions if a.name == clip or a.name.startswith(clip + "_")), None)
    if act is None:
        act = next((a for a in bpy.data.actions if a.name.startswith(clip)), None)
    arm.animation_data_create()
    arm.animation_data.action = act
    if act is not None and act.slots:
        arm.animation_data.action_slot = act.slots[0]
    arm["preview_frame"] = int(round(sec * 30))
    return [o for o in new if o.type == 'MESH' and o.parent is arm and not o.name.startswith('head.thread')], arm


def ground_of(name):
    return sc.objects[name].matrix_world.translation.copy()


mid = ground_of("lm.start.ground")
mid.x = -0.6   # engine x
look = ground_of("lm.lookout.0")
walker, warm = tiger(mid, -90, "walk", 0.4)          # walking to the left
looker, larm = tiger(look, -38, "idle", 1.0)        # three-quarter, toward the eye
sc.render.fps = 30
sc.frame_set(12)

# framing check: the tigers' extents as fractions of the frame
bpy.context.view_layer.update()
dg = bpy.context.evaluated_depsgraph_get()


def extent(meshes):
    xs, ys = [], []
    for o in meshes:
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        for v in me.vertices:
            p = world_to_camera_view(sc, cam, ev.matrix_world @ v.co)
            xs.append(p.x); ys.append(p.y)
        ev.to_mesh_clear()
    return min(xs), max(xs), min(ys), max(ys)


def body_only(ms):
    return [o for o in ms if not o.name.startswith("tail")]


for label, ms in (("midground", body_only(walker)), ("lookout.0", body_only(looker))):
    x0, x1, y0, y1 = extent(ms)
    print("FRAMING %-10s width %.1f%% (x %.2f..%.2f)  height %.1f%% (from top %.2f..%.2f)" % (
        label, 100 * (x1 - x0), x0, x1, 100 * (y1 - y0), 1 - y1, 1 - y0))
for o in sc.objects:
    if o.name.startswith("lm."):
        p = world_to_camera_view(sc, cam, o.matrix_world.translation)
        print("LANDMARK %-16s screen x %.2f, from top %.2f, depth %.1f" % (o.name, p.x, 1 - p.y, p.z))
hz = world_to_camera_view(sc, cam, cam.location + Vector((0, 1000, 0)))
print("HORIZON from top %.3f" % (1 - hz.y))

# lights and world for the colour render: midday sun from the layout, a dark warm background, faint fill
world = bpy.data.worlds.new("w")
sc.world = world
world.use_nodes = True
bg = world.node_tree.nodes["Background"]
bg.inputs[0].default_value = (0.011, 0.008, 0.005, 1)
bg.inputs[1].default_value = 1.0


def fog(m):
    """Far things sink into the dark, as the engine's fog(z) does: base colour times a factor of view distance."""
    nt = m.node_tree
    bsdf = next((n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED'), None)
    if bsdf is None:
        return
    inp = bsdf.inputs["Base Color"]
    camd = nt.nodes.new("ShaderNodeCameraData")
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.inputs["From Min"].default_value, mr.inputs["From Max"].default_value = 6.0, 20.0
    mr.inputs["To Min"].default_value, mr.inputs["To Max"].default_value = 1.0, 0.04
    mr.clamp = True
    nt.links.new(camd.outputs["View Distance"], mr.inputs["Value"])
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = 'RGBA'
    mix.blend_type = 'MULTIPLY'
    mix.inputs["Factor"].default_value = 1.0
    ca = next(i for i in mix.inputs if i.name == "A" and i.type == 'RGBA')
    cb = next(i for i in mix.inputs if i.name == "B" and i.type == 'RGBA')
    co = next(o for o in mix.outputs if o.type == 'RGBA')
    if inp.is_linked:
        nt.links.new(inp.links[0].from_socket, ca)
    else:
        ca.default_value = inp.default_value
    nt.links.new(mr.outputs["Result"], cb)
    nt.links.new(co, inp)


for m in bpy.data.materials:
    if m.node_tree:
        fog(m)
sc.objects["sun"].data.energy = 2.2
sc.view_settings.view_transform = 'Standard'
sc.view_settings.look = 'None'
sc.view_settings.exposure = -0.4
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
sc.render.film_transparent = False
os.makedirs(OUT, exist_ok=True)
sc.render.engine = 'BLENDER_EEVEE'
for attr, val in (("use_shadows", True), ("use_volumetric_shadows", False), ("volumetric_end", 60.0),
                  ("volumetric_tile_size", '4')):
    try:
        setattr(sc.eevee, attr, val)
    except Exception as e:
        print("PREVIEW eevee", attr, e)
sc.render.filepath = os.path.join(OUT, "jungle_hero_colour.png")
bpy.ops.render.render(write_still=True)

sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading
sh.light = 'FLAT'
sh.color_type = 'SINGLE'
sh.single_color = (0.5, 0.5, 0.5)
sh.show_object_outline = True
sh.object_outline_color = (0, 0, 0)
sh.background_type = 'VIEWPORT'
sh.background_color = (0.02, 0.02, 0.02)
sc.render.filepath = os.path.join(OUT, "jungle_hero_grey.png")
bpy.ops.render.render(write_still=True)
print("PREVIEW done")
