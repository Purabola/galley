"""Step 6 of the jay: export work/anim.blend to assets/export/animals/jay.glb and finish it with glb_tool (as the
tiger's export.py): root extras galley.parts, clip extras galley.loop/speed/fade, and the mask embedded as an image
named jay_mask (also written next to the .glb as jay_mask.png)."""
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
rig = bpy.data.objects["jay"]
parts = list(rig["galley_parts"])
clips = ast.literal_eval(rig["galley_clips"])

# one material: the colour on a plain diffuse surface
base = bpy.data.images.load(os.path.join(WORK, "jay_base.png"), check_existing=False)
base.name = "jay_base"
base.colorspace_settings.name = "sRGB"
for m in list(bpy.data.materials):
    bpy.data.materials.remove(m)
mat = bpy.data.materials.new("jay")
mat.use_nodes = True
nt = mat.node_tree
bsdf = nt.nodes["Principled BSDF"]
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = base
nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 1.0
bsdf.inputs["Metallic"].default_value = 0.0
for n in parts:
    ob = bpy.data.objects[n]
    ob.data.materials.clear(); ob.data.materials.append(mat)

for o in sc.objects:
    o.select_set(o is rig or o.parent is rig)
rig.animation_data.action = None
path = os.path.join(OUT, "jay.glb")
bpy.ops.export_scene.gltf(
    filepath=path, export_format='GLB', use_selection=True, export_yup=True, export_apply=False,
    use_mesh_edges=False, export_normals=True, export_texcoords=True, export_materials='EXPORT',
    export_image_format='JPEG', export_image_quality=92,
    export_skins=True, export_influence_nb=4, export_def_bones=True,
    export_animations=True, export_animation_mode='NLA_TRACKS', export_force_sampling=True,
    export_frame_step=1, export_optimize_animation_size=True, export_anim_slide_to_zero=True,
    export_cameras=False, export_lights=False, export_extras=False)

doc = glb_tool.patch(path, parts=parts, clips=clips)
# the exporter writes STEP for channels that never change; make every sampler LINEAR (same motion, as the brief asks)
import numpy as np
doc, bn = glb_tool.read(path)
acc, bvs = doc["accessors"], doc["bufferViews"]
nstep = 0
for an in doc["animations"]:
    for smp in an["samplers"]:
        if smp.get("interpolation") == "STEP":
            a = acc[smp["output"]]; v = bvs[a["bufferView"]]
            k = {"VEC3": 3, "VEC4": 4, "SCALAR": 1}[a["type"]]
            out = np.frombuffer(bn, np.float32, a["count"] * k, v.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(-1, k)
            assert np.ptp(out, axis=0).max() < 1e-6, "a STEP channel that moves"
            smp["interpolation"] = "LINEAR"; nstep += 1
glb_tool.write(path, doc, bn)
print("STEP samplers made LINEAR", nstep)
mask_png = os.path.join(OUT, "jay_mask.png")
shutil.copyfile(os.path.join(WORK, "jay_mask.png"), mask_png)
doc, bn = glb_tool.read(path)
data = open(mask_png, "rb").read()
bn = bn + b"\0" * ((4 - len(bn) % 4) % 4)
doc.setdefault("bufferViews", []).append({"buffer": 0, "byteOffset": len(bn), "byteLength": len(data)})
bn = bn + data
doc["buffers"][0]["byteLength"] = len(bn)
doc.setdefault("images", []).append({"name": "jay_mask", "mimeType": "image/png", "bufferView": len(doc["bufferViews"]) - 1})
mask_index = len(doc["images"]) - 1
for m in doc.get("materials", []):
    if m.get("name") == "jay":
        m.setdefault("extras", {}).setdefault("galley", {})["mask"] = mask_index
        m["extras"]["galley"]["maskFile"] = "jay_mask.png"
for im in doc["images"]:
    if im.get("name", "").startswith("jay_base") or im.get("mimeType") == "image/jpeg":
        im["name"] = "jay_base"
glb_tool.write(path, doc, bn)
print("EXPORTED", path, os.path.getsize(path))
