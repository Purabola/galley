"""Step 5 of the tiger: export work/anim.blend to assets/export/animals/tiger.glb and finish it with glb_tool:
root extras galley.parts, clip extras galley.loop/speed, and the mask embedded as an image named tiger_mask
(also written next to the .glb as tiger_mask.png)."""
import bpy, os, sys, ast, shutil, struct, json
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool
WORK = os.path.join(HERE, "work")
OUT = os.path.join(ROOT, "assets/export/animals")
os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "anim.blend"))
sc = bpy.context.scene
rig = bpy.data.objects["tiger"]
parts = list(rig["galley_parts"])
clips = ast.literal_eval(rig["galley_clips"])

# one material: the baked colour on a plain diffuse surface
base = bpy.data.images.load(os.path.join(WORK, "tiger_base.png"), check_existing=False)
base.name = "tiger_base"
base.colorspace_settings.name = "sRGB"
mat = bpy.data.materials.new("tiger")
mat.use_nodes = True
nt = mat.node_tree
bsdf = nt.nodes["Principled BSDF"]
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = base
nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 1.0
bsdf.inputs["Metallic"].default_value = 0.0
wmat = bpy.data.materials.new("whisker")
wmat.use_nodes = True
wmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.85, 0.82, 0.76, 1)
for n in parts:
    ob = bpy.data.objects[n]
    ob.data.materials.clear(); ob.data.materials.append(mat)
th = bpy.data.objects["head.thread"]
th.data.materials.clear(); th.data.materials.append(wmat)

# export only the tiger: the rig, its parts and the whiskers
for o in sc.objects:
    o.select_set(o is rig or o.parent is rig)
rig.animation_data.action = None
path = os.path.join(OUT, "tiger.glb")
bpy.ops.export_scene.gltf(
    filepath=path, export_format='GLB', use_selection=True, export_yup=True, export_apply=False,
    use_mesh_edges=True, export_normals=True, export_texcoords=True, export_materials='EXPORT',
    export_image_format='JPEG', export_image_quality=92,
    export_skins=True, export_influence_nb=4, export_def_bones=True,
    export_animations=True, export_animation_mode='NLA_TRACKS', export_force_sampling=True,
    export_frame_step=1, export_optimize_animation_size=True, export_anim_slide_to_zero=True,
    export_cameras=False, export_lights=False, export_extras=False)

# finish: extras, and the mask
doc = glb_tool.patch(path, parts=parts, clips=clips)
mask_png = os.path.join(OUT, "tiger_mask.png")
shutil.copyfile(os.path.join(WORK, "tiger_mask.png"), mask_png)
doc, bn = glb_tool.read(path)
data = open(mask_png, "rb").read()
pad = (4 - len(bn) % 4) % 4
bn = bn + b"\0" * pad
doc.setdefault("bufferViews", []).append({"buffer": 0, "byteOffset": len(bn), "byteLength": len(data)})
bn = bn + data
doc["buffers"][0]["byteLength"] = len(bn)
doc.setdefault("images", []).append({"name": "tiger_mask", "mimeType": "image/png", "bufferView": len(doc["bufferViews"]) - 1})
mask_index = len(doc["images"]) - 1
hit = 0
for m in doc.get("materials", []):
    if m.get("name", "").split(".")[0] == "tiger":       # Blender may suffix the name (tiger.001)
        m.setdefault("extras", {}).setdefault("galley", {})["mask"] = mask_index
        m["extras"]["galley"]["maskFile"] = "tiger_mask.png"
        m["name"] = "tiger"
        hit += 1
assert hit == 1, "the tiger material was not found: no mask extras written"
for im in doc["images"]:
    if im.get("name", "").startswith("tiger_base") or im.get("mimeType") == "image/jpeg":
        im["name"] = "tiger_base"
glb_tool.write(path, doc, bn)
print("EXPORTED", path, os.path.getsize(path))
