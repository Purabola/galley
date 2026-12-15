"""Philmont place layout, step 3: preview stills from camera.hero.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python preview.py [-- <outdir>]

Opens philmont.blend (made by build.py) and renders, from camera.hero at 1600 x 1000 (16:10):
- assets/previews/philmont_hero_colour.png: Eevee, real base colours, midday sun, a deep blue sky
- assets/previews/philmont_hero_grey.png: Workbench, flat grey with outlines
Loose-edge meshes (grass, twigs, the cable) do not render in Blender, so for the previews only they are drawn as thin
tubes. Two temporary 1.5 m black bear proxies (ellipsoids) show the framing: one reared at lm.lookout.0 (the close
moment, nose towards the bag) and one on all fours walking the meadow. Nothing here is saved back to the .blend, and
none of it is in the export.
Also writes, to the scratch dir, a coverage mask (scenery white, ground and sky black) and prints its fill share.
"""
import bpy, math, os, sys
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
OUT = os.path.join(ROOT, "assets/previews")
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
SCRATCH = args[0] if args else "/private/tmp/claude-501/s/121326196043/scratchpad/philmont"
os.makedirs(SCRATCH, exist_ok=True)
SUFFIX = args[1] if len(args) > 1 else ""

bpy.ops.wm.open_mainfile(filepath=os.path.join(HERE, "philmont.blend"))
sc = bpy.context.scene
layout = [o for o in sc.objects]
prev = bpy.data.collections.new("preview_only")
sc.collection.children.link(prev)


def srgb(h):
    v = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in v) + (1.0,)


# ---------------------------------------------------------------- loose edges as thin tubes
def tubes_for(ob, radius):
    me = ob.data
    verts, faces = [], []
    for e in me.edges:
        a = ob.matrix_world @ me.vertices[e.vertices[0]].co
        b = ob.matrix_world @ me.vertices[e.vertices[1]].co
        t = (b - a)
        if t.length < 1e-6:
            continue
        t.normalize()
        u = t.cross(Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))).normalized()
        w = t.cross(u).normalized()
        base = len(verts)
        for p in (a, b):
            for k in range(4):
                th = k * math.pi / 2
                verts.append(p + (u * math.cos(th) + w * math.sin(th)) * radius)
        for k in range(4):
            k2 = (k + 1) % 4
            faces.append((base + k, base + k2, base + 4 + k2, base + 4 + k))
    m2 = bpy.data.meshes.new(ob.name + ".tubes")
    m2.from_pydata([tuple(v) for v in verts], [], faces)
    o2 = bpy.data.objects.new(ob.name + ".tubes", m2)
    prev.objects.link(o2)
    for mt in me.materials:
        m2.materials.append(mt)
    o2.color = ob.color
    return o2


line_objs = [o for o in layout if o.type == 'MESH' and len(o.data.polygons) == 0 and len(o.data.edges) > 0]
tube_objs = []
for o in line_objs:
    r = 0.012 if o.name.startswith("prop") else 0.008 if o.name.startswith("grass") else 0.01
    tube_objs.append(tubes_for(o, r))
    o.hide_render = True
print("PREVIEW line meshes", [o.name for o in line_objs])

# ---------------------------------------------------------------- bear proxies (preview only)
bear_mat = bpy.data.materials.new("bear_proxy")
bear_mat.use_nodes = True
bsdf = bear_mat.node_tree.nodes["Principled BSDF"]
bsdf.inputs["Base Color"].default_value = srgb("5A4030")      # cinnamon coat (the default knob)
bsdf.inputs["Roughness"].default_value = 0.8
muz_mat = bpy.data.materials.new("bear_muzzle")
muz_mat.use_nodes = True
muz_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = srgb("C89A64")
proxies = []


def ellipsoid(c, r, rot=(0, 0, 0), m=bear_mat):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=1.0, location=c)
    o = bpy.context.active_object
    o.scale = r
    o.rotation_euler = rot
    for c2 in o.users_collection:
        c2.objects.unlink(o)
    prev.objects.link(o)
    o.data.materials.append(m)
    o.data.shade_smooth()
    proxies.append(o)
    return o


def reared_bear(base, face_dir):
    """Standing on its hind legs, about 1.75 m to the crown, body leaning a little towards face_dir."""
    f = Vector((face_dir.x, face_dir.y, 0)).normalized()
    side = Vector((f.y, -f.x, 0))
    yaw = math.atan2(f.y, f.x) - math.pi / 2
    for sgn in (-1, 1):
        ellipsoid(base + side * 0.15 * sgn + Vector((0, 0, 0.3)), (0.12, 0.13, 0.32), (0, 0, yaw))
    ellipsoid(base + f * 0.06 + Vector((0, 0, 0.92)), (0.3, 0.27, 0.6), (0.12, 0, yaw))
    for sgn in (-1, 1):
        ellipsoid(base + f * 0.26 + side * 0.2 * sgn + Vector((0, 0, 1.15)), (0.08, 0.2, 0.08), (0.9, 0, yaw))
    head = base + f * 0.16 + Vector((0, 0, 1.55))
    ellipsoid(head, (0.16, 0.17, 0.15), (0, 0, yaw))
    up_dir = (f + Vector((0, 0, 0.45))).normalized()
    ellipsoid(head + up_dir * 0.17, (0.075, 0.07, 0.13), (math.radians(-65), 0, yaw), muz_mat)
    for sgn in (-1, 1):
        ellipsoid(head + side * 0.11 * sgn + Vector((0, 0, 0.13)) - f * 0.03, (0.05, 0.03, 0.05), (0, 0, yaw))


def walking_bear(base, face_dir):
    """On all fours: 1.5 m body, about 0.95 m at the shoulder."""
    f = Vector((face_dir.x, face_dir.y, 0)).normalized()
    side = Vector((f.y, -f.x, 0))
    yaw = math.atan2(f.y, f.x) - math.pi / 2
    ellipsoid(base + Vector((0, 0, 0.62)), (0.3, 0.68, 0.3), (0, 0, yaw))
    for fx in (-0.45, 0.42):
        for sgn in (-1, 1):
            ellipsoid(base + f * fx + side * 0.17 * sgn + Vector((0, 0, 0.3)), (0.09, 0.1, 0.32), (0, 0, yaw))
    head = base + f * 0.78 + Vector((0, 0, 0.66))
    ellipsoid(head, (0.16, 0.17, 0.15), (0, 0, yaw))
    ellipsoid(head + f * 0.17 - Vector((0, 0, 0.04)), (0.07, 0.12, 0.07), (0, 0, yaw), muz_mat)
    for sgn in (-1, 1):
        ellipsoid(head + side * 0.11 * sgn + Vector((0, 0, 0.13)) - f * 0.03, (0.05, 0.03, 0.05), (0, 0, yaw))


lk0 = bpy.data.objects["lm.lookout.0"].location.copy()
bag = bpy.data.objects["lm.cache.0"].location.copy()
reared_bear(lk0, bag - lk0)
terr = bpy.data.objects["terrain"]


def ground_z(x, y):
    from mathutils.bvhtree import BVHTree
    global _bvh
    try:
        _bvh
    except NameError:
        _bvh = BVHTree.FromObject(terr, bpy.context.evaluated_depsgraph_get())
    hit = _bvh.ray_cast(Vector((x, y, 100)), Vector((0, 0, -1)))
    return hit[0].z if hit[0] else 0.0


cam = bpy.data.objects["camera.hero"]
d_m = 9.0
xm = (0.6 - 0.5) * 2 * d_m * 1.6 * math.tan(math.radians(20))
ym = cam.location.y + d_m
walking_bear(Vector((xm, ym, ground_z(xm, ym))), Vector((-1, -0.35, 0)))

# ---------------------------------------------------------------- render settings
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
sc.render.resolution_percentage = 100
sc.view_settings.view_transform = 'Standard'
sc.camera = cam

world = bpy.data.worlds.new("sky")
sc.world = world
world.use_nodes = True
nt = world.node_tree
bg = nt.nodes["Background"]
tc = nt.nodes.new("ShaderNodeTexCoord")
sep = nt.nodes.new("ShaderNodeSeparateXYZ")
ramp = nt.nodes.new("ShaderNodeValToRGB")
nt.links.new(tc.outputs["Generated"], sep.inputs[0])
nt.links.new(sep.outputs["Z"], ramp.inputs["Fac"])
nt.links.new(ramp.outputs["Color"], bg.inputs["Color"])
cr = ramp.color_ramp
cr.elements[0].position = 0.0
cr.elements[0].color = srgb("3A4C6C")
cr.elements[1].position = 0.45
cr.elements[1].color = srgb("0C1838")
bg.inputs["Strength"].default_value = 1.6

# Eevee, colour
sc.render.engine = 'BLENDER_EEVEE'
try:
    sc.eevee.taa_render_samples = 32
except Exception:
    pass
sc.render.filepath = os.path.join(OUT, f"philmont_hero_colour{SUFFIX}.png")
bpy.ops.render.render(write_still=True)

# Workbench, flat grey with outlines
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading
sh.light = 'FLAT'
sh.color_type = 'OBJECT'
sh.show_object_outline = True
sh.object_outline_color = (0.0, 0.0, 0.0)
sh.show_cavity = False
sh.background_type = 'WORLD' if hasattr(sh, "background_type") else sh.background_type
world.color = (0.02, 0.02, 0.025)
for o in sc.objects:
    if o.type != 'MESH':
        continue
    n = o.name
    if o in proxies:
        o.color = (0.95, 0.85, 0.75, 1)
    elif n == "terrain":
        o.color = (0.14, 0.14, 0.14, 1)
    elif n.startswith("ground"):
        o.color = (0.22, 0.22, 0.22, 1)
    elif n.startswith("foliage"):
        o.color = (0.42, 0.42, 0.42, 1)
    elif n.startswith("prop") and ".snag." not in n and ".log." not in n:
        o.color = (0.8, 0.8, 0.8, 1)
    else:
        o.color = (0.6, 0.6, 0.6, 1)
for o in tube_objs:
    src = bpy.data.objects[o.name[:-len(".tubes")]]
    o.color = (0.75, 0.75, 0.75, 1) if not src.name.startswith("prop") else (0.95, 0.95, 0.95, 1)
sc.render.filepath = os.path.join(OUT, f"philmont_hero_grey{SUFFIX}.png")
bpy.ops.render.render(write_still=True)

# coverage: scenery white, ground, ridge and sky black, no proxies, no outlines
sh.show_object_outline = False
world.color = (0, 0, 0)
for o in proxies:
    o.hide_render = True
for o in sc.objects:
    if o.type == 'MESH' and o not in proxies:
        o.color = (0, 0, 0, 1) if (o.name == "terrain" or o.name.startswith("ground")) else (1, 1, 1, 1)
sc.render.resolution_x, sc.render.resolution_y = 230, 144     # about one pixel per cell at the default Detail
sc.render.filepath = os.path.join(SCRATCH, "coverage.png")
bpy.ops.render.render(write_still=True)
img = bpy.data.images.load(sc.render.filepath)
px = list(img.pixels)
n = len(px) // 4
on = sum(1 for i in range(n) if px[4 * i] > 0.5)
print(f"COVERAGE scenery cells {on}/{n} = {on / n:.3f} (ground grain comes on top in the engine)")
