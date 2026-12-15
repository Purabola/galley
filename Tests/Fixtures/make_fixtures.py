"""Build the Galley V2 glTF test fixtures with Blender 5.3 (headless).

Run:
    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \
        --python Tests/Fixtures/make_fixtures.py -- Tests/Fixtures

Writes:
    testdog.glb        rigged quadruped animal following docs/ASSETS.md
    testdog_mask.png   256x256 data mask for testdog (red stripes, green belly, blue eyes/nose)
    testplace.glb      place layout following docs/ASSETS.md

The script finishes by reading both .glb files back and printing a verified summary.
"""

import json
import math
import os
import struct
import sys
import tempfile
import zlib

import bmesh
import bpy
from mathutils import Matrix, Quaternion, Vector

TEX_SIZE = 256

DOG_PARTS = ["body", "head", "ear.L", "ear.R", "leg.FL", "leg.FR",
             "leg.BL", "leg.BR", "tail"]

# ---------------------------------------------------------------------------
# PNG writer / reader (pure Python, no third-party packages)
# ---------------------------------------------------------------------------

def write_png(path, width, height, rows_rgb):
    """rows_rgb: list of height rows (top to bottom), each a list of (r,g,b)."""
    raw = bytearray()
    for row in rows_rgb:
        raw.append(0)
        for r, g, b in row:
            raw.extend((r, g, b))

    def chunk(tag, payload):
        return (struct.pack(">I", len(payload)) + tag + payload +
                struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def read_png_rgb(path):
    """Decode an 8-bit non-interlaced RGB PNG written by write_png."""
    with open(path, "rb") as f:
        data = f.read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    off = 8
    idat = bytearray()
    width = height = 0
    while off < len(data):
        (clen,) = struct.unpack_from(">I", data, off)
        tag = data[off + 4:off + 8]
        payload = data[off + 8:off + 8 + clen]
        off += 12 + clen
        if tag == b"IHDR":
            width, height, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", payload)
            assert depth == 8 and ctype == 2 and interlace == 0, "unsupported PNG"
        elif tag == b"IDAT":
            idat.extend(payload)
        elif tag == b"IEND":
            break
    raw = zlib.decompress(bytes(idat))
    rows = []
    stride = width * 3
    for y in range(height):
        line = raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)]
        assert raw[y * (stride + 1)] == 0, "filtered PNG unsupported"
        rows.append([tuple(line[x * 3:x * 3 + 3]) for x in range(width)])
    return width, height, rows


# ---------------------------------------------------------------------------
# GLB read / write helpers
# ---------------------------------------------------------------------------

def read_glb(path):
    with open(path, "rb") as f:
        data = f.read()
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    assert magic == b"glTF" and version == 2
    off = 12
    chunks = []
    while off < length:
        clen, ctype = struct.unpack_from("<I4s", data, off)
        chunks.append((ctype, data[off + 8:off + 8 + clen]))
        off += 8 + clen
    js = json.loads(chunks[0][1].decode("utf-8"))
    bin_chunk = chunks[1][1] if len(chunks) > 1 else b""
    return js, bin_chunk


def write_glb(path, js, bin_chunk):
    jb = json.dumps(js, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    jb += b" " * ((4 - len(jb) % 4) % 4)
    chunks = [(b"JSON", jb)]
    if bin_chunk:
        bb = bin_chunk + b"\x00" * ((4 - len(bin_chunk) % 4) % 4)
        chunks.append((b"BIN\x00", bb))
    total = 12 + sum(8 + len(p) for _, p in chunks)
    out = bytearray(struct.pack("<4sII", b"glTF", 2, total))
    for ctype, payload in chunks:
        out.extend(struct.pack("<I", len(payload)))
        out.extend(ctype)
        out.extend(payload)
    with open(path, "wb") as f:
        f.write(out)


# ---------------------------------------------------------------------------
# Scene helpers
# ---------------------------------------------------------------------------

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def link(obj):
    bpy.context.scene.collection.objects.link(obj)
    return obj


def make_box(name, bounds, uv_func, material=None):
    x0, x1, y0, y1, z0, z1 = bounds
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x = x0 + (v.co.x + 0.5) * (x1 - x0)
        v.co.y = y0 + (v.co.y + 0.5) * (y1 - y0)
        v.co.z = z0 + (v.co.z + 0.5) * (z1 - z0)
    bm.normal_update()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    for face in bm.faces:
        n = face.normal
        for loop in face.loops:
            loop[uv_layer].uv = uv_func(tuple(loop.vert.co),
                                        (n.x, n.y, n.z))
    bm.to_mesh(mesh)
    bm.free()
    mesh.validate()
    mesh.update()
    obj = link(bpy.data.objects.new(name, mesh))
    if material is not None:
        mesh.materials.append(material)
    return obj


def make_mesh_object(name, verts, faces, edges, material=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, edges, faces)
    mesh.validate()
    mesh.update()
    obj = link(bpy.data.objects.new(name, mesh))
    if material is not None:
        mesh.materials.append(material)
    return obj


def make_simple_material(name, rgb, roughness=0.8):
    mat = bpy.data.materials.new(name)
    if mat.node_tree is None:
        mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF") if mat.node_tree else None
    if bsdf is not None:
        lin = tuple(c ** 2.2 for c in rgb) + (1.0,)
        bsdf.inputs["Base Color"].default_value = lin
        bsdf.inputs["Roughness"].default_value = roughness
    mat.diffuse_color = tuple(rgb) + (1.0,)
    return mat


# ---------------------------------------------------------------------------
# Dog UV layouts and textures
# ---------------------------------------------------------------------------

def uv_body(co, n):
    x, y, z = co
    ax, ay, az = abs(n[0]), abs(n[1]), abs(n[2])
    if ax >= ay and ax >= az:          # side faces: u across length, v up the side
        return ((y + 0.5) / 1.0, 0.10 + 0.40 * (z - 0.30) / 0.30)
    if az >= ax and az >= ay:          # top / bottom
        if n[2] < 0:
            return ((y + 0.5), 0.05)    # belly row (green band)
        return ((y + 0.5), 0.45)
    return ((x + 0.15) / 0.30, 0.10 + 0.40 * (z - 0.30) / 0.30)


def uv_head(co, n):
    x, y, z = co
    ax, ay, az = abs(n[0]), abs(n[1]), abs(n[2])
    if ay >= ax and ay >= az and n[1] < 0:   # front face (snout), faces glTF +Z
        return (0.10 + 0.30 * (x + 0.11) / 0.22,
                0.62 + 0.30 * (z - 0.50) / 0.28)
    if ax >= ay and ax >= az:
        return (0.55 + 0.35 * (y + 0.80) / 0.25,
                0.62 + 0.30 * (z - 0.50) / 0.28)
    if az >= ax and az >= ay:
        return (0.55 + 0.35 * (x + 0.11) / 0.22,
                0.62 + 0.30 * (y + 0.80) / 0.25)
    return (0.55 + 0.35 * (x + 0.11) / 0.22,
            0.62 + 0.30 * (z - 0.50) / 0.28)


def plain_uv(bounds):
    x0, x1, y0, y1, z0, z1 = bounds
    dx, dy, dz = max(x1 - x0, 1e-6), max(y1 - y0, 1e-6), max(z1 - z0, 1e-6)

    def fn(co, n):
        x, y, z = co
        fx, fy, fz = (x - x0) / dx, (y - y0) / dy, (z - z0) / dz
        ax, ay, az = abs(n[0]), abs(n[1]), abs(n[2])
        if ax >= ay and ax >= az:
            u, v = fy, fz
        elif ay >= ax and ay >= az:
            u, v = fx, fz
        else:
            u, v = fx, fy
        # clean region v in [0.50, 0.56]: no mask marks
        return (0.02 + 0.96 * u, 0.50 + 0.06 * v)
    return fn


# Head front-face landmark UVs (same formulas as uv_head front face)
HEAD_BOUNDS = (-0.11, 0.11, -0.80, -0.55, 0.50, 0.78)
EYE_XS = (0.075, -0.075)
EYE_Z = 0.70
NOSE_Z = 0.56


def head_front_uv(x, z):
    return (0.10 + 0.30 * (x + 0.11) / 0.22,
            0.62 + 0.30 * (z - 0.50) / 0.28)


STRIPE_CENTERS = (0.20, 0.40, 0.60, 0.80)
STRIPE_HALF = 0.03


def build_dog_textures(basecolor_path):
    """Write the 256x256 baseColor PNG and return mask RGB rows (top to bottom)."""
    orange = (196, 106, 44)
    white = (236, 236, 230)
    bc_rows = []
    mask_rows = []
    eye_uvs = [head_front_uv(x, EYE_Z) for x in EYE_XS]
    nose_uv = head_front_uv(0.0, NOSE_Z)
    for row_top in range(TEX_SIZE):
        yb = TEX_SIZE - 1 - row_top           # bottom-up pixel row
        v = (yb + 0.5) / TEX_SIZE
        bc_row = []
        m_row = []
        for px in range(TEX_SIZE):
            u = (px + 0.5) / TEX_SIZE
            belly = v < 0.15
            bc_row.append(white if belly else orange)
            r = g = b = 0
            if 0.15 <= v <= 0.52 and any(abs(u - c) <= STRIPE_HALF
                                         for c in STRIPE_CENTERS):
                r = 255
            if belly:
                g = 255
            for eu, ev in eye_uvs:
                if (u - eu) ** 2 + (v - ev) ** 2 <= (4.0 / TEX_SIZE) ** 2:
                    b = 255
            if (u - nose_uv[0]) ** 2 + (v - nose_uv[1]) ** 2 <= (4.0 / TEX_SIZE) ** 2:
                b = 170
            m_row.append((r, g, b))
        bc_rows.append(bc_row)
        mask_rows.append(m_row)
    write_png(basecolor_path, TEX_SIZE, TEX_SIZE, bc_rows)
    return mask_rows


# ---------------------------------------------------------------------------
# Dog build
# ---------------------------------------------------------------------------

def build_dog(outdir):
    reset_scene()
    tmpdir = tempfile.mkdtemp(prefix="galley_fixtures_")
    basecolor_path = os.path.join(tmpdir, "testdog_baseColor.png")
    mask_rows = build_dog_textures(basecolor_path)
    write_png(os.path.join(outdir, "testdog_mask.png"), TEX_SIZE, TEX_SIZE, mask_rows)

    # Material with the embedded baseColor texture
    img = bpy.data.images.load(basecolor_path)
    img.pack()
    mat = bpy.data.materials.new("testdog")
    if mat.node_tree is None:
        mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.85

    # --- Meshes (Blender Z up; animal faces -Y here = +Z in glTF)
    body_bounds = (-0.15, 0.15, -0.50, 0.50, 0.30, 0.60)
    body = make_box("body", body_bounds, uv_body, mat)
    head = make_box("head", HEAD_BOUNDS, uv_head, mat)
    ear_l_bounds = (0.045, 0.105, -0.73, -0.64, 0.78, 0.92)
    ear_r_bounds = (-0.105, -0.045, -0.73, -0.64, 0.78, 0.92)
    ear_l = make_box("ear.L", ear_l_bounds, plain_uv(ear_l_bounds), mat)
    ear_r = make_box("ear.R", ear_r_bounds, plain_uv(ear_r_bounds), mat)
    leg_bounds = {
        "leg.FL": (0.05, 0.14, -0.44, -0.34, 0.0, 0.32),
        "leg.FR": (-0.14, -0.05, -0.44, -0.34, 0.0, 0.32),
        "leg.BL": (0.05, 0.14, 0.34, 0.44, 0.0, 0.32),
        "leg.BR": (-0.14, -0.05, 0.34, 0.44, 0.0, 0.32),
    }
    legs = {k: make_box(k, b, plain_uv(b), mat) for k, b in leg_bounds.items()}
    tail_bounds = (-0.04, 0.04, 0.50, 0.82, 0.52, 0.62)
    tail = make_box("tail", tail_bounds, plain_uv(tail_bounds), mat)

    # Whiskers: loose edges only, hanging from the head (part name + .thread)
    whisker_verts = []
    whisker_edges = []
    for side in (1, -1):
        for i in range(3):
            root = (side * 0.09, -0.79, 0.58 + 0.03 * i)
            tip = (side * (0.24 + 0.02 * i), -0.93 - 0.02 * i, 0.60 + 0.05 * i)
            base_i = len(whisker_verts)
            whisker_verts.extend((root, tip))
            whisker_edges.append((base_i, base_i + 1))
    thread = make_mesh_object("head.thread", whisker_verts, [], whisker_edges, mat)
    thread_mesh = thread.data
    uv_layer = thread_mesh.uv_layers.new(name="UVMap")
    for i in range(len(thread_mesh.loops)):
        uv_layer.data[i].uv = (0.5, 0.52)

    # --- Armature
    arm_data = bpy.data.armatures.new("testdog_rig")
    arm_obj = link(bpy.data.objects.new("testdog", arm_data))
    bpy.context.view_layer.objects.active = arm_obj
    arm_obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")

    def add_bone(name, head_co, tail_co, parent=None):
        eb = arm_data.edit_bones.new(name)
        eb.head = head_co
        eb.tail = tail_co
        if parent is not None:
            eb.parent = arm_data.edit_bones[parent]
        return eb

    add_bone("root", (0.0, 0.0, 0.0), (0.0, 0.20, 0.0))
    add_bone("spine.1", (0.0, 0.30, 0.46), (0.0, 0.0, 0.46), "root")
    add_bone("spine.2", (0.0, 0.0, 0.46), (0.0, -0.35, 0.48), "spine.1")
    add_bone("neck", (0.0, -0.35, 0.50), (0.0, -0.57, 0.62), "spine.2")
    add_bone("head", (0.0, -0.57, 0.62), (0.0, -0.80, 0.65), "neck")
    add_bone("tail.1", (0.0, 0.50, 0.57), (0.0, 0.66, 0.60), "spine.1")
    add_bone("tail.2", (0.0, 0.66, 0.60), (0.0, 0.82, 0.62), "tail.1")
    leg_xy = {"leg.FL": (0.095, -0.39), "leg.FR": (-0.095, -0.39),
              "leg.BL": (0.095, 0.39), "leg.BR": (-0.095, 0.39)}
    for leg_name, (lx, ly) in leg_xy.items():
        parent = "spine.2" if ly < 0 else "spine.1"
        add_bone(leg_name, (lx, ly, 0.32), (lx, ly, 0.16), parent)
        add_bone(leg_name + ".2", (lx, ly, 0.16), (lx, ly, 0.0), leg_name)
    bpy.ops.object.mode_set(mode="OBJECT")

    # Root node extras: galley.parts in contract order
    arm_obj["galley"] = {"parts": list(DOG_PARTS)}

    # --- Skinning
    def skin(obj, weight_fn):
        obj.parent = arm_obj
        mod = obj.modifiers.new("Armature", "ARMATURE")
        mod.object = arm_obj
        groups = {}
        for v in obj.data.vertices:
            bone = weight_fn(v.co)
            vg = groups.get(bone)
            if vg is None:
                vg = obj.vertex_groups.new(name=bone)
                groups[bone] = vg
            vg.add([v.index], 1.0, "REPLACE")

    skin(body, lambda co: "spine.1" if co.y > 0.0 else "spine.2")
    skin(head, lambda co: "head")
    skin(ear_l, lambda co: "head")
    skin(ear_r, lambda co: "head")
    skin(thread, lambda co: "head")
    for leg_name, obj in legs.items():
        skin(obj, lambda co, ln=leg_name: ln if co.z > 0.16 else ln + ".2")
    skin(tail, lambda co: "tail.1" if co.y < 0.66 else "tail.2")

    # --- Actions / clips
    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "XYZ"
    arm_obj.animation_data_create()

    def start_action(name):
        act = bpy.data.actions.new(name)
        arm_obj.animation_data.action = act
        if hasattr(arm_obj.animation_data, "action_slot"):
            try:
                slot = act.slots.new(id_type="OBJECT", name=arm_obj.name)
            except Exception:
                slot = act.slots[0] if len(act.slots) else None
            if slot is not None:
                arm_obj.animation_data.action_slot = slot
        return act

    def key_rot(bone, frame, xyz):
        pb = arm_obj.pose.bones[bone]
        pb.rotation_euler = xyz
        pb.keyframe_insert("rotation_euler", frame=frame)

    def key_scale(bone, frame, xyz):
        pb = arm_obj.pose.bones[bone]
        pb.scale = xyz
        pb.keyframe_insert("scale", frame=frame)

    actions = []

    # idle: loop, slow breathing (60 frames)
    act = start_action("idle")
    for f, s in ((1, 1.0), (30, 1.04), (60, 1.0)):
        key_scale("spine.1", f, (1.0, s, s))
        key_scale("spine.2", f, (1.0, 1.0 + (s - 1.0) * 0.6, 1.0 + (s - 1.0) * 0.6))
        key_rot("head", f, (0.02 * (s - 1.0) / 0.04, 0.0, 0.0))
        key_rot("tail.2", f, (0.0, 0.0, 0.05 * (s - 1.0) / 0.04))
    actions.append((act, 1, 60))

    # walk: loop, diagonal leg swing (30 frames)
    act = start_action("walk")
    frames = (1, 8, 15, 22, 30)
    swing = (0.55, 0.0, -0.55, 0.0, 0.55)     # FL / BR phase
    anti = (-0.55, 0.0, 0.55, 0.0, -0.55)     # FR / BL phase
    bend_a = (0.0, 0.45, 0.0, -0.35, 0.0)
    bend_b = (0.0, -0.35, 0.0, 0.45, 0.0)
    for i, f in enumerate(frames):
        key_rot("leg.FL", f, (swing[i], 0.0, 0.0))
        key_rot("leg.FL.2", f, (bend_a[i], 0.0, 0.0))
        key_rot("leg.BR", f, (swing[i], 0.0, 0.0))
        key_rot("leg.BR.2", f, (bend_a[i], 0.0, 0.0))
        key_rot("leg.FR", f, (anti[i], 0.0, 0.0))
        key_rot("leg.FR.2", f, (bend_b[i], 0.0, 0.0))
        key_rot("leg.BL", f, (anti[i], 0.0, 0.0))
        key_rot("leg.BL.2", f, (bend_b[i], 0.0, 0.0))
        key_rot("spine.2", f, (0.0, 0.0, 0.05 * math.sin(i * math.pi / 2)))
        key_rot("tail.2", f, (0.0, 0.0, 0.20 * math.sin(i * math.pi / 2)))
    actions.append((act, 1, 30))

    # sit: non-loop, settles back onto haunches (30 frames)
    act = start_action("sit")
    for f in (1, 30):
        key_rot("spine.1", f, (0.0, 0.0, 0.0)) if f == 1 else key_rot("spine.1", f, (-0.55, 0.0, 0.0))
        key_rot("spine.2", f, (0.0, 0.0, 0.0)) if f == 1 else key_rot("spine.2", f, (0.35, 0.0, 0.0))
        key_rot("neck", f, (0.0, 0.0, 0.0)) if f == 1 else key_rot("neck", f, (0.20, 0.0, 0.0))
        for leg_name in ("leg.BL", "leg.BR"):
            key_rot(leg_name, f, (0.0, 0.0, 0.0)) if f == 1 else key_rot(leg_name, f, (0.75, 0.0, 0.0))
            key_rot(leg_name + ".2", f, (0.0, 0.0, 0.0)) if f == 1 else key_rot(leg_name + ".2", f, (-1.1, 0.0, 0.0))
        for leg_name in ("leg.FL", "leg.FR"):
            key_rot(leg_name, f, (0.0, 0.0, 0.0)) if f == 1 else key_rot(leg_name, f, (-0.35, 0.0, 0.0))
        key_rot("tail.1", f, (0.0, 0.0, 0.0)) if f == 1 else key_rot("tail.1", f, (0.30, 0.0, 0.0))
    actions.append((act, 1, 30))

    # Reset pose and stash each action on its own NLA track so the exporter
    # sees all three clips in ACTIONS mode.
    arm_obj.animation_data.action = None
    for pb in arm_obj.pose.bones:
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)
    for act, f0, f1 in actions:
        track = arm_obj.animation_data.nla_tracks.new()
        track.name = act.name
        strip = track.strips.new(act.name, f0, act)
        strip.name = act.name
        track.mute = True

    # --- Export
    glb_path = os.path.join(outdir, "testdog.glb")
    bpy.ops.export_scene.gltf(
        filepath=glb_path,
        export_format="GLB",
        use_selection=False,
        export_apply=True,
        export_yup=True,
        export_extras=True,
        export_skins=True,
        export_animations=True,
        export_animation_mode="ACTIONS",
        export_force_sampling=True,
        export_cameras=False,
        export_lights=False,
        use_mesh_edges=True,
        use_mesh_vertices=False,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
    )

    # --- Post-process: guarantee root extras and clip extras in the glTF JSON
    js, bin_chunk = read_glb(glb_path)
    scene = js["scenes"][js.get("scene", 0)]
    children = set()
    for node in js.get("nodes", []):
        children.update(node.get("children", []))
    roots = [i for i in scene["nodes"] if i not in children]
    root_idx = None
    for i in roots:
        if js["nodes"][i].get("name") == "testdog":
            root_idx = i
            break
    if root_idx is None and roots:
        root_idx = roots[0]
    assert root_idx is not None, "no root node in testdog.glb"
    js["nodes"][root_idx].setdefault("extras", {})
    js["nodes"][root_idx]["extras"]["galley"] = {"parts": list(DOG_PARTS)}

    clip_extras = {
        "idle": {"loop": True, "speed": 0.0},
        "walk": {"loop": True, "speed": 0.8},
        "sit": {"loop": False},
    }
    for anim in js.get("animations", []):
        meta = clip_extras.get(anim.get("name"))
        if meta is not None:
            anim.setdefault("extras", {})
            anim["extras"]["galley"] = meta
    write_glb(glb_path, js, bin_chunk)

    # Clean the temporary baseColor PNG (it is embedded in the .glb)
    try:
        os.remove(basecolor_path)
        os.rmdir(tmpdir)
    except OSError:
        pass
    return glb_path


# ---------------------------------------------------------------------------
# Place build
# ---------------------------------------------------------------------------

def terrain_height(x, y):
    """Gently sloped ground: about 2.3% grade, 20 m square."""
    return 0.02 * x


def build_place(outdir):
    reset_scene()
    mats = {
        "ground": make_simple_material("ground", (0.45, 0.38, 0.27)),
        "rock": make_simple_material("rock", (0.40, 0.40, 0.42)),
        "water": make_simple_material("water", (0.20, 0.42, 0.52), 0.15),
        "trunk": make_simple_material("trunk", (0.30, 0.21, 0.14)),
        "grass": make_simple_material("grass", (0.36, 0.48, 0.22)),
    }

    # terrain: 20x20 m grid, 10x10 quads, gentle slope
    n = 10
    size = 20.0
    verts = []
    faces = []
    for iy in range(n + 1):
        for ix in range(n + 1):
            x = -size / 2 + size * ix / n
            y = -size / 2 + size * iy / n
            verts.append((x, y, terrain_height(x, y)))
    def vid(ix, iy):
        return iy * (n + 1) + ix
    for iy in range(n):
        for ix in range(n):
            faces.append((vid(ix, iy), vid(ix + 1, iy),
                          vid(ix + 1, iy + 1), vid(ix, iy + 1)))
    terrain = make_mesh_object("terrain", verts, faces, [], mats["ground"])

    def box(name, cx, cy, sx, sy, sz, material, rot_z=0.0):
        mesh = bpy.data.meshes.new(name)
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        mat = (Matrix.Translation((cx, cy, terrain_height(cx, cy) + sz * 0.5)) @
               Matrix.Rotation(rot_z, 4, "Z") @
               Matrix.Diagonal((sx, sy, sz, 1.0)))
        bmesh.ops.transform(bm, matrix=mat, verts=bm.verts)
        bm.normal_update()
        bm.to_mesh(mesh)
        bm.free()
        mesh.validate()
        mesh.update()
        obj = link(bpy.data.objects.new(name, mesh))
        mesh.materials.append(material)
        return obj

    box("rock.1", -3.0, 2.0, 1.2, 0.9, 0.8, mats["rock"], 0.4)
    box("rock.2", 4.0, -3.0, 0.8, 0.7, 0.5, mats["rock"], -0.7)

    # trunk.1: cylinder (12 sides), 4 m tall, standing on the terrain
    trunk_x, trunk_y = 2.5, 1.5
    mesh = bpy.data.meshes.new("trunk.1")
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=12,
                          radius1=0.18, radius2=0.14, depth=4.0)

    mat = Matrix.Translation((trunk_x, trunk_y, terrain_height(trunk_x, trunk_y) + 2.0))
    bmesh.ops.transform(bm, matrix=mat, verts=bm.verts)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    mesh.validate()
    mesh.update()
    trunk = link(bpy.data.objects.new("trunk.1", mesh))
    mesh.materials.append(mats["trunk"])

    # water.1: flat disc (cylinder with tiny height), radius 2.2 m
    water_x, water_y = -5.5, 0.0
    water_z = terrain_height(water_x, water_y) + 0.06
    mesh = bpy.data.meshes.new("water.1")
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=24,
                          radius1=2.2, radius2=2.2, depth=0.01)
    mat = Matrix.Translation((water_x, water_y, water_z))
    bmesh.ops.transform(bm, matrix=mat, verts=bm.verts)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    mesh.validate()
    mesh.update()
    water = link(bpy.data.objects.new("water.1", mesh))
    mesh.materials.append(mats["water"])

    # grass.1: loose edges (grass blades), exported as glTF LINES
    gverts = []
    gedges = []
    blades = [(-0.4, 0.2, 0.42), (-0.1, 0.5, 0.36), (0.3, -0.2, 0.48),
              (0.6, 0.4, 0.30), (-0.6, -0.4, 0.34), (0.1, 0.9, 0.40)]
    for bx, by, bh in blades:
        gx = 0.5 + bx
        gy = -1.5 + by
        base_z = terrain_height(gx, gy)
        a = len(gverts)
        gverts.append((gx, gy, base_z))
        gverts.append((gx + 0.04, gy + 0.02, base_z + bh * 0.55))
        gverts.append((gx + 0.11, gy + 0.05, base_z + bh))
        gedges.append((a, a + 1))
        gedges.append((a + 1, a + 2))
    grass = make_mesh_object("grass.1", gverts, [], gedges, mats["grass"])
    uv_layer = grass.data.uv_layers.new(name="UVMap")
    for i in range(len(grass.data.loops)):
        uv_layer.data[i].uv = (0.5, 0.5)

    # Empties (landmarks)
    def empty(name, loc, parent=None, scale=(1.0, 1.0, 1.0)):
        obj = link(bpy.data.objects.new(name, None))
        obj.empty_display_type = "PLAIN_AXES"
        obj.location = loc
        obj.scale = scale
        if parent is not None:
            obj.parent = parent
        return obj

    empty("lm.start.ground", (0.0, 0.0, terrain_height(0.0, 0.0)))
    # lm.water sits at the surface height; scale is half width/depth (glTF: 2 x 1 x 1.5).
    # In Blender (Z-up) the depth axis is Y, so the Blender scale is (2, 1.5, 1).
    empty("lm.water", (water_x, water_y, water_z), scale=(2.0, 1.5, 1.0))

    trunk_lm = empty("lm.trunk.1",
                     (trunk_x, trunk_y, terrain_height(trunk_x, trunk_y)))
    # Child empty named "b" is the other end of the segment (local offset in the empty)
    empty("b", (0.0, 0.0, 2.0), parent=trunk_lm)

    perch_lm = empty("lm.perch.1", (-1.0, 1.0, 1.8))
    empty("b", (1.0, 0.2, 0.3), parent=perch_lm)

    empty("lm.lookout.1", (5.0, 4.0, terrain_height(5.0, 4.0) + 3.0))

    # camera.hero: perspective, 1.2 m high, looking along glTF -Z (Blender +Y)
    cam_data = bpy.data.cameras.new("camera.hero")
    cam_data.type = "PERSP"
    cam_data.lens = 28.0
    cam = link(bpy.data.objects.new("camera.hero", cam_data))
    cam.location = (0.0, -8.0, 1.2)
    cam.rotation_euler = (math.radians(90.0), 0.0, 0.0)

    # sun: directional light for midday
    sun_data = bpy.data.lights.new("sun", "SUN")
    sun_data.energy = 3.0
    sun = link(bpy.data.objects.new("sun", sun_data))
    sun.location = (0.0, 0.0, 10.0)
    sun.rotation_euler = (math.radians(50.0), 0.0, math.radians(30.0))

    # --- Export
    glb_path = os.path.join(outdir, "testplace.glb")
    bpy.ops.export_scene.gltf(
        filepath=glb_path,
        export_format="GLB",
        use_selection=False,
        export_apply=True,
        export_yup=True,
        export_extras=True,
        export_skins=False,
        export_animations=False,
        export_cameras=True,
        export_lights=True,
        use_mesh_edges=True,
        use_mesh_vertices=False,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
    )

    # --- Post-process: Blender forces unique object names, so the two child
    # empties exported as "b" and "b.001". The contract names both children "b".
    js, bin_chunk = read_glb(glb_path)
    for node in js.get("nodes", []):
        name = node.get("name", "")
        if name.startswith("b.") and name[2:].isdigit():
            node["name"] = "b"
    write_glb(glb_path, js, bin_chunk)
    return glb_path


# ---------------------------------------------------------------------------
# Readback verification (prints a summary of the glTF JSON)
# ---------------------------------------------------------------------------

def primitive_mode_name(mode):
    return {0: "POINTS", 1: "LINES", 2: "LINE_LOOP", 3: "LINE_STRIP",
            4: "TRIANGLES", 5: "TRIANGLE_STRIP", 6: "TRIANGLE_FAN"}.get(mode, str(mode))


def read_accessor(js, bin_chunk, index):
    acc = js["accessors"][index]
    bv = js["bufferViews"][acc["bufferView"]]
    ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    fmt = {5126: "f", 5123: "H", 5125: "I", 5121: "B"}[acc["componentType"]]
    size = struct.calcsize(fmt)
    stride = bv.get("byteStride", ncomp * size)
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    out = []
    for k in range(acc["count"]):
        out.append(struct.unpack_from("<" + fmt * ncomp,
                                      bin_chunk, base + k * stride))
    return out


def count_triangles(js, mesh):
    tris = 0
    for prim in mesh.get("primitives", []):
        if prim.get("mode", 4) == 4:
            if "indices" in prim:
                tris += js["accessors"][prim["indices"]]["count"] // 3
            else:
                tris += js["accessors"][prim["attributes"]["POSITION"]]["count"] // 3
    return tris


def verify_dog(path, outdir):
    size = os.path.getsize(path)
    js, bin_chunk = read_glb(path)
    ok = True

    def check(cond, msg):
        nonlocal ok
        if not cond:
            ok = False
            print("FAIL:", msg)
        else:
            print("ok:", msg)

    nodes = js.get("nodes", [])
    names = [n.get("name", "") for n in nodes]
    scene = js["scenes"][js.get("scene", 0)]
    children = set()
    for n in nodes:
        children.update(n.get("children", []))
    roots = [i for i in scene["nodes"] if i not in children]
    root_extras = [nodes[i].get("extras") for i in roots]

    print("testdog.glb: %d bytes, %d nodes, %d meshes, %d materials" %
          (size, len(nodes), len(js.get("meshes", [])), len(js.get("materials", []))))
    print("  nodes:", names)
    print("  root extras:", root_extras)

    check(size < 300 * 1024, "file under 300 KB (%d bytes)" % size)
    check(any((e or {}).get("galley", {}).get("parts") == DOG_PARTS
              for e in root_extras),
          "root node extras galley.parts in contract order")

    for part in DOG_PARTS + ["head.thread"]:
        check(part in names, "node %s present" % part)

    # Meshes and primitive modes
    mode_summary = []
    total_tris = 0
    mesh_by_node = {}
    for i, n in enumerate(nodes):
        if "mesh" in n:
            mesh = js["meshes"][n["mesh"]]
            tris = count_triangles(js, mesh)
            total_tris += tris
            modes = [primitive_mode_name(p.get("mode", 4))
                     for p in mesh["primitives"]]
            mesh_by_node[n.get("name", "")] = modes
            mode_summary.append("%s:%s(%d tris)" %
                                (n.get("name", ""), "/".join(modes), tris))
    print("  primitives:", ", ".join(mode_summary))
    check(total_tris < 3000, "total triangles under 3000 (%d)" % total_tris)
    check(mesh_by_node.get("head.thread") == ["LINES"],
          "head.thread exported as LINES (glTF mode 1)")
    for part in DOG_PARTS:
        check(mesh_by_node.get(part) == ["TRIANGLES"],
              "%s exported as TRIANGLES" % part)

    # Animations
    anims = js.get("animations", [])
    anim_names = [a.get("name", "") for a in anims]
    print("  animations:", [(a.get("name"), a.get("extras")) for a in anims])
    for clip in ("idle", "walk", "sit"):
        check(clip in anim_names, "animation %s present" % clip)
    by_name = {a.get("name"): a for a in anims}
    idle_extras = (by_name.get("idle", {}).get("extras") or {}).get("galley", {})
    walk_extras = (by_name.get("walk", {}).get("extras") or {}).get("galley", {})
    sit_extras = (by_name.get("sit", {}).get("extras") or {}).get("galley", {})
    check(idle_extras.get("loop") is True, "idle loop=true")
    check(walk_extras.get("loop") is True and abs(walk_extras.get("speed", 0) - 0.8) < 1e-6,
          "walk loop=true, speed=0.8")
    check(sit_extras.get("loop") is False, "sit loop=false (non-loop)")

    # Skin / joints
    skins = js.get("skins", [])
    check(len(skins) >= 1, "skins present (%d)" % len(skins))
    joint_names = set()
    max_joints = 0
    for s in skins:
        jn = [names[j] for j in s.get("joints", [])]
        joint_names.update(jn)
        max_joints = max(max_joints, len(jn))
        check(len(jn) <= 80, "skin has %d joints (<= 80)" % len(jn))
    for bone in ("root", "spine.1", "spine.2", "neck", "head", "tail.1", "tail.2",
                 "leg.FL", "leg.FR", "leg.BL", "leg.BR"):
        check(bone in joint_names, "joint %s present" % bone)
    leg_two_bones = all((ln + ".2") in joint_names for ln in
                        ("leg.FL", "leg.FR", "leg.BL", "leg.BR"))
    check(leg_two_bones, "each leg has two bones")

    # Clips stay in place: the root joint does not move in any clip
    root_bone_nodes = [i for i, n in enumerate(nodes)
                       if n.get("name") == "root" and "mesh" not in n]
    if root_bone_nodes:
        rb = root_bone_nodes[0]
        moving = []
        for anim in anims:
            for ch in anim.get("channels", []):
                if ch["target"].get("node") == rb:
                    out = read_accessor(js, bin_chunk,
                                        anim["samplers"][ch["sampler"]]["output"])
                    span = max(max(abs(a - b) for a, b in zip(v, out[0]))
                               for v in out)
                    if span > 1e-5:
                        moving.append((anim.get("name"), ch["target"]["path"], span))
        check(not moving, "root joint stays still in every clip (%s)" % moving)
        check(any(ch["target"].get("node") == rb
                  for a in anims for ch in a.get("channels", [])),
              "root joint is animated (constant) in the clips")

    # Scale, orientation and origin from the mesh bounds in glTF space (Y up)
    body_mesh = js["meshes"][[n for n in nodes if n.get("name") == "body"][0]["mesh"]]
    body_pos = body_mesh["primitives"][0]["attributes"]["POSITION"]
    bmin, bmax = js["accessors"][body_pos]["min"], js["accessors"][body_pos]["max"]
    head_mesh_idx = [n for n in nodes if n.get("name") == "head" and "mesh" in n][0]["mesh"]
    hmin, hmax = (js["accessors"][js["meshes"][head_mesh_idx]["primitives"][0]
                                  ["attributes"]["POSITION"]][k] for k in ("min", "max"))
    print("  body bounds glTF: min=%s max=%s" % (bmin, bmax))
    print("  head bounds glTF: min=%s max=%s" % (hmin, hmax))
    check(abs((bmax[2] - bmin[2]) - 1.0) < 1e-4,
          "body length 1.0 m along glTF Z (%.3f)" % (bmax[2] - bmin[2]))
    check(hmax[2] > bmax[2], "head sits at +Z (animal faces +Z)")
    min_y = min(js["accessors"][js["meshes"][n["mesh"]]["primitives"][0]
                                ["attributes"]["POSITION"]]["min"][1]
                for n in nodes if "mesh" in n and n.get("name") in DOG_PARTS)
    check(abs(min_y) < 1e-4, "origin on the ground (lowest mesh y = %.4f)" % min_y)

    # Skinned meshes reference a skin
    skinned = sorted(n.get("name") for n in nodes if "skin" in n)
    print("  skinned nodes:", skinned)
    for part in DOG_PARTS:
        check(part in skinned, "%s skinned to armature" % part)

    # Textures: embedded baseColor 256x256, mask PNG on disk
    images = js.get("images", [])
    print("  images:", [(im.get("name"), im.get("mimeType")) for im in images])
    check(len(images) >= 1, "baseColor image embedded")
    tex_ok = False
    for im in images:
        if "bufferView" in im:
            bv = js["bufferViews"][im["bufferView"]]
            blob = bin_chunk[bv.get("byteOffset", 0):
                             bv.get("byteOffset", 0) + bv["byteLength"]]
            if blob[:8] == b"\x89PNG\r\n\x1a\n":
                w, h = struct.unpack(">II", blob[16:24])
                print("  embedded image %s: %dx%d PNG (%d bytes)" %
                      (im.get("name", ""), w, h, len(blob)))
                if w == 256 and h == 256:
                    tex_ok = True
    check(tex_ok, "embedded baseColor is 256x256 PNG")

    mask_path = os.path.join(outdir, "testdog_mask.png")
    mw, mh, rows = read_png_rgb(mask_path)
    check(mw == 256 and mh == 256, "testdog_mask.png is 256x256")
    # Sample mask at known UV spots
    def mask_at(u, v):
        x = max(0, min(TEX_SIZE - 1, int(u * TEX_SIZE)))
        yb = max(0, min(TEX_SIZE - 1, int(v * TEX_SIZE)))
        return rows[TEX_SIZE - 1 - yb][x]

    stripe_px = [mask_at(c, 0.35) for c in STRIPE_CENTERS]
    between_px = mask_at(0.30, 0.35)
    belly_px = mask_at(0.30, 0.05)
    eye_px = [mask_at(u, v) for (u, v) in [head_front_uv(x, EYE_Z) for x in EYE_XS]]
    nose_px = mask_at(*head_front_uv(0.0, NOSE_Z))
    print("  mask samples: stripes R=%s, between=%s, belly=%s, eyes=%s, nose=%s" %
          ([p[0] for p in stripe_px], between_px, belly_px,
           [p[2] for p in eye_px], nose_px[2]))
    check(all(p[0] >= 128 for p in stripe_px), "4 red stripes present")
    check(between_px[0] == 0, "no red between stripes")
    check(belly_px[1] >= 128, "green belly present")
    check(all(p[2] == 255 for p in eye_px), "blue 255 at eyes")
    check(nose_px[2] == 170, "blue 170 at nose")
    return ok


def verify_place(path):
    size = os.path.getsize(path)
    js, _ = read_glb(path)
    ok = True

    def check(cond, msg):
        nonlocal ok
        if not cond:
            ok = False
            print("FAIL:", msg)
        else:
            print("ok:", msg)

    nodes = js.get("nodes", [])
    names = [n.get("name", "") for n in nodes]
    print("testplace.glb: %d bytes, %d nodes, %d meshes, %d scenes" %
          (size, len(nodes), len(js.get("meshes", [])), len(js.get("scenes", []))))
    print("  nodes:", names)
    check(size < 300 * 1024, "file under 300 KB (%d bytes)" % size)

    mode_summary = []
    total_tris = 0
    mesh_by_node = {}
    for n in nodes:
        if "mesh" in n:
            mesh = js["meshes"][n["mesh"]]
            tris = count_triangles(js, mesh)
            total_tris += tris
            modes = [primitive_mode_name(p.get("mode", 4))
                     for p in mesh["primitives"]]
            mesh_by_node[n.get("name", "")] = modes
            mode_summary.append("%s:%s(%d tris)" %
                                (n.get("name", ""), "/".join(modes), tris))
    print("  primitives:", ", ".join(mode_summary))
    check(total_tris < 60000, "total triangles under 60000 (%d)" % total_tris)
    for name in ("terrain", "rock.1", "rock.2", "trunk.1", "water.1"):
        check(mesh_by_node.get(name) == ["TRIANGLES"],
              "%s exported as TRIANGLES" % name)
    check(mesh_by_node.get("grass.1") == ["LINES"],
          "grass.1 exported as LINES")
    for name in ("lm.start.ground", "lm.water", "lm.trunk.1", "lm.perch.1",
                 "lm.lookout.1"):
        check(name in names, "empty %s present" % name)

    # Child empties named "b" under lm.trunk.1 and lm.perch.1
    by_name = {}
    for i, n in enumerate(nodes):
        by_name.setdefault(n.get("name", ""), []).append(i)
    check(len(by_name.get("b", [])) == 2, 'two child nodes named "b"')
    for lm in ("lm.trunk.1", "lm.perch.1"):
        idx = by_name.get(lm, [None])[0]
        if idx is not None:
            kids = [nodes[c].get("name") for c in nodes[idx].get("children", [])]
            check("b" in kids, "%s has child b" % lm)

    # lm.water scale 2 x 1 x 1.5 in glTF space
    wi = by_name.get("lm.water", [None])[0]
    if wi is not None:
        scale = nodes[wi].get("scale", [1, 1, 1])
        print("  lm.water scale:", scale, "translation:", nodes[wi].get("translation"))
        check(all(abs(a - b) < 1e-4 for a, b in zip(scale, (2.0, 1.0, 1.5))),
              "lm.water scale is 2 x 1 x 1.5")

    # Camera
    cams = js.get("cameras", [])
    ci = by_name.get("camera.hero", [None])[0]
    if ci is not None and cams:
        cam_node = nodes[ci]
        cam = cams[cam_node["camera"]]
        print("  camera.hero: type=%s yfov=%.4f rad, translation=%s, rotation=%s" %
              (cam.get("type"), cam.get("perspective", {}).get("yfov", 0.0),
               cam_node.get("translation"), cam_node.get("rotation")))
        check(cam.get("type") == "perspective", "camera.hero is perspective")
        tr = cam_node.get("translation", [0, 0, 0])
        check(abs(tr[1] - 1.2) < 1e-4, "camera.hero at 1.2 m height (glTF y)")
    else:
        check(False, "camera.hero present")
    # Camera forward direction check (node matrix/rotation): compute look dir
    if ci is not None:

        rot = nodes[ci].get("rotation", [0, 0, 0, 1])
        q = Quaternion((rot[3], rot[0], rot[1], rot[2]))
        fwd = q @ Vector((0.0, 0.0, -1.0))
        print("  camera.hero forward:", tuple(round(v, 3) for v in fwd))
        check(abs(fwd.z + 1.0) < 0.05 and abs(fwd.x) < 0.05,
              "camera.hero looks along -Z")

    # Sun directional light
    lights = js.get("extensions", {}).get("KHR_lights_punctual", {}).get("lights", [])
    si = by_name.get("sun", [None])[0]
    if lights and si is not None:
        light = lights[nodes[si]["extensions"]["KHR_lights_punctual"]["light"]]
        print("  sun light:", light.get("type"), "rotation:", nodes[si].get("rotation"))
        check(light.get("type") == "directional", "sun is a directional light")
    else:
        check(False, "sun directional light present")
    return ok


def main():
    argv = sys.argv
    args = argv[argv.index("--") + 1:] if "--" in argv else []
    outdir = os.path.abspath(args[0]) if args else os.path.abspath("Tests/Fixtures")
    os.makedirs(outdir, exist_ok=True)

    dog_path = build_dog(outdir)
    place_path = build_place(outdir)

    print("\n=== glTF readback verification ===")
    ok = verify_dog(dog_path, outdir)
    ok = verify_place(place_path) and ok
    print("=== verification %s ===" % ("PASSED" if ok else "FAILED"))
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
