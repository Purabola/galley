"""Step 4 of the squirrel: export work/anim.blend to assets/export/animals/squirrel.glb and finish it with glb_tool:
root extras galley.parts, clip extras galley.loop/speed, and the mask embedded as an image named squirrel_mask
(also written next to the .glb as squirrel_mask.png). The ear tufts go out as glTF lines (ear.L.thread, ear.R.thread).
"""
import bpy, os, sys, ast, shutil
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool
WORK = os.path.join(HERE, "work")
OUT = os.path.join(ROOT, "assets/export/animals")
os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "anim.blend"))
sc = bpy.context.scene
rig = bpy.data.objects["squirrel"]
parts = list(rig["galley_parts"])
clips = ast.literal_eval(rig["galley_clips"])

# one material: the painted colour on a plain diffuse surface (drop the look material mesh.blend carried)
for m_ in [m_ for m_ in bpy.data.materials if m_.name.startswith("squirrel")]:
    bpy.data.materials.remove(m_)
base = bpy.data.images.load(os.path.join(WORK, "squirrel_base.png"), check_existing=False)
base.name = "squirrel_base"
base.colorspace_settings.name = "sRGB"
mat = bpy.data.materials.new("squirrel")
mat.use_nodes = True
nt = mat.node_tree
bsdf = nt.nodes["Principled BSDF"]
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = base
nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 1.0
bsdf.inputs["Metallic"].default_value = 0.0
tmat = bpy.data.materials.new("tuft")
tmat.use_nodes = True
c = tuple(int("C8C8D0"[i:i + 2], 16) / 255 for i in (0, 2, 4))
c = tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)
tmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = c + (1,)
tmat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 1.0
cmat = bpy.data.materials.new("cone")
cmat.use_nodes = True
c = tuple(int("7A5236"[i:i + 2], 16) / 255 for i in (0, 2, 4))      # ponderosa cone brown, flat
c = tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)
cmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = c + (1,)
cmat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 1.0
cone = bpy.data.objects["prop.cone"]
cone.data.materials.clear(); cone.data.materials.append(cmat)
for n in parts:
    ob = bpy.data.objects[n]
    ob.data.materials.clear(); ob.data.materials.append(mat)
for n in ("ear.L.thread", "ear.R.thread"):
    th = bpy.data.objects[n]
    th.data.materials.clear(); th.data.materials.append(tmat)

for o in sc.objects:
    o.select_set(o is rig or o.parent is rig)
rig.animation_data.action = None
path = os.path.join(OUT, "squirrel.glb")
bpy.ops.export_scene.gltf(
    filepath=path, export_format='GLB', use_selection=True, export_yup=True, export_apply=False,
    use_mesh_edges=True, export_normals=True, export_texcoords=True, export_materials='EXPORT',
    export_image_format='AUTO',
    export_skins=True, export_influence_nb=4, export_def_bones=True,
    export_animations=True, export_animation_mode='NLA_TRACKS', export_force_sampling=True,
    export_frame_step=1, export_optimize_animation_size=True, export_anim_slide_to_zero=True,
    export_cameras=False, export_lights=False, export_extras=False)

doc = glb_tool.patch(path, parts=parts, clips=clips)
mask_png = os.path.join(OUT, "squirrel_mask.png")
shutil.copyfile(os.path.join(WORK, "squirrel_mask.png"), mask_png)
doc, bn = glb_tool.read(path)
data = open(mask_png, "rb").read()
bn = bn + b"\0" * ((4 - len(bn) % 4) % 4)
doc.setdefault("bufferViews", []).append({"buffer": 0, "byteOffset": len(bn), "byteLength": len(data)})
bn = bn + data
doc["buffers"][0]["byteLength"] = len(bn)
doc.setdefault("images", []).append({"name": "squirrel_mask", "mimeType": "image/png", "bufferView": len(doc["bufferViews"]) - 1})
mask_index = len(doc["images"]) - 1
for m in doc.get("materials", []):
    if m.get("name") == "squirrel":
        m.setdefault("extras", {}).setdefault("galley", {})["mask"] = mask_index
        m["extras"]["galley"]["maskFile"] = "squirrel_mask.png"
assert any(m.get("extras", {}).get("galley", {}).get("mask") == mask_index for m in doc["materials"]), "mask not attached"
# constant channels come out as STEP; their values do not change, so LINEAR is the same motion (contract: linear keys)
for a in doc.get("animations", []):
    for smp in a["samplers"]:
        if smp.get("interpolation") == "STEP":
            smp["interpolation"] = "LINEAR"
for im in doc["images"][:-1]:
    if im.get("name", "").startswith("squirrel_base"):
        im["name"] = "squirrel_base"
glb_tool.write(path, doc, bn)
print("EXPORTED", path, os.path.getsize(path))
