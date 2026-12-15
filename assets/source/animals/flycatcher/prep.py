"""Step 1 of the flycatcher: import Simon Ustal's "Titmouse - Animals" (CC-BY 4.0), weld, turn to face -Y (glTF +Z),
make it a paradise flycatcher's shape (bigger head, slimmer body), scale to a 0.20 m body (bill tip to tail base),
origin on the perch line (toe soles) under the middle of the body. Writes work/prep.blend with two objects:
fc_body (body, head, bill, legs, tail) and fc_wings (both folded wings)."""
import bpy, bmesh, math, os
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "source_simonustal/scene.gltf")
os.makedirs(os.path.join(HERE, "work"), exist_ok=True)
BODY_LEN = 0.20
SLIM = 0.86          # width of the body and wings, against the great tit's
HEAD_GROW = 1.20     # caricature: the head (and bill) bigger about its middle
BELLY_MID, LEG_TOP, BELLY_K = 0.088, 0.045, 0.80   # metres: below the body's middle line the belly is pressed up
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
meshes = [o for o in bpy.data.objects if o.type == 'MESH']
body = next(o for o in meshes if "Material.001" in o.name)
wings = next(o for o in meshes if "Material.002" in o.name)
for o in (body, wings):
    o.data.transform(o.matrix_world)
for o in list(bpy.data.objects):
    if o not in (body, wings):
        bpy.data.objects.remove(o)
for o, n in ((body, "fc_body"), (wings, "fc_wings")):
    o.parent = None; o.matrix_world = Matrix(); o.name = o.data.name = n


def verts(o):
    co = np.zeros(len(o.data.vertices) * 3); o.data.vertices.foreach_get("co", co); return co.reshape(-1, 3)


def setv(o, co):
    o.data.vertices.foreach_set("co", co.astype(np.float32).ravel()); o.data.update()


for o in (body, wings):
    bm = bmesh.new(); bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    # the source faces -X; turn it to face -Y
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.radians(90), 3, 'Z'))
    bm.to_mesh(o.data); bm.free()
B, Wg = verts(body), verts(wings)
# head: the bill tip is the front-most point; the skull's middle sits behind it, above the eye line
bill = B[B[:, 1].argmin()]
# head middle in source units: read off the side view (the skull is about 52 units long behind the bill base)
hc = np.array([0.0, bill[1] + 52.0, bill[2] + 4.0])
r0, r1 = 26.0, 46.0


def grow(co):
    d = np.linalg.norm((co - hc) * np.array((1, 1, 1)), axis=1)
    w = np.clip((r1 - d) / (r1 - r0), 0, 1); w = w * w * (3 - 2 * w)
    s = 1 + (HEAD_GROW - 1) * w
    return hc + (co - hc) * s[:, None]


B = grow(B); Wg = grow(Wg)
nose = B[:, 1].min()
zmin = B[:, 2].min()
H = B[:, 2].max() - zmin
# tail base: the farthest-back slice still taller than a third of the bird (the tail is a thin flat blade)
ys = np.linspace(nose, B[:, 1].max(), 400); base = nose
for y in ys:
    s = B[np.abs(B[:, 1] - y) < 1.0]
    if len(s) and s[:, 2].max() - s[:, 2].min() > H * 0.30:
        base = y
L = base - nose
k = BODY_LEN / L
mid = (nose + base) / 2
xc = (B[:, 0].max() + B[:, 0].min()) / 2


def place(co):
    return np.stack([(co[:, 0] - xc) * k * SLIM, (co[:, 1] - mid) * k, (co[:, 2] - zmin) * k], 1)


def slim_belly(co):
    """Lift the great tit's deep belly towards the body's middle line; the legs stretch to keep their feet."""
    z = co[:, 2].copy()
    lo = BELLY_MID - (BELLY_MID - LEG_TOP) * BELLY_K
    out = np.where(z >= BELLY_MID, z, np.where(z >= LEG_TOP, BELLY_MID - (BELLY_MID - z) * BELLY_K, z * lo / LEG_TOP))
    co = co.copy(); co[:, 2] = out
    return co


setv(body, slim_belly(place(B))); setv(wings, slim_belly(place(Wg)))
co = verts(body)
print("PREP scale", round(k, 6), "body", round(L * k, 4), "tail base y", round((base - mid) * k, 4),
      "bbox", co.min(0).round(4), co.max(0).round(4), "tris body", sum(len(p.vertices) - 2 for p in body.data.polygons),
      "wings", sum(len(p.vertices) - 2 for p in wings.data.polygons))
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "work/prep.blend"))
