"""Step 5 of the flycatcher: export work/anim.blend to assets/export/animals/flycatcher.glb and finish it with
glb_tool: root extras galley.parts, clip extras galley.loop/speed/fade, the mask embedded as an image named
flycatcher_mask (also written next to the .glb as flycatcher_mask.png), and the rufous plumage (docs/V2.md knob)
embedded as a second baseColor image named flycatcher_rufous, listed in the material extras:

  bird material:   extras.galley = {mask, maskFile, variants: {white: {baseColor}, rufous: {baseColor}}, variant: "white"}
  ribbon material: extras.galley = {variants: {white: {color}, rufous: {color}}}

(image indices into the glTF images array, as for the mask). The default texture on the material is the white morph.
"""
import bpy, os, sys, ast, shutil
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool
WORK = os.path.join(HERE, "work")
OUT = os.path.join(ROOT, "assets/export/animals")
KEY = "flycatcher"
WHITE_RIBBON = (0.86, 0.86, 0.84, 1.0)        # linear
RUFOUS_RIBBON = (0.40, 0.068, 0.010, 1.0)     # linear, sRGB about (0.66, 0.29, 0.10)
os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=os.path.join(WORK, "anim.blend"))
sc = bpy.context.scene
rig = bpy.data.objects[KEY]
parts = list(rig["galley_parts"])
clips = ast.literal_eval(rig["galley_clips"])

base = bpy.data.images.load(os.path.join(WORK, KEY + "_base.png"), check_existing=False)
base.name = KEY + "_base"
base.colorspace_settings.name = "sRGB"
mat = bpy.data.materials.new(KEY)
mat.use_nodes = True
nt = mat.node_tree
bsdf = nt.nodes["Principled BSDF"]
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = base
nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 1.0
bsdf.inputs["Metallic"].default_value = 0.0
rmat = bpy.data.materials.new(KEY + "_ribbon")
rmat.use_nodes = True
rmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = WHITE_RIBBON
rmat.diffuse_color = WHITE_RIBBON
for n in parts:
    ob = bpy.data.objects[n]
    ob.data.materials.clear(); ob.data.materials.append(mat)
th = bpy.data.objects["tail.thread"]
th.data.materials.clear(); th.data.materials.append(rmat)

for o in sc.objects:
    o.select_set(o is rig or o.parent is rig)
rig.animation_data.action = None
path = os.path.join(OUT, KEY + ".glb")
bpy.ops.export_scene.gltf(
    filepath=path, export_format='GLB', use_selection=True, export_yup=True, export_apply=False,
    use_mesh_edges=True, export_normals=True, export_texcoords=True, export_materials='EXPORT',
    export_image_format='AUTO',
    export_skins=True, export_influence_nb=4, export_def_bones=True,
    export_animations=True, export_animation_mode='NLA_TRACKS', export_force_sampling=True,
    export_frame_step=1, export_optimize_animation_size=True, export_anim_slide_to_zero=True,
    export_cameras=False, export_lights=False, export_extras=False)

# finish: extras, the mask and the rufous plumage
doc = glb_tool.patch(path, parts=parts, clips=clips)
mask_png = os.path.join(OUT, KEY + "_mask.png")
shutil.copyfile(os.path.join(WORK, KEY + "_mask.png"), mask_png)
doc, bn = glb_tool.read(path)


def embed(name, file):
    global bn
    data = open(file, "rb").read()
    bn = bn + b"\0" * ((4 - len(bn) % 4) % 4)
    doc.setdefault("bufferViews", []).append({"buffer": 0, "byteOffset": len(bn), "byteLength": len(data)})
    bn = bn + data
    doc["buffers"][0]["byteLength"] = len(bn)
    doc.setdefault("images", []).append({"name": name, "mimeType": "image/png", "bufferView": len(doc["bufferViews"]) - 1})
    return len(doc["images"]) - 1


# the material's own texture is the white baseColor; name its image plainly
base_index = None
for m in doc.get("materials", []):
    t = m.get("pbrMetallicRoughness", {}).get("baseColorTexture")
    if t is not None:
        base_index = doc["textures"][t["index"]]["source"]
        doc["images"][base_index]["name"] = KEY + "_base"
mask_index = embed(KEY + "_mask", mask_png)
ruf_index = embed(KEY + "_rufous", os.path.join(WORK, KEY + "_rufous.png"))
found = 0
for m in doc.get("materials", []):
    if "baseColorTexture" in m.get("pbrMetallicRoughness", {}):
        m["name"] = KEY
        m["extras"] = {"galley": {"mask": mask_index, "maskFile": KEY + "_mask.png", "variant": "white",
                                  "variants": {"white": {"baseColor": base_index}, "rufous": {"baseColor": ruf_index}}}}
        found += 1
    elif m.get("name", "").startswith(KEY + "_ribbon"):
        m["name"] = KEY + "_ribbon"
        m["extras"] = {"galley": {"variants": {"white": {"color": list(WHITE_RIBBON)}, "rufous": {"color": list(RUFOUS_RIBBON)}}}}
        found += 1
assert found == 2, "materials not found: %d" % found
glb_tool.write(path, doc, bn)
print("EXPORTED", path, os.path.getsize(path), "images", [(i, im.get("name")) for i, im in enumerate(doc["images"])])
