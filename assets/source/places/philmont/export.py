"""Philmont place layout, step 2: export philmont.blend to assets/export/places/philmont.glb.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python export.py

Exports every contract object (terrain, <material>.<n> and <material>.<variant>.<n> scenery, lm.* empties and their `b.<n>` children,
camera.hero, sun), then finishes the file with glb_tool: the segment ends `b.<n>` are renamed to `b` (Blender forbids
duplicate names) and Blender's custom-property extras are dropped. Checks the result and exits non-zero on a break of
the contract.
"""
import bpy, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool

OUT = os.path.join(ROOT, "assets/export/places")
os.makedirs(OUT, exist_ok=True)
PATH = os.path.join(OUT, "philmont.glb")

bpy.ops.wm.open_mainfile(filepath=os.path.join(HERE, "philmont.blend"))
sc = bpy.context.scene
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000   # the camera's aspect ratio (16:10) goes into the glTF

SCENERY = re.compile(r"^(ground|rock|water|trunk|foliage|grass|prop)(\.[a-z]+)?\.\d+$")
LANDMARK = re.compile(r"^lm\.(start\.(ground|trees|air)|(trunk|perch|dig|cache|scratch|lookout|water)\.\d+)$")
SEGMENT_END = re.compile(r"^b\.\d+$")

bad = []
for o in sc.objects:
    n = o.name
    ok = (n == "terrain" or SCENERY.match(n) or LANDMARK.match(n) or SEGMENT_END.match(n)
          or n in ("camera.hero", "sun"))
    if not ok:
        bad.append(n)
    if o.type == 'MESH':
        if o.modifiers:
            bad.append(n + " (modifiers)")
        if any(abs(v) > 1e-6 for v in o.location) or any(abs(v) > 1e-6 for v in o.rotation_euler) \
                or any(abs(v - 1) > 1e-6 for v in o.scale):
            bad.append(n + " (unapplied transform)")
        me = o.data
        if me.polygons and any(True for e in me.edges if e.is_loose):
            bad.append(n + " (faces and loose edges in one mesh)")
        if o.data.name != n:
            o.data.name = n
if bad:
    print("EXPORT refused:", bad)
    sys.exit(1)

for o in sc.objects:
    o.select_set(True)
bpy.ops.export_scene.gltf(
    filepath=PATH, export_format='GLB', use_selection=True, export_yup=True, export_apply=False,
    use_mesh_edges=True, use_mesh_vertices=False, export_normals=True, export_texcoords=False,
    export_materials='EXPORT', export_cameras=True, export_lights=True, export_extras=False,
    export_animations=False, export_skins=False)

doc = glb_tool.patch(PATH, rename=[(r"^b\.\d+$", "b")])

# extras.galley.radius on every trunk and perch segment: the radius is the empty's uniform scale
doc, bn = glb_tool.read(PATH)
for n in doc["nodes"]:
    nm = n.get("name", "")
    if nm.startswith("lm.trunk.") or nm.startswith("lm.perch."):
        glb_tool.galley_extras(n, radius=round(float(n.get("scale", [0.1])[0]), 4))
glb_tool.write(PATH, doc, bn)

# ---------------------------------------------------------------- checks
doc, info = glb_tool.info(PATH)
names = [n.get("name") for n in doc["nodes"]]
errors = []
if info["triangles"] > 60000:
    errors.append(f"{info['triangles']} triangles, over 60,000")
for need in ("terrain", "camera.hero", "sun", "lm.start.ground", "lm.start.trees", "lm.start.air", "lm.lookout.0"):
    if need not in names:
        errors.append("missing " + need)
for i, n in enumerate(doc["nodes"]):
    nm = n.get("name", "")
    if nm.startswith("lm.trunk.") or nm.startswith("lm.perch."):
        kids = [doc["nodes"][k].get("name") for k in n.get("children", [])]
        if kids != ["b"]:
            errors.append(f"{nm} children {kids}")
        r = n.get("extras", {}).get("galley", {}).get("radius")
        if not (isinstance(r, (int, float)) and 0 < r < 1):
            errors.append(f"{nm} has no extras.galley.radius")
    if nm.startswith("lm.cache.") and nm != "lm.cache.0":
        errors.append(f"{nm}: lm.cache is only the bear bag")
    if "mesh" in n:
        m = doc["meshes"][n["mesh"]]
        modes = {p.get("mode", 4) for p in m["primitives"]}
        if len(modes) != 1:
            errors.append(f"{nm} mixes primitive modes {modes}")
        if "rotation" in n or "scale" in n or "translation" in n:
            errors.append(f"{nm} carries a node transform")
cams = doc.get("cameras", [])
if len(cams) != 1 or cams[0]["type"] != "perspective":
    errors.append("camera: " + str(cams))
else:
    p = cams[0]["perspective"]
    print("EXPORT camera yfov %.4f rad (%.2f deg), aspect %s" % (p["yfov"], p["yfov"] * 57.29578, p.get("aspectRatio")))
lights = doc.get("extensions", {}).get("KHR_lights_punctual", {}).get("lights", [])
if len(lights) != 1 or lights[0]["type"] != "directional":
    errors.append("sun: " + str(lights))
print("EXPORT", PATH, os.path.getsize(PATH), "bytes,", info["triangles"], "triangles,", info["lines"], "lines")
if errors:
    print("EXPORT contract errors:", errors)
    sys.exit(1)
print("EXPORT ok")
