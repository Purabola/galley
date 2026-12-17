"""Build the Jungle place layout (Galley V2) procedurally and export it.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python build.py

Writes assets/source/places/jungle/jungle.blend and assets/export/places/jungle.glb (see docs/ASSETS.md, Places).

A dry stream bed in Central Indian sal and bamboo forest in the hot season. The eye stands low on the sand and looks
across the last shallow pool to a bank of pale sand and broken rock, straight sal trunks and a clump of bamboo
arching over the bed in thin strokes.

All positions below are written in ENGINE coordinates (x right, y up, z toward the camera), as in
Sources/AsciiCore/Wild/Places/Jungle.swift. `B()` turns them into Blender coordinates (Z up, -Y forward):
engine (x, y, z) = Blender (x, -z, y). The glTF export with +Y up turns them back.
"""
import bpy, bmesh, math, os, sys, random
from mathutils import Vector, Matrix, noise

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool  # noqa: E402

OUT = os.path.join(ROOT, "assets/export/places/jungle.glb")
BLEND = os.path.join(HERE, "jungle.blend")
rng = random.Random(20261215)


def B(x, y, z):
    return Vector((x, -z, y))


def smooth(a, b, x):
    t = max(0.0, min(1.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


def nz(x, z, s=0):
    """Perlin noise, about -1..1, seeded by s."""
    return noise.noise(Vector((x + 31.7 * s, z - 17.3 * s, 0.41 + 5.3 * s)))


# ---------------------------------------------------------------- the eye and the frame
EYE_Z = 7.4           # the eye stands on the bed, 7.4 m in front of the origin
EYE_H = 0.95          # eye height over the sand under it
MID_Z = -0.5          # the tiger's path on the far side of the pool
ASPECT = 16 / 10
HORIZON = 0.42        # horizon this far down from the top of the frame
# a 1.9 m tiger at the midground is 40% of the frame width
TAN_X = 1.9 / 0.40 / 2 / (EYE_Z - MID_Z)
TAN_Y = TAN_X / ASPECT
FOVY = 2 * math.atan(TAN_Y)
PITCH = math.atan((1 - 2 * HORIZON) * TAN_Y)   # tilt down so the horizon sits 42% down

# ---------------------------------------------------------------- the ground
# the pool fills the bottom of the frame, full width, so the animals on the far shore have room for their reflection
POOL = (0.0, 1.95)       # centre of the pool scoop (x, z)
POOL_R = (3.7, 1.97)    # scoop radii; the waterline lies at about 1.03 of these (far edge near z = 0)
WATER_Y = -0.1


def bank_line(x):
    """Where the far bank starts to rise, at x."""
    return -2.15 + 0.45 * math.sin(x * 0.42 + 1.1) + 0.2 * math.sin(x * 1.3)


def pool_e(x, z):
    ex = (x - POOL[0]) / POOL_R[0]
    ez = (z - POOL[1]) / POOL_R[1]
    a = math.atan2(ez, ex)
    return math.hypot(ex, ez) * (1 + 0.07 * math.sin(3 * a + 0.7) + 0.04 * math.sin(5 * a + 2.1))


def height(x, z):
    # the bed: nearly level sand, a faint lean and a few low swells
    h = 0.05 * nz(x * 0.5, z * 0.5) + 0.015 * nz(x * 1.7, z * 1.7, 1) + 0.002 * x
    # the far bank, a cut of sand and rock, and the forest floor behind it
    b = bank_line(x)
    h += smooth(b, b - 1.0, z) * (0.62 + 0.12 * nz(x * 0.6, z * 0.6, 2))
    h += max(0.0, min(b - 1.0 - z, 30.0)) * 0.02 + 0.3 * nz(x * 0.15, z * 0.15, 3) * smooth(b - 2, b - 7, z)
    # the near edge of the bed rises a little behind the eye
    h += 0.15 * smooth(8.0, 9.5, z)
    # the pool: a scoop in the bed, with a short steep rim so the path behind it (z -0.5) keeps its height
    h -= 0.36 * smooth(1.15, 0.85, pool_e(x, z))
    return h


def g(x, z):
    return height(x, z)


def wet(x, z):
    return g(x, z) < WATER_Y


# the eye, and where an engine point lands in the frame (fractions across and down) and back
EYE = Vector((0.0, g(0.0, EYE_Z) + EYE_H, EYE_Z))
FWD = Vector((0.0, -math.sin(PITCH), -math.cos(PITCH)))
UP = Vector((0.0, math.cos(PITCH), -math.sin(PITCH)))


def on_screen(p):
    rel = Vector(p) - EYE
    zc = rel.dot(FWD)
    return 0.5 + 0.5 * rel.x / (zc * TAN_X), 0.5 - 0.5 * rel.dot(UP) / (zc * TAN_Y)


def at_screen(u, v, z):
    """The engine point at depth z that lands u across and v down the frame."""
    d = FWD + Vector((1, 0, 0)) * ((2 * u - 1) * TAN_X) + UP * ((1 - 2 * v) * TAN_Y)
    return EYE + d * ((z - EYE.z) / d.z)


# ---------------------------------------------------------------- scene setup
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.unit_settings.system = 'METRIC'
sc.unit_settings.scale_length = 1.0
layout = bpy.data.collections.new("layout")
sc.collection.children.link(layout)


def srgb(hexs):
    h = hexs.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in c] + [1.0]


MATS = {}


def mat(name, hexs, rough=1.0):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = srgb(hexs)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = 0.0
    m.diffuse_color = srgb(hexs)
    MATS[name] = m
    return m


M_SAND = mat("sand", "#C2AE88")
M_ROCK = mat("rock", "#9A8E78")
M_SAL = mat("sal", "#A08A74")
M_BAMBOO = mat("bamboo", "#B4A260")
M_BLEAF = mat("bamboo_leaf", "#9C9258")
M_SLEAF = mat("sal_leaf", "#6E6A46")
M_GRASS = mat("grass", "#A89868")
M_WATER = mat("water", "#6A7C78", rough=0.3)


def put(name, bm, material, smooth_faces=False, outward=True):
    if outward and bm.faces:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])   # solids face out (the engine may cull back faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = smooth_faces
    me.materials.append(material)
    ob = bpy.data.objects.new(name, me)
    layout.objects.link(ob)
    return ob


def lines(name, polylines, material):
    """A loose-edge mesh: each polyline is a list of engine points."""
    bm = bmesh.new()
    for pl in polylines:
        vs = [bm.verts.new(B(*p)) for p in pl]
        for a, b in zip(vs, vs[1:]):
            bm.edges.new((a, b))
    return put(name, bm, material)


# ---------------------------------------------------------------- terrain
def axis(a, b, step):
    n = max(1, int(round(abs(b - a) / step)))
    return [a + (b - a) * i / n for i in range(n + 1)]


XS = axis(-12.0, 12.0, 0.3)
ZS = axis(9.5, -4.5, 0.25) + axis(-4.5, -12.0, 0.5)[1:] + axis(-12.0, -30.0, 1.0)[1:]
bm = bmesh.new()
grid = [[bm.verts.new(B(x, g(x, z), z)) for x in XS] for z in ZS]
for j in range(len(ZS) - 1):
    for i in range(len(XS) - 1):
        bm.faces.new((grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i]))
put("terrain", bm, M_SAND, smooth_faces=True, outward=False)

# ---------------------------------------------------------------- the pool
# the waterline: walk out from the centre until the ground comes up through the water
def waterline(ang):
    dx, dz = math.cos(ang) * POOL_R[0], math.sin(ang) * POOL_R[1]
    t = 0.2
    while t < 2.0 and g(POOL[0] + dx * t, POOL[1] + dz * t) < WATER_Y:
        t += 0.005
    return t


N_W = 64
wl =[waterline(2 * math.pi * k / N_W) for k in range(N_W)]
bm = bmesh.new()
c = bm.verts.new(B(POOL[0], WATER_Y, POOL[1]))
ring = []
for k in range(N_W):
    a = 2 * math.pi * k / N_W
    t = wl[k] + 0.12   # a little past the waterline: the bank hides the rest
    ring.append(bm.verts.new(B(POOL[0] + math.cos(a) * POOL_R[0] * t, WATER_Y, POOL[1] + math.sin(a) * POOL_R[1] * t)))
for k in range(N_W):
    bm.faces.new((c, ring[(k + 1) % N_W], ring[k]))   # facing up
put("water.0", bm, M_WATER, outward=False)
half_w = 0.5 * (wl[0] + wl[N_W // 2]) * POOL_R[0]
half_d = 0.5 * (wl[N_W // 4] + wl[3 * N_W // 4]) * POOL_R[1]

# ---------------------------------------------------------------- rocks
ROCK_N = [0]


def rock(x, z, r, squash=0.45, sink=0.35, depth=0.8, tilt=0.12, yaw=None, pts=24, seat='min'):
    """Broken rock: the convex hull of points in a flattened ellipsoid, so it breaks into flat facets."""
    yaw = rng.uniform(0, math.pi) if yaw is None else yaw
    rot = Matrix.Rotation(yaw, 3, 'Y') @ Matrix.Rotation(rng.uniform(-tilt, tilt), 3, 'X') @ Matrix.Rotation(rng.uniform(-tilt, tilt), 3, 'Z')
    P = []
    for _ in range(pts):
        d = Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))).normalized()
        k = rng.uniform(0.78, 1.0)
        p = Vector((d.x * r * k, max(d.y, -0.2) * r * squash * k, d.z * r * depth * k))
        P.append(rot @ p)
    # sit it in the ground at its lowest point around
    if seat == 'min':
        gy = min(g(x + dx, z + dz) for dx in (-r, 0, r) for dz in (-r * depth, 0, r * depth))
    else:   # jutting out of a slope at its own spot
        gy = g(x, z)
    bm = bmesh.new()
    for p in P:
        bm.verts.new(B(x + p.x, gy + p.y - sink * r * squash + r * squash * 0.2, z + p.z))
    res = bmesh.ops.convex_hull(bm, input=bm.verts[:])
    dead = list({id(v): v for v in res["geom_interior"] + res["geom_unused"] if isinstance(v, bmesh.types.BMVert)}.values())
    if dead:
        bmesh.ops.delete(bm, geom=dead, context='VERTS')
    name = f"rock.{ROCK_N[0]}"
    ROCK_N[0] += 1
    put(name, bm, M_ROCK)
    top = max(P, key=lambda p: p.y)
    return Vector((x, gy + top.y - sink * r * squash + r * squash * 0.2, z))


# along the far shore of the pool, none out in the water: a cluster on the left, flat stones under the path
SHORE = [(-2.2, 0.3, 0.34, 0.5), (-2.7, 0.55, 0.28, 0.5), (-1.65, 0.05, 0.18, 0.45), (-1.2, -0.15, 0.14, 0.6),
         (0.5, -0.12, 0.17, 0.55), (1.4, -0.1, 0.16, 0.45)]
for (x, z, r, s) in SHORE:
    if pool_e(x, z) < 0.9:
        print("JUNGLE warning: rock at %.2f, %.2f is out in the water" % (x, z))
    rock(x, z, r, squash=s)
# the near right ledge, half in the water: the right sal's roots pour over it
# it sits on its own spot of shore (seat 'mid'), not down at the lowest ground round it, so it stands out of the water
LEDGE = (1.7, 0.1, 0.62, 0.62 * 0.75)   # x, z, radius across, radius in depth: about 89% across the frame
ledge_top = rock(LEDGE[0], LEDGE[1], LEDGE[2], squash=0.38, sink=0.2, depth=0.75, tilt=0.06, yaw=0.15, seat='mid')
# the foot and face of the far bank: broken slabs, some half buried in the cut
for (x, z, r, s) in [(0.6, -2.5, 0.45, 0.55), (-3.1, -1.95, 0.5, 0.5), (-1.95, -2.8, 0.35, 0.55),
                     (1.55, -2.85, 0.5, 0.45), (2.6, -2.35, 0.4, 0.5), (3.9, -2.4, 0.55, 0.45),
                     (0.95, -3.35, 0.25, 0.55)]:
    rock(x, z, r, squash=s, sink=0.2)
# ledges of broken rock along the face of the cut, like strata
for (x, r) in [(-3.6, 0.55), (-2.3, 0.45), (-0.2, 0.6), (1.6, 0.5), (3.4, 0.55), (4.9, 0.5)]:
    z = bank_line(x) - 0.5
    rock(x, z, r, squash=0.32, sink=0.1, depth=0.7, tilt=0.05, yaw=rng.uniform(-0.2, 0.2), seat='mid')
# a big flat slab at the bank foot on the right: a lookout for the tiger
slab_top = rock(-0.9, -2.45, 0.75, squash=0.32, sink=0.15, depth=0.6, tilt=0.06, yaw=0.25, pts=30)
# a few stones on the forest floor
for (x, z, r) in [(-3.6, -6.0, 0.3), (1.9, -7.5, 0.25), (-1.6, -9.5, 0.35)]:
    rock(x, z, r, squash=0.5, sink=0.3)

# ---------------------------------------------------------------- sal trunks
TRUNKS = []   # (name, base engine, top engine, radius)
PERCHES = []  # (a, b, radius)
TRUNK_N = [0]


def tube(bm, pts, radii, sides, cap=True, flare=None):
    """Rings along engine points `pts`, radius per point. Returns nothing; adds to bm."""
    rings = []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        u = d.cross(Vector((0, 1, 0)) if abs(d.y) < 0.9 else Vector((1, 0, 0))).normalized()
        v = d.cross(u)
        ring = []
        for k in range(sides):
            a = 2 * math.pi * k / sides
            r = radii[i] * (flare(i, a) if flare else 1.0)
            q = p + (u * math.cos(a) + v * math.sin(a)) * r
            ring.append(bm.verts.new(B(q.x, q.y, q.z)))
        rings.append(ring)
    for A, C in zip(rings, rings[1:]):
        for k in range(sides):
            bm.faces.new((A[k], A[(k + 1) % sides], C[(k + 1) % sides], C[k]))
    if cap:
        bm.faces.new(list(reversed(rings[-1])))


def ledge_y(x, z):
    """The top of the near right ledge, as a dome falling to the waterline at its rim (for roots draped over it)."""
    k = ((x - LEDGE[0]) / LEDGE[2]) ** 2 + ((z - LEDGE[1]) / LEDGE[3]) ** 2
    return ledge_top.y - (ledge_top.y - WATER_Y) * k if k < 1 else -99.0


def sal(x, z, r, tall=16.0, limbs=(), scratch=False, lean=(0.0, 0.0), buttress=1.0, bough=None, roots=()):
    """A straight sal trunk with a flared foot. limbs: (height over ground, azimuth deg, length, rise).
    bough: (engine points, index of the seat start, index of the seat end): one crooked limb whose seat is a perch.
    roots: (azimuth deg, length): exposed roots running out from the foot over the ground and the ledge."""
    gy = g(x, z)
    hs = [-0.35, 0.0, 0.2, 0.55, 1.4, 4.0, 9.0, tall]
    ks = [1.32 * buttress, 1.3 * buttress, 1.14 * (1 + 0.5 * (buttress - 1)), 1.04, 1.0, 0.94, 0.83, 0.68]
    pts = [Vector((x + lean[0] * h, gy + h, z + lean[1] * h)) for h in hs]
    ph = rng.uniform(0, 6.28)

    def flare(i, a):
        w = max(0.0, 1 - hs[i] / 0.6) if hs[i] > 0 else 1.0
        return 1 + 0.13 * buttress * w * math.sin(4 * a + ph) + 0.05 * math.sin(7 * a + 2 * ph) * w

    bm = bmesh.new()
    tube(bm, pts, [r * k for k in ks], 14, flare=flare)
    for (az, ln) in roots:
        a = math.radians(az) + 0.15 * nz(x, az * 0.1, 7)
        rp, rr = [], []
        for i in range(9):
            t = i / 8
            d = r * 0.7 + ln * t
            px = x + math.cos(a) * d + 0.12 * nz(t * 3, az, 8) * t
            pz = z + math.sin(a) * d + 0.12 * nz(t * 3, az, 9) * t
            rad = r * (0.5 * (1 - t) ** 1.5 + 0.08)
            ground = max(g(px, pz), ledge_y(px, pz)) + rad * 0.5
            # the root leaves the trunk a little up and arches down onto the ground in its first third
            rp.append(Vector((px, max(ground, gy + 0.45 * smooth(0.35, 0.0, t) + rad * 0.5), pz)))
            rr.append(rad)
        tube(bm, rp, rr, 7)
    if bough:
        ctl, ia, ib = bough
        # a Catmull-Rom curve through the control points, so the limb bends gently instead of kinking
        S = 5
        P = [ctl[0]] + list(ctl) + [ctl[-1]]
        bp = []
        for i in range(1, len(P) - 2):
            p0, p1, p2, p3 = P[i - 1], P[i], P[i + 1], P[i + 2]
            for s in range(S):
                t = s / S
                bp.append(0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                                 + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
        bp.append(ctl[-1].copy())
        ia, ib = ia * S, ib * S
        n = len(bp)
        rb = [r * 0.42 * (1 - 0.75 * i / (n - 1)) for i in range(n)]
        tube(bm, bp, rb, 9)
        # a broken stub off the elbow that grows out of the limb and curves up, so the limb reads gnarled
        el = bp[S]
        tube(bm, [el, el + Vector((-0.05, 0.12, 0.04)), el + Vector((-0.08, 0.3, 0.1))],
             [rb[S] * 0.6, rb[S] * 0.42, rb[S] * 0.25], 6)
        PERCHES.append((bp[ia], bp[ib], rb[ia] * 0.8, "sal"))
        print("PERCH", len(PERCHES) - 1, "seat %s .. %s" % (tuple(round(c, 2) for c in bp[ia]), tuple(round(c, 2) for c in bp[ib])))
    for (hh, az, ln, rise) in limbs:
        a = math.radians(az)
        d = Vector((math.cos(a), rise, math.sin(a))).normalized()
        root = Vector((x + lean[0] * hh, gy + hh, z + lean[1] * hh))
        p0 = root + d * (r * 0.3)
        p1 = root + d * (r + ln * 0.55) + Vector((0, 0.05, 0))
        p2 = root + d * (r + ln) + Vector((0, -0.02, 0))
        rb = max(0.05, r * 0.28)
        tube(bm, [p0, p1, p2], [rb, rb * 0.7, rb * 0.35], 8)
        # a short side twig near the tip
        t0 = root + d * (r + ln * 0.75)
        t1 = t0 + Vector((math.cos(a + 0.9), 0.6, math.sin(a + 0.9))).normalized() * 0.35
        tube(bm, [t0, t1], [rb * 0.35, rb * 0.15], 6)
        PERCHES.append((root + d * (r + 0.05), root + d * (r + ln * 0.85), rb * 0.8, "sal"))
        print("PERCH", len(PERCHES) - 1, "z %.2f top y %.2f..%.2f" % ((root.z), (root + d * (r + 0.05)).y + rb * 0.8, (root + d * (r + ln * 0.85)).y + rb * 0.8))
    name = f"trunk.sal.{TRUNK_N[0]}"
    TRUNK_N[0] += 1
    put(name, bm, M_SAL, smooth_faces=True)
    TRUNKS.append((name, Vector((x, gy, z)), Vector((x + lean[0] * 7, gy + 7.0, z + lean[1] * 7)), r, scratch))


# the two by the bed are scent-marked by the tiger. The left one stands back behind the path, clear of the bamboo
sal(-1.35, -1.75, 0.2, scratch=True, lean=(0.006, 0.0))
# the right one stands at the right edge of the frame, its roots pouring over the near ledge into the pool, and one
# high crooked limb reaching in: its seat (perch.0, the langur's) lies 82% across and 23% down the frame
RS = (2.6, -0.9, 0.27)   # far enough right that the tiger walks a clean straight line past the trunk
_seat = at_screen(0.82, 0.23, RS[1] + 0.05)
_gy = g(RS[0], RS[1])
# x falls steadily from the trunk to the tip, so the curve never doubles back
_bough = [Vector((RS[0], _gy + 2.15, RS[1])),                       # out of the trunk near the frame top
          Vector((RS[0] - 0.32, _gy + 1.95, RS[1] + 0.04)),         # elbow, about midway to the seat
          Vector((_seat.x + 0.22, _seat.y + 0.02, _seat.z)),         # the seat, nearly level
          Vector((_seat.x - 0.22, _seat.y - 0.02, _seat.z + 0.03)),
          Vector((_seat.x - 0.48, _seat.y + 0.12, _seat.z + 0.05)),  # the tip turns up
          Vector((_seat.x - 0.68, _seat.y + 0.36, _seat.z + 0.08))]
if not all(a.x > b.x for a, b in zip(_bough, _bough[1:])):
    print("JUNGLE FAIL right bough doubles back: x %s" % [round(p.x, 2) for p in _bough])
sal(RS[0], RS[1], RS[2], scratch=True, buttress=1.45, bough=(_bough, 2, 3),
    roots=[(95, 1.45), (108, 1.6), (122, 1.5), (140, 1.2), (160, 1.0), (185, 0.8), (60, 0.9), (25, 0.7), (300, 0.6)])
# the bank and the forest behind it: few, straight, thinning into the haze
# the two langur trees on the bank top, near enough to stay out of the haze
sal(-1.0, -3.4, 0.19, limbs=[(0.42, 12, 0.85, 0.12)])
sal(2.65, -3.3, 0.21, limbs=[(0.42, 165, 0.9, 0.12)])
sal(0.85, -6.9, 0.16)
sal(-3.9, -6.5, 0.24)
sal(-2.6, -10.0, 0.17)
sal(4.4, -9.6, 0.2)
sal(1.9, -13.0, 0.16)
sal(-0.9, -17.0, 0.16)
sal(-6.4, -16.0, 0.18)
sal(5.6, -19.0, 0.17)

# ---------------------------------------------------------------- sal leaves: a few dry clusters, hot season
FOL_N = [0]


def spray(cx, cy, cz, size, lobes=4, droop=(0.0, 0.0), subdiv=2):
    """A loose spray of sal leaves: a few lumpy lobes along a short drooping arc."""
    bm = bmesh.new()
    s = rng.uniform(0, 50)
    for i in range(lobes):
        t = i / max(1, lobes - 1)
        c = Vector((cx + droop[0] * t, cy - 0.35 * size * t * t, cz + droop[1] * t))
        c += Vector((rng.uniform(-0.25, 0.25), rng.uniform(-0.15, 0.15), rng.uniform(-0.25, 0.25))) * size
        r = size * rng.uniform(0.32, 0.5) * (1 - 0.3 * t)
        sub = bmesh.new()
        bmesh.ops.create_icosphere(sub, subdivisions=subdiv, radius=1.0)
        for v in sub.verts:
            p = v.co.copy()
            k = 1 + 0.3 * noise.noise(p * 1.9 + Vector((s + i, 0, 0))) + 0.12 * noise.noise(p * 4.3 + Vector((0, s, i)))
            q = Vector((c.x + p.x * r * k, c.y + p.z * r * 0.62 * k, c.z + p.y * r * k))
            v.co = B(q.x, q.y, q.z)
        me = bpy.data.meshes.new("tmp")
        sub.to_mesh(me)
        sub.free()
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    name = f"foliage.sal.{FOL_N[0]}"
    FOL_N[0] += 1
    return put(name, bm, M_SLEAF, smooth_faces=True)


# small sprays at the tips of the langur limbs, and two high sprays hanging into the top of the frame
for (a, b, rr, kind) in PERCHES:
    d = (b - a).normalized()
    tip = b + d * 0.15
    spray(tip.x, tip.y + 0.06, tip.z, 0.36, lobes=3, droop=(d.x * 0.25, d.z * 0.25))
spray(2.45, 2.55, -1.9, 1.0, lobes=5, droop=(-0.9, 0.2))
spray(-2.7, 2.5, -1.4, 0.8, lobes=4, droop=(0.7, 0.3))

# ---------------------------------------------------------------- bamboo
CULM_N = [0]


def culm_points(foot, az, length, th0, th1, seg=22):
    """A culm as a polyline: its lean from the vertical grows from th0 at the foot to th1 at the tip."""
    pts = [foot.copy()]
    p = foot.copy()
    dl = length / seg
    for i in range(seg):
        s = (i + 0.5) / seg
        th = th0 + (th1 - th0) * s ** 2.0
        d = Vector((math.sin(th) * math.cos(az), math.cos(th), math.sin(th) * math.sin(az)))
        p = p + d * dl
        pts.append(p.copy())
    return pts


def bamboo(cx, cz, n, spec, bird_at=None, leaf_from=None):
    """leaf_from: branchlets from this height over the foot (default: the upper culm, node 8 on).
    bird_at: an engine point; a twig runs to it from the nearest culm and becomes the bird's perch."""
    gy = g(cx, cz)
    culms, leaves, bird, mains = [], [], None, []
    for i in range(n):
        az, length, th0, th1, leafy = spec(i)
        fa = rng.uniform(0, 6.28)
        foot = Vector((cx + 0.38 * math.cos(fa), gy - 0.15, cz + 0.3 * math.sin(fa)))
        pts = culm_points(foot, az, length, th0, th1)
        culms.append(pts)
        mains.append(pts)
        # branchlets at the nodes, each ending in a loose drooping spray of leaves
        for j in range(1 if leaf_from is not None else 8, len(pts) - 1):
            if leaf_from is not None and pts[j].y - gy < leaf_from:
                continue
            if rng.random() > leafy:
                continue
            base = pts[j]
            side = az + rng.choice((-1, 1)) * rng.uniform(0.6, 1.6)
            d = Vector((math.cos(side), rng.uniform(-0.1, 0.4), math.sin(side))).normalized()
            tip = base + d * rng.uniform(0.25, 0.5)
            culms.append([base, tip])
            for _ in range(rng.randint(3, 6)):
                ld = Vector((rng.uniform(-0.55, 0.55) + d.x * 0.6, -1.0, rng.uniform(-0.45, 0.45) + d.z * 0.6)).normalized()
                at = base.lerp(tip, rng.uniform(0.8, 1.0))
                leaves.append([at, at + ld * rng.uniform(0.18, 0.32)])
        # leaves at the tip
        if leafy > 0:
            for _ in range(rng.randint(3, 6)):
                at = pts[-1 - rng.randint(0, 2)]
                ld = Vector((rng.uniform(-0.7, 0.7), -1.0, rng.uniform(-0.6, 0.6))).normalized()
                leaves.append([at, at + ld * rng.uniform(0.18, 0.3)])
    if bird_at is not None:
        # a twig from the culm node nearest the bird's spot, through it and a little past; the bird sits on the spot
        best = min((p for pts in mains for p in pts), key=lambda p: (p - bird_at).length)
        d = bird_at - best
        if d.length < 0.3:   # the spot is nearly on the culm: keep the twig on the culm, 0.3 m long
            d = (d if d.length > 1e-3 else Vector((0.85, 0.14, 0.35))).normalized() * 0.3
        print("JUNGLE bird twig %.2f m from its culm" % d.length)
        b = best + d * 1.3
        culms.append([best, best + d * 0.6, b + Vector((0, 0.04, 0))])
        for t in (0.85, 1.0):
            at = best.lerp(b, t)
            leaves.append([at, at + Vector((0.05, -0.25, 0.06))])
            leaves.append([at, at + Vector((0.12, -0.2, -0.04))])
        bird = (best + d * 0.75, best + d * 1.25)
    k = CULM_N[0]
    CULM_N[0] += 1
    # the variant is in the mesh name (docs/ASSETS.md): the engine never reads glTF material names
    lines(f"trunk.bamboo.{k}", culms, M_BAMBOO)
    lines(f"foliage.bamboo.{k}", leaves, M_BLEAF)
    return bird


def main_clump(i):
    # at the left edge of the frame: mostly upright culms, and a few that lean in toward the middle and carry the
    # drooping sprays out to about a fifth of the frame. Nothing arches back down: the middle of the frame stays open
    if i < 3:
        az = math.radians(rng.uniform(-10, 30))
        return az, rng.uniform(7.0, 9.0), math.radians(rng.uniform(22, 30)), math.radians(rng.uniform(40, 60)), 0.55
    if i < 9:
        az = math.radians(rng.uniform(0, 360))
        return az, rng.uniform(9.0, 12.0), math.radians(rng.uniform(2, 7)), math.radians(rng.uniform(8, 18)), 0.25
    # dry, leafless culms
    az = math.radians(rng.uniform(0, 360))
    return az, rng.uniform(9.0, 12.0), math.radians(rng.uniform(3, 9)), math.radians(rng.uniform(12, 25)), 0.0


MAIN_FOOT = (-3.12, -3.7)   # far back on the bank, so the bird's perch is well clear of the passing tiger
BIRD_AT = at_screen(0.159, 0.165, MAIN_FOOT[1] + 0.15)   # the bird about 16% across and 15% down, left of the left sal
BIRD = bamboo(MAIN_FOOT[0], MAIN_FOOT[1], 12, main_clump, bird_at=BIRD_AT, leaf_from=0.8)


def near_clump(i):
    # off the left edge of the frame on the near side of the bed: its culms arch in over the top left corner and
    # their tips hang into the frame over the pool
    if i < 6:
        az = math.radians(rng.uniform(-40, -5))
        return az, rng.uniform(6.0, 8.0), math.radians(rng.uniform(25, 40)), math.radians(rng.uniform(125, 160)), 0.55
    az = math.radians(rng.uniform(120, 250))
    return az, rng.uniform(7.0, 9.0), math.radians(rng.uniform(8, 20)), math.radians(rng.uniform(40, 80)), 0.3


bamboo(-4.3, 2.9, 9, near_clump)   # its foot on dry sand, past the left end of the pool


def back_clump(i):
    az = math.radians(rng.uniform(100, 250))
    return az, rng.uniform(7.0, 10.0), math.radians(rng.uniform(5, 18)), math.radians(rng.uniform(45, 95)), 0.3


bamboo(5.6, -10.5, 9, back_clump)

# ---------------------------------------------------------------- dry grass
def tufts(name, spots):
    blades = []
    for (x, z, n, tall) in spots:
        gy = g(x, z)
        for _ in range(n):
            a = rng.uniform(0, 6.28)
            r0 = rng.uniform(0, 0.08)
            base = Vector((x + r0 * math.cos(a), gy - 0.02, z + r0 * math.sin(a)))
            lean = rng.uniform(0.2, 0.75)
            ln = tall * rng.uniform(0.6, 1.0)
            pts = [base]
            for s in (0.5, 1.0):
                th = lean * (0.5 + s)
                pts.append(base + Vector((math.sin(th) * math.cos(a) * ln * s, math.cos(th) * ln * s,
                                          math.sin(th) * math.sin(a) * ln * s)))
            blades.append(pts)
    lines(name, blades, M_GRASS)


# on the far shore of the pool, never in the water
tufts("grass.0", [s for s in [(-2.45, 0.1, 9, 0.45), (-1.45, -0.3, 6, 0.4), (1.05, -0.2, 6, 0.4), (1.75, -0.35, 7, 0.45),
                              (2.95, -0.2, 5, 0.4)] if not wet(s[0], s[1])])
# along the top of the far bank
tufts("grass.1", [(x, bank_line(x) - 1.55 + rng.uniform(-0.3, 0.3), rng.randint(7, 11), rng.uniform(0.45, 0.7))
                  for x in (-4.2, -3.1, -0.4, 0.6, 1.8, 3.6, 4.8)])

# ---------------------------------------------------------------- landmarks
def empty(name, at, scale=(1, 1, 1), parent=None, extras=None):
    o = bpy.data.objects.new(name, None)
    o.empty_display_type = 'PLAIN_AXES'
    o.empty_display_size = 0.25
    layout.objects.link(o)
    w = B(at[0], at[1], at[2])
    if parent is not None:
        o.parent = parent
        o.location = w - parent.location
    else:
        o.location = w
    o.scale = (scale[0], scale[2], scale[1])   # engine (x, y, z) sizes -> Blender (X, Y=depth, Z=up)
    if extras:
        o["galley"] = extras
    return o


B_N = [0]


def segment(name, a, b, radius):
    e = empty(name, a, extras={"radius": round(radius, 3)})
    empty(f"b.{B_N[0]:03d}", b, parent=e)
    B_N[0] += 1
    return e


empty("lm.water", (POOL[0], WATER_Y, POOL[1]), scale=(round(half_w, 3), 1, round(half_d, 3)))
empty("lm.start.ground", (-0.9, g(-0.9, MID_Z), MID_Z))
LOOK0 = (0.9, -0.25)   # the close spot: the far shore just in front of the path, above the water
empty("lm.lookout.0", (LOOK0[0], g(*LOOK0), LOOK0[1]))
empty("lm.lookout.1", (slab_top.x, slab_top.y, slab_top.z))
for i, (name, a, b, r, scratch) in enumerate(TRUNKS):
    segment(f"lm.trunk.{i}", a, b, r)
si = 0
for (name, a, b, r, scratch) in TRUNKS:
    if scratch:
        # on the axis, 0.6 m up; its scale gives the trunk radius across and the marked height (0 to 1.2 m)
        empty(f"lm.scratch.{si}", (a.x, a.y + 0.6, a.z), scale=(r, 0.6, r))
        si += 1
pi = 0
langur = []
for (a, b, r, kind) in PERCHES:
    segment(f"lm.perch.{pi}", a, b, r)
    langur.append((a + b) / 2)
    pi += 1
segment(f"lm.perch.{pi}", BIRD[0], BIRD[1], 0.012)
empty("lm.start.trees", tuple(langur[0]))
air = (BIRD[0] + BIRD[1]) / 2
empty("lm.start.air", (air.x + 1.4, air.y - 0.1, air.z + 1.2))

# ---------------------------------------------------------------- checks: where things land in the frame
def check(label, p, want=None, dry=False):
    u, v = on_screen(p)
    bad = (want and (abs(u - want[0]) > 0.04 or abs(v - want[1]) > 0.04)) or (dry and wet(p[0], p[2]))
    print("JUNGLE %s %-22s at (%.2f, %.2f, %.2f) -> %.0f%% across, %.0f%% down%s" % (
        "FAIL" if bad else "ok  ", label, p[0], p[1], p[2], 100 * u, 100 * v, "  wet!" if dry and wet(p[0], p[2]) else ""))


far = POOL[1] - wl[3 * N_W // 4] * POOL_R[1]   # the waterline straight across from the eye
check("water far edge", (POOL[0], WATER_Y, far))
check("water left end", (POOL[0] - wl[N_W // 2] * POOL_R[0], WATER_Y, POOL[1]))
check("water right end", (POOL[0] + wl[0] * POOL_R[0], WATER_Y, POOL[1]))
check("water near edge", (POOL[0], WATER_Y, POOL[1] + wl[N_W // 4] * POOL_R[1]))
check("start.ground", (-0.9, g(-0.9, MID_Z), MID_Z), dry=True)
check("lookout.0", (LOOK0[0], g(*LOOK0), LOOK0[1]), dry=True)
check("lookout.1", tuple(slab_top), dry=True)
check("perch.0 (langur)", tuple((PERCHES[0][0] + PERCHES[0][1]) / 2), want=(0.82, 0.23))
check("bird perch", tuple((BIRD[0] + BIRD[1]) / 2), want=(0.159, 0.165))
# the twig must stay joined to its culm (the twig starts on a culm node) and stay left of the nearer left sal
_ls = TRUNKS[0]
_ls_left = on_screen(_ls[1] + Vector((-_ls[3] * 1.3, BIRD[1].y - _ls[1].y, 0)))[0]
_twig_right = max(on_screen(BIRD[0])[0], on_screen(BIRD[1])[0])
print("JUNGLE %s bird twig right end %.0f%% across, left sal's left edge %.0f%% across" % (
    "ok  " if _twig_right < _ls_left - 0.01 else "FAIL", 100 * _twig_right, 100 * _ls_left))
check("right sal foot", (RS[0] - RS[2], g(RS[0], RS[1]), RS[1]))
check("main bamboo foot", (MAIN_FOOT[0], g(*MAIN_FOOT), MAIN_FOOT[1]))
check("ledge top", tuple(ledge_top))
print("JUNGLE path z %.2f ground at x -2..2: %s" % (MID_Z, ", ".join("%.3f" % g(x, MID_Z) for x in (-2, -1, 0, 1, 2))))

# ---------------------------------------------------------------- camera and sun
eye_y = g(0.0, EYE_Z) + EYE_H
cd = bpy.data.cameras.new("camera.hero")
cd.type = 'PERSP'
cd.sensor_fit = 'VERTICAL'
cd.sensor_height = 24.0
cd.sensor_width = 24.0 * ASPECT
cd.lens = 12.0 / TAN_Y
cd.clip_start = 0.1
cd.clip_end = 120.0
cam = bpy.data.objects.new("camera.hero", cd)
layout.objects.link(cam)
cam.location = B(0.0, eye_y, EYE_Z)
cam.rotation_euler = (math.pi / 2 - PITCH, 0.0, 0.0)
sc.camera = cam
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000

ld = bpy.data.lights.new("sun", 'SUN')
ld.energy = 4.0
ld.angle = math.radians(1.0)
sun = bpy.data.objects.new("sun", ld)
layout.objects.link(sun)
to_light = Vector((-0.45, 0.85, 0.25)).normalized()          # engine: from the upper left, a little behind the eye
tl = B(*to_light)
sun.rotation_euler = (-tl).to_track_quat('-Z', 'Y').to_euler()
sun.location = B(0, 12, 0)

# ---------------------------------------------------------------- save and export
sc["galley_numbers"] = {"fovy_deg": math.degrees(FOVY), "pitch_deg": math.degrees(PITCH), "eye": [0.0, eye_y, EYE_Z]}
bpy.context.preferences.filepaths.save_version = 0   # no jungle.blend1 next to it
bpy.ops.wm.save_as_mainfile(filepath=BLEND)
for o in sc.objects:
    o.select_set(o.name in layout.objects)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=OUT, export_format='GLB', use_selection=True, export_yup=True, export_apply=True,
    use_mesh_edges=True, export_normals=True, export_texcoords=False, export_materials='EXPORT',
    export_cameras=True, export_lights=True, export_extras=True,
    export_animations=False, export_skins=False, export_morph=False)
glb_tool.patch(OUT, rename=[(r"^b\.\d+$", "b")])
print("JUNGLE fovy %.3f deg, pitch %.3f deg, eye y %.3f, water half %.3f x %.3f" % (
    math.degrees(FOVY), math.degrees(PITCH), eye_y, half_w, half_d))
print("JUNGLE exported", OUT, os.path.getsize(OUT))
