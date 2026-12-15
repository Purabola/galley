"""Step 5 of the bear: export work/anim.blend to assets/export/animals/bear.glb and finish it with glb_tool:
root extras galley.parts, clip extras galley.loop/speed (and fadeIn/fadeOut on some one-shots), the mask
embedded as an image named bear_mask (also written next to the .glb as bear_mask.png), and the coat knob: the
black and blond coats embedded as images bear_black and bear_blond, listed in the material extras

  extras.galley = {mask, maskFile, variant: "cinnamon", variants: {cinnamon|black|blond: {baseColor: <image>}}}

(image indices). The material's own texture is the cinnamon coat (bear_base)."""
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
rig = bpy.data.objects["bear"]
parts = list(rig["galley_parts"])
clips = ast.literal_eval(rig["galley_clips"])

# one material: the baked colour on a plain diffuse surface
base = bpy.data.images.load(os.path.join(WORK, "bear_base.png"), check_existing=False)
base.name = "bear_base"
base.colorspace_settings.name = "sRGB"
for m_ in [m_ for m_ in bpy.data.materials if m_.name.startswith("bear")]:
    bpy.data.materials.remove(m_)            # the work material, so the exported one is named exactly "bear"
mat = bpy.data.materials.new("bear")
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

# export only the bear: the rig and its parts
for o in sc.objects:
    o.select_set(o is rig or o.parent is rig)
rig.animation_data.action = None
path = os.path.join(OUT, "bear.glb")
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
mask_png = os.path.join(OUT, "bear_mask.png")
shutil.copyfile(os.path.join(WORK, "bear_mask.png"), mask_png)
doc, bn = glb_tool.read(path)


def embed(name, file, mime):
    global bn
    data = open(file, "rb").read()
    bn = bn + b"\0" * ((4 - len(bn) % 4) % 4)
    doc.setdefault("bufferViews", []).append({"buffer": 0, "byteOffset": len(bn), "byteLength": len(data)})
    bn = bn + data
    doc["buffers"][0]["byteLength"] = len(bn)
    doc.setdefault("images", []).append({"name": name, "mimeType": mime, "bufferView": len(doc["bufferViews"]) - 1})
    return len(doc["images"]) - 1


# the other coats (docs/V2.md knob), as JPEG like the default texture the exporter writes
st = sc.render.image_settings
st.file_format = 'JPEG'; st.color_mode = 'RGB'; st.quality = 92
sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
coat_jpg = {}
for coat in ("black", "blond"):
    imc = bpy.data.images.load(os.path.join(WORK, f"bear_{coat}.png"), check_existing=False)
    imc.colorspace_settings.name = "sRGB"
    coat_jpg[coat] = os.path.join(WORK, f"bear_{coat}.jpg")
    imc.save_render(coat_jpg[coat], scene=sc)
base_index = None
for m in doc.get("materials", []):
    t = m.get("pbrMetallicRoughness", {}).get("baseColorTexture")
    if t is not None:
        base_index = doc["textures"][t["index"]]["source"]
        doc["images"][base_index]["name"] = "bear_base"
mask_index = embed("bear_mask", mask_png, "image/png")
variants = {"cinnamon": {"baseColor": base_index}}
for coat in ("black", "blond"):
    variants[coat] = {"baseColor": embed(f"bear_{coat}", coat_jpg[coat], "image/jpeg")}
found = 0
for m in doc.get("materials", []):
    if m.get("name") == "bear":
        m["extras"] = {"galley": {"mask": mask_index, "maskFile": "bear_mask.png", "variant": "cinnamon",
                                  "variants": variants}}
        found += 1
assert found == 1, found
glb_tool.write(path, doc, bn)
print("EXPORTED", path, os.path.getsize(path), "images", [(i, im.get("name"), im.get("mimeType")) for i, im in enumerate(doc["images"])])
