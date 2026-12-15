"""Builds the committed pass-frame fixture in Tests/Fixtures/passes.

Run headless with Blender 5.3:

    /Applications/Blender.app/Contents/MacOS/Blender -b --python Tests/Fixtures/make_passes.py

It imports Tests/Fixtures/testdog.glb when that file exists (pass indices by part order), else builds a stand-in
scene of a few primitives named after the parts with pass indices 1..3. It sits on Tests/Fixtures/testplace.glb or a
ground plane, enables Depth, Normal, Object Index, Diffuse Color, Diffuse Direct and the AOV `galley_mask`, renders
one small Cycles frame to a multilayer EXR, and runs tools/split_passes.py into Tests/Fixtures/passes/.

The committed fixture is rendered at 240x160 by default so all passes stay under 3 MB; pass `--size 480x320` for a
full-size render. `preview.png` in the output folder is the plain RGB render of the same frame, for comparison.
"""

import math
import os
import subprocess
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DEFAULT_OUT = os.path.join(HERE, "passes")
DEFAULT_EXR_DIR = os.path.join(ROOT, "frames", "passes-render")
SPLIT_SCRIPT = os.path.join(ROOT, "tools", "split_passes.py")

# the part order of docs/ASSETS.md, used when a real testdog.glb is present
PART_ORDER = ["body", "head", "jaw", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail",
              "wing.L", "wing.R"]


def _args():
    argv = sys.argv
    args = argv[argv.index("--") + 1:] if "--" in argv else []
    opts = {
        "size": (240, 160),
        "samples": 8,
        "out": DEFAULT_OUT,
        "exr_dir": DEFAULT_EXR_DIR,
        "preview": None,
    }
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--size" and i + 1 < len(args):
            w, _, h = args[i + 1].lower().partition("x")
            opts["size"] = (max(16, int(w)), max(16, int(h)))
            i += 2
        elif a == "--samples" and i + 1 < len(args):
            opts["samples"] = max(1, int(args[i + 1]))
            i += 2
        elif a == "--out" and i + 1 < len(args):
            opts["out"] = os.path.abspath(args[i + 1])
            i += 2
        elif a == "--exr-dir" and i + 1 < len(args):
            opts["exr_dir"] = os.path.abspath(args[i + 1])
            i += 2
        elif a == "--preview" and i + 1 < len(args):
            opts["preview"] = os.path.abspath(args[i + 1])
            i += 2
        elif a in ("-h", "--help"):
            print(__doc__)
            raise SystemExit(0)
        else:
            print("make_passes.py: unknown argument %r" % a, file=sys.stderr)
            raise SystemExit(2)
    if opts["preview"] is None:
        opts["preview"] = os.path.join(opts["out"], "preview.png")
    return opts


# ---------------------------------------------------------------- materials and mask nodes

def _nmath(nt, op, a, b=None, c=None, clamp=False):
    n = nt.nodes.new("ShaderNodeMath")
    n.operation = op
    n.use_clamp = clamp
    for idx, v in enumerate((a, b, c)):
        if v is None:
            continue
        if isinstance(v, (int, float)):
            n.inputs[idx].default_value = float(v)
        else:
            nt.links.new(v, n.inputs[idx])
    return n.outputs[0]


def _ndist(nt, vec_socket, point):
    n = nt.nodes.new("ShaderNodeVectorMath")
    n.operation = "DISTANCE"
    nt.links.new(vec_socket, n.inputs[0])
    n.inputs[1].default_value = point
    return n.outputs["Value"]


def _make_material(name, base, mask_kind, coords=False):
    """A rough Principled material with an AOV output holding a simple procedural galley_mask.

    mask_kind: 'body' (red stripes), 'head' (green pale lower head, blue eyes/nose/mouth), 'legs' (red bands),
    'none' (black). `coords` builds the mask from Object coordinates, so transforms must be applied first.
    """
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (base[0], base[1], base[2], 1.0)
        bsdf.inputs["Roughness"].default_value = 0.85
        try:
            bsdf.inputs["Specular IOR Level"].default_value = 0.2
        except Exception:
            pass
    aov = nt.nodes.new("ShaderNodeOutputAOV")
    aov.aov_name = "galley_mask"

    if mask_kind == "none" or not coords:
        rgb = nt.nodes.new("ShaderNodeRGB")
        rgb.outputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
        nt.links.new(rgb.outputs[0], aov.inputs["Color"])
        return m

    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(tc.outputs["Object"], sep.inputs[0])
    x, y, z = sep.outputs["X"], sep.outputs["Y"], sep.outputs["Z"]
    comb = nt.nodes.new("ShaderNodeCombineColor")
    red = 0.0
    green = 0.0
    blue = 0.0

    if mask_kind == "body":
        # bold dark stripes across the flank, wavering a little with height
        phase = _nmath(nt, "ADD", _nmath(nt, "MULTIPLY", x, 11.0), _nmath(nt, "MULTIPLY", z, 3.0))
        red = _nmath(nt, "GREATER_THAN", _nmath(nt, "SINE", phase), 0.35)
    elif mask_kind == "legs":
        phase = _nmath(nt, "MULTIPLY", z, 22.0)
        red = _nmath(nt, "GREATER_THAN", _nmath(nt, "SINE", phase), 0.2)
    elif mask_kind == "head":
        # pale lower jaw / throat
        green = _nmath(nt, "LESS_THAN", z, 0.86)
        # eyes, nose and mouth as blue dots
        eye_l = _nmath(nt, "LESS_THAN", _ndist(nt, tc.outputs["Object"], (1.02, 0.18, 0.98)), 0.075)
        eye_r = _nmath(nt, "LESS_THAN", _ndist(nt, tc.outputs["Object"], (1.02, -0.18, 0.98)), 0.075)
        eyes = _nmath(nt, "MAXIMUM", eye_l, eye_r)
        nose = _nmath(nt, "MULTIPLY",
                      _nmath(nt, "LESS_THAN", _ndist(nt, tc.outputs["Object"], (1.33, 0.0, 0.85)), 0.065), 0.667)
        mouth = _nmath(nt, "MULTIPLY",
                       _nmath(nt, "LESS_THAN", _ndist(nt, tc.outputs["Object"], (1.25, 0.0, 0.755)), 0.055), 0.333)
        blue = _nmath(nt, "MAXIMUM", eyes, _nmath(nt, "MAXIMUM", nose, mouth))

    def _set(sock, value):
        if isinstance(value, (int, float)):
            sock.default_value = float(value)
        else:
            nt.links.new(value, sock)

    _set(comb.inputs["Red"], red)
    _set(comb.inputs["Green"], green)
    _set(comb.inputs["Blue"], blue)
    nt.links.new(comb.outputs["Color"], aov.inputs["Color"])
    return m


def _assign_material(obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(mat)


def _apply_transforms(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


# ---------------------------------------------------------------- stand-in scene

def _add_sphere(name, location, scale, pass_index, material):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=1.0, location=location)
    obj = bpy.context.object
    obj.name = name
    obj.scale = scale
    _apply_transforms(obj)
    obj.pass_index = pass_index
    obj.data.polygons.foreach_set("use_smooth", [True] * len(obj.data.polygons))
    _assign_material(obj, material)
    return obj


def _add_cylinder(name, location, radius, depth, pass_index, material, rot=None):
    bpy.ops.mesh.primitive_cylinder_add(vertices=16, radius=radius, depth=depth, location=location)
    obj = bpy.context.object
    obj.name = name
    if rot is not None:
        obj.rotation_euler = rot
    _apply_transforms(obj)
    obj.pass_index = pass_index
    obj.data.polygons.foreach_set("use_smooth", [True] * len(obj.data.polygons))
    _assign_material(obj, material)
    return obj


def build_stand_in():
    """A small dog-like animal of primitives: body (1), head (2), legs and tail (3) on a ground plane (0)."""
    body_mat = _make_material("standin_body", (0.86, 0.48, 0.16), "body", coords=True)
    head_mat = _make_material("standin_head", (0.92, 0.58, 0.24), "head", coords=True)
    legs_mat = _make_material("standin_legs", (0.42, 0.24, 0.12), "legs", coords=True)
    ground_mat = _make_material("standin_ground", (0.24, 0.29, 0.17), "none")

    _add_sphere("body", (0.0, 0.0, 0.62), (0.72, 0.29, 0.27), 1, body_mat)
    _add_sphere("head", (0.86, 0.0, 0.90), (0.30, 0.25, 0.25), 2, head_mat)
    _add_sphere("snout", (1.18, 0.0, 0.85), (0.17, 0.115, 0.10), 2, head_mat)
    for sx, bx in ((1, 0.38), (-1, -0.38)):
        for sy, by in ((1, 0.18), (-1, -0.18)):
            _add_cylinder("leg", (bx, by, 0.28), 0.07, 0.56, 3, legs_mat)
    _add_cylinder("tail", (-0.88, 0.0, 0.86), 0.06, 0.58, 3, legs_mat,
                  rot=(0.0, math.radians(-55.0), 0.0))

    bpy.ops.mesh.primitive_plane_add(size=14.0, location=(0.0, 0.0, 0.0))
    ground = bpy.context.object
    ground.name = "ground"
    ground.pass_index = 0
    _assign_material(ground, ground_mat)
    return None, None


# ---------------------------------------------------------------- real assets when present

def _ensure_aov_on_materials(objs):
    for obj in objs:
        if obj.type != "MESH":
            continue
        for mat in obj.data.materials:
            if not mat or not mat.use_nodes:
                continue
            nt = mat.node_tree
            has_aov = any(n.bl_idname == "ShaderNodeOutputAOV" and n.aov_name == "galley_mask"
                          for n in nt.nodes)
            if has_aov:
                continue
            aov = nt.nodes.new("ShaderNodeOutputAOV")
            aov.aov_name = "galley_mask"
            # use a mask image texture when the material already has one
            mask_node = None
            for n in nt.nodes:
                if n.bl_idname == "ShaderNodeTexImage" and n.image and "mask" in n.image.name.lower():
                    mask_node = n
                    break
            if mask_node is not None:
                nt.links.new(mask_node.outputs["Color"], aov.inputs["Color"])
            else:
                rgb = nt.nodes.new("ShaderNodeRGB")
                rgb.outputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
                nt.links.new(rgb.outputs[0], aov.inputs["Color"])


def import_scene_assets():
    """Returns (camera, light) imported or None when stand-in pieces must be made."""
    dog_path = os.path.join(HERE, "testdog.glb")
    place_path = os.path.join(HERE, "testplace.glb")
    camera = None
    if dog_path and os.path.exists(dog_path):
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=dog_path)
        added = [o for o in bpy.data.objects if o not in before]
        meshes = [o for o in added if o.type == "MESH"]
        next_index = 1
        for obj in meshes:
            base = obj.name
            # strip Blender's .001 suffix but keep part names such as ear.L
            parts = base.rsplit(".", 1)
            if len(parts) == 2 and parts[1].isdigit() and len(parts[1]) == 3:
                base = parts[0]
            if base in PART_ORDER:
                obj.pass_index = PART_ORDER.index(base) + 1
            else:
                obj.pass_index = next_index
            next_index = max(next_index, obj.pass_index + 1)
        _ensure_aov_on_materials(added)
        print("make_passes: imported %s (%d meshes)" % (os.path.basename(dog_path), len(meshes)))

    if os.path.exists(place_path):
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=place_path)
        added = [o for o in bpy.data.objects if o not in before]
        for obj in added:
            if obj.type == "CAMERA" and camera is None:
                camera = obj
            if obj.type == "MESH":
                obj.pass_index = 0
            if obj.type == "LIGHT":
                pass
        _ensure_aov_on_materials(added)
        print("make_passes: imported %s" % os.path.basename(place_path))
    return camera


def add_camera_and_sun(camera=None):
    sc = bpy.context.scene
    if camera is None:
        cam_data = bpy.data.cameras.new("camera.hero")
        cam_data.lens = 52.0
        camera = bpy.data.objects.new("camera.hero", cam_data)
        sc.collection.objects.link(camera)
        camera.location = (2.6, -3.6, 1.55)
        target = Vector((0.10, 0.0, 0.66))
        direction = target - camera.location
        camera.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    sc.camera = camera

    sun_data = bpy.data.lights.new("sun", type="SUN")
    sun_data.energy = 3.2
    sun_data.angle = math.radians(2.0)
    sun = bpy.data.objects.new("sun", sun_data)
    sc.collection.objects.link(sun)
    sun.location = (2.2, -3.2, 5.0)
    target = Vector((0.0, 0.0, 0.55))
    sun.rotation_euler = (target - sun.location).to_track_quat("-Z", "Y").to_euler()
    return camera, sun


# ---------------------------------------------------------------- render

def setup_world():
    sc = bpy.context.scene
    world = bpy.data.worlds.new("PassWorld")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.015, 0.022, 0.05, 1.0)
        bg.inputs[1].default_value = 0.8


def setup_render(size, samples):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = False
    sc.cycles.max_bounces = 2
    sc.cycles.diffuse_bounces = 1
    sc.cycles.glossy_bounces = 0
    sc.cycles.transmission_bounces = 0
    sc.cycles.seed = 0
    sc.render.resolution_x = size[0]
    sc.render.resolution_y = size[1]
    sc.render.resolution_percentage = 100
    sc.render.pixel_aspect_x = 1.0
    sc.render.pixel_aspect_y = 1.0
    sc.render.film_transparent = False
    sc.render.fps = 24
    try:
        sc.view_settings.view_transform = "Standard"
    except Exception:
        pass


def setup_compositor(exr_dir):
    sc = bpy.context.scene
    vl = sc.view_layers[0]
    for flag in ("use_pass_z", "use_pass_normal", "use_pass_object_index",
                 "use_pass_diffuse_color", "use_pass_diffuse_direct"):
        setattr(vl, flag, True)
    for existing in list(vl.aovs):
        if existing.name == "galley_mask":
            vl.aovs.remove(existing)
    aov = vl.aovs.add()
    aov.name = "galley_mask"
    aov.type = "COLOR"

    ng = bpy.data.node_groups.new("GalleyPasses", "CompositorNodeTree")
    sc.compositing_node_group = ng
    sc.render.use_compositing = True
    rl = ng.nodes.new("CompositorNodeRLayers")
    rl.scene = sc
    rl.layer = vl.name
    fo = ng.nodes.new("CompositorNodeOutputFile")
    fo.directory = exr_dir
    fo.file_name = "0001"
    fo.format.media_type = "MULTI_LAYER_IMAGE"
    fo.format.color_depth = "32"
    fo.format.exr_codec = "ZIP"
    wanted = [
        ("FLOAT", "Depth"),
        ("VECTOR", "Normal"),
        ("FLOAT", "Object Index"),
        ("RGBA", "Diffuse Direct"),
        ("RGBA", "Diffuse Color"),
        ("RGBA", "galley_mask"),
    ]
    for sock_type, name in wanted:
        fo.file_output_items.new(sock_type, name)
    for _, name in wanted:
        src = rl.outputs.get(name)
        dst = fo.inputs.get(name)
        if src is None or dst is None:
            raise RuntimeError("compositor has no socket for pass %r" % name)
        ng.links.new(src, dst)
    return ng


def render_preview(path, size, samples):
    sc = bpy.context.scene
    sc.compositing_node_group = None
    sc.render.use_compositing = False
    sc.render.image_settings.media_type = "IMAGE"
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.image_settings.color_depth = "8"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def main():
    opts = _args()
    out_dir = opts["out"]
    exr_dir = opts["exr_dir"]
    os.makedirs(out_dir, exist_ok=True)
    os.makedirs(exr_dir, exist_ok=True)
    # clean stale EXR output
    for f in os.listdir(exr_dir):
        if f.lower().endswith(".exr"):
            os.remove(os.path.join(exr_dir, f))

    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    setup_world()
    camera = import_scene_assets()
    if not any(o.type == "MESH" for o in bpy.data.objects):
        build_stand_in()
    elif camera is None and not any("standin" in m.name for m in bpy.data.materials):
        # imported dog but no place: still needs a ground plane to stand on
        ground_mat = _make_material("standin_ground", (0.24, 0.29, 0.17), "none")
        bpy.ops.mesh.primitive_plane_add(size=14.0, location=(0.0, 0.0, 0.0))
        ground = bpy.context.object
        ground.name = "ground"
        ground.pass_index = 0
        _assign_material(ground, ground_mat)
    add_camera_and_sun(camera)
    setup_render(opts["size"], opts["samples"])
    setup_compositor(exr_dir)

    bpy.ops.render.render(write_still=False)
    exrs = sorted(os.path.join(exr_dir, f) for f in os.listdir(exr_dir) if f.lower().endswith(".exr"))
    if not exrs:
        print("make_passes.py: Blender wrote no EXR into %s" % exr_dir, file=sys.stderr)
        return 1
    exr_path = exrs[-1]
    print("make_passes: wrote %s (%d bytes)" % (exr_path, os.path.getsize(exr_path)))

    # clear stale split files, then run split_passes.py into the fixture folder
    for f in os.listdir(out_dir):
        if f.endswith(".json") or f.endswith(".f32"):
            os.remove(os.path.join(out_dir, f))
    cmd = [bpy.app.binary_path, "-b", "--python", SPLIT_SCRIPT, "--", exr_path, out_dir]
    res = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
    if res.stdout:
        print(res.stdout.rstrip())
    if res.returncode != 0:
        print(res.stderr.rstrip(), file=sys.stderr)
        print("make_passes.py: split_passes.py failed", file=sys.stderr)
        return 1

    render_preview(opts["preview"], opts["size"], opts["samples"])
    total = sum(os.path.getsize(os.path.join(out_dir, f)) for f in os.listdir(out_dir)
                if os.path.isfile(os.path.join(out_dir, f)))
    print("make_passes: fixture %dx%d in %s, %d bytes (%.2f MB)" % (
        opts["size"][0], opts["size"][1], out_dir, total, total / (1024.0 * 1024.0)))
    if total > 3 * 1024 * 1024:
        print("make_passes.py: warning: fixture is over 3 MB; render a smaller --size", file=sys.stderr)
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Exception as exc:
        print("make_passes.py: error: %s" % exc, file=sys.stderr)
        raise
    raise SystemExit(code)
