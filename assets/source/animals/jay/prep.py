"""Step 1 of the jay: import hendrikReyneke's "Blue- Jay" (CC-BY 4.0), weld, tag every face with what it is (from its
texture island), turn the head (which looks 20-odd degrees to the bird's right in the source) to face straight ahead.
Writes work/prep.blend with the object `jay_src` and a face attribute `src` (see LABELS). Units are metres, the bird
faces -Y (glTF +Z), its left is +X. Scaling to size happens in build_shape.py, after the head is enlarged.
"""
import bpy, bmesh, math, os
import numpy as np
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "source_hendrikReyneke/scene.gltf")
WORK = os.path.join(HERE, "work")
os.makedirs(WORK, exist_ok=True)
LABELS = ["belly", "back", "head", "mouth", "wing", "tail", "leg", "foot"]

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
mw = ob.matrix_world.copy()
for o in list(bpy.data.objects):
    if o is not ob:
        bpy.data.objects.remove(o)
ob.parent = None
ob.data.transform(mw)
ob.matrix_world = Matrix()
ob.name = ob.data.name = "jay_src"
me = ob.data

# ---- texture islands -> labels (before welding: an island is faces joined by edges whose UVs match)
bm = bmesh.new(); bm.from_mesh(me)
uvl = bm.loops.layers.uv[0]
lab = bm.faces.layers.int.new("src")
bm.faces.ensure_lookup_table()
par = list(range(len(bm.faces)))


def find(a):
    while par[a] != a:
        par[a] = par[par[a]]; a = par[a]
    return a


for e in bm.edges:
    lf = e.link_faces
    if len(lf) != 2:
        continue
    uv = [{l.vert.index: tuple(round(x, 5) for x in l[uvl].uv) for l in f.loops} for f in lf]
    if all(uv[0][v.index] == uv[1][v.index] for v in e.verts):
        par[find(lf[0].index)] = find(lf[1].index)
isl = {}
for f in bm.faces:
    isl.setdefault(find(f.index), []).append(f)
for k, fs in isl.items():
    p = np.array([v.co[:] for f in fs for v in f.verts])
    lo, hi = p.min(0), p.max(0)
    if hi[2] < 0.012:
        name = "foot"
    elif hi[2] < 0.07 and lo[2] < 0.012:
        name = "leg"
    elif lo[1] > 0.05 and hi[2] < 0.065:
        name = "tail"
    elif hi[1] < -0.05:
        name = "mouth"
    elif lo[1] < -0.09 and lo[2] > 0.11:
        name = "head"
    elif hi[1] > 0.11 and hi[2] < 0.125 and lo[1] > -0.03:
        name = "wing"
    elif hi[2] > 0.17:
        name = "back"
    else:
        name = "belly"
    for f in fs:
        f[lab] = LABELS.index(name)
    print("ISLAND", name, len(fs), lo.round(3), hi.round(3))
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)

# ---- turn the head straight: the bill tip is the head point farthest out from the neck
piv = Vector((0.0, -0.035, 0.13))                # the neck: turn about a vertical axis through it
head = [v.co.copy() for f in bm.faces if f[lab] in (LABELS.index("head"), LABELS.index("mouth")) for v in f.verts]
tip = max(head, key=lambda p: (p - piv).xy.length)
yaw = math.atan2(tip.x - piv.x, -(tip.y - piv.y))   # bill tip toward +x is positive
print("HEAD bill tip", tuple(round(x, 4) for x in tip), "yaw deg", round(math.degrees(yaw), 2))
for v in bm.verts:
    p = v.co
    # head and upper neck turn fully; the turn fades out down the neck and into the shoulders
    w = np.clip((p.z - 0.105) / 0.035, 0, 1) * np.clip((-0.005 - p.y) / 0.03, 0, 1)
    w = w * w * (3 - 2 * w)
    if w <= 0:
        continue
    R = Matrix.Rotation(-yaw * w, 3, 'Z')
    v.co = piv + R @ (p - piv)
# fine-tune: the yaw and sideways shift that make the head most nearly its own mirror image
from mathutils import kdtree
hv = [v for f in bm.faces if f[lab] == LABELS.index("head") for v in f.verts if v.co.z > 0.14 and v.co.y < -0.04]
hv = list({v.index: v for v in hv}.values())
H0 = np.array([v.co[:] for v in hv])


def turned(P, a, sx):
    c, s_ = math.cos(a), math.sin(a)
    Q = P - np.array(piv)
    Q = np.stack([c * Q[:, 0] - s_ * Q[:, 1], s_ * Q[:, 0] + c * Q[:, 1], Q[:, 2]], 1) + np.array(piv)
    Q[:, 0] += sx
    return Q


def asym(a, sx):
    Q = turned(H0, a, sx)
    kd = kdtree.KDTree(len(Q))
    for i, q in enumerate(Q):
        kd.insert(q, i)
    kd.balance()
    return float(np.mean([kd.find((-q[0], q[1], q[2]))[2] for q in Q]))


best = None
for da in np.radians(np.arange(-10, 10.01, 1.0)):
    for sx in np.arange(-0.015, 0.0151, 0.001):
        e = asym(da, sx)
        if best is None or e < best[0]:
            best = (e, da, sx)
for da in best[1] + np.radians(np.arange(-1, 1.01, 0.2)):
    for sx in best[2] + np.arange(-0.001, 0.00101, 0.0002):
        e = asym(da, sx)
        if e < best[0]:
            best = (e, da, sx)
print("HEAD mirror fit: extra yaw deg", round(math.degrees(best[1]), 2), "shift", round(best[2], 4), "mean asym m", round(best[0], 5))
for v in bm.verts:
    w = np.clip((v.co.z - 0.105) / 0.035, 0, 1) * np.clip((-0.005 - v.co.y) / 0.03, 0, 1)
    w = w * w * (3 - 2 * w)
    if w <= 0:
        continue
    v.co = piv + Matrix.Rotation(best[1] * w, 3, 'Z') @ (v.co - piv)
    v.co.x += best[2] * w
bm.to_mesh(me); bm.free()
me.update()
co = np.array([v.co[:] for v in me.vertices])
print("PREP bbox", co.min(0).round(4), co.max(0).round(4), "verts", len(co), "tris", len(me.polygons))
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "prep.blend"))
