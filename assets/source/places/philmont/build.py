"""Philmont place layout, step 1: build the scene procedurally and save philmont.blend next to this file.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python build.py

A ponderosa and aspen hillside in the Sangre de Cristo foothills (Philmont Scout Ranch, New Mexico). The eye stands
in a mountain meadow and looks east across it to ponderosa trunks, a stand of aspens, and the Tooth of Time on the
skyline. A bear cable runs between two pines near the top of the frame, with a bear bag hanging from it.

Everything is made here from code: no downloaded models or textures. Blender is Z-up with the eye looking along +Y;
glTF/engine coordinates are (x, y, z)_engine = (x, -y, z)_blender swapped, i.e. engine (x, y, z) = blender (x, -z, y)
read the other way: blender (x, y, z) -> engine (x, z, -y).

Naming follows docs/ASSETS.md (Places): `terrain`, scenery `<material>.<n>` or `<material>.<variant>.<n>` (ground,
rock, water, trunk, foliage, grass, prop; variants aspen, scar, snag, log, far), thin things as loose-edge meshes with the same names, landmarks as empties `lm.<kind>.<n>`, trunk and
perch segments with a child empty that export.py renames to `b`, `camera.hero` and `sun`.
"""
import bpy, bmesh, math, os, random
from mathutils import Vector, noise

HERE = os.path.dirname(os.path.abspath(__file__))
BLEND = os.path.join(HERE, "philmont.blend")

# ---------------------------------------------------------------- the eye
EYE = Vector((0.0, -6.0, 1.2))      # blender; engine (0, 1.2, 6)
PITCH = math.radians(3.0)           # looks a little up: the top half is sky
FOV_V = math.radians(40.0)          # vertical field of view
ASPECT = 1.6                        # 16:10
TAN_H = ASPECT * math.tan(FOV_V / 2)

rng = random.Random(0x9A11E7)


def sd(s, d):
    """Blender (x, y) of the point at screen fraction s (0 left .. 1 right) and forward distance d from the eye."""
    return (s - 0.5) * 2.0 * d * TAN_H, EYE.y + d


# ---------------------------------------------------------------- the ground
def H(x, y):
    """Terrain height: a meadow that rises gently away from the eye, then a steeper forested hillside behind."""
    d = y - EYE.y
    h = 0.018 * d
    # the hillside behind the meadow (softplus, so it starts smoothly)
    k = d - 15.0
    h += 0.055 * (math.log1p(math.exp(k / 3.0)) * 3.0)
    # the meadow rises a little to the left (upslope)
    h += -0.012 * x
    # long swells and small bumps
    h += 0.35 * noise.noise(Vector((x * 0.05 + 3.1, y * 0.05 + 7.7, 0.3)))
    h += 0.06 * noise.noise(Vector((x * 0.45 + 1.3, y * 0.45 + 2.1, 1.7)))
    return h


def ground_at(x, y):
    return H(x, y)


# ---------------------------------------------------------------- helpers
def srgb(hexstr):
    v = [int(hexstr[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in v) + (1.0,)


MATS = {}


def mat(name, hexstr, rough=0.9):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = srgb(hexstr)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = 0.0
    m.diffuse_color = srgb(hexstr)
    MATS[name] = m
    return m


M_GROUND = lambda: mat("ground", "5E5846")
M_RIDGE = lambda: mat("ridge", "3C4640")
M_BARK = lambda: mat("bark_ponderosa", "806A5C")
M_SNAG = lambda: mat("snag", "8A867E")
M_LOG = lambda: mat("log", "6E5E52")
M_ASPEN = lambda: mat("bark_aspen", "A8ACA6")
M_SCAR = lambda: mat("aspen_scar", "2C2A28")
M_NEEDLES = lambda: mat("needles", "46524A")
M_ASPLEAF = lambda: mat("aspen_leaves", "5E6A48")
M_OAK = lambda: mat("gambel_oak", "525C40")
M_GRASS = lambda: mat("grass", "6E6C4C")
M_GRANITE = lambda: mat("granite", "7E7C8A")
M_BAG = lambda: mat("bag", "7A5444")
M_CABLE = lambda: mat("cable", "9A9CA0", 0.5)

COUNT = {}


def next_name(material, variant=None):
    """`<material>.<n>`, or `<material>.<variant>.<n>` (docs/ASSETS.md): numbered per name group."""
    stem = f"{material}.{variant}" if variant else material
    n = COUNT.get(stem, 0)
    COUNT[stem] = n + 1
    return f"{stem}.{n}"


def make_obj(name, verts, faces=(), edges=(), material=None, smooth=True):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], list(edges), [tuple(f) for f in faces])
    me.validate(clean_customdata=False)
    me.update()
    if faces and smooth:
        me.shade_smooth()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    if material is not None:
        me.materials.append(material)
    return ob


class Geo:
    """A growing list of vertices and faces (or edges) for one mesh object."""

    def __init__(self):
        self.v, self.f, self.e = [], [], []

    def add_v(self, p):
        self.v.append(Vector(p))
        return len(self.v) - 1

    def tube(self, pts, radii, sides, cap_top=True, cap_bottom=False, wobble=None, phase=0.0):
        """A tube along a polyline. wobble(i, theta, p) -> radius factor."""
        n = len(pts)
        rings = []
        ref = Vector((1, 0, 0))
        for i, p in enumerate(pts):
            p = Vector(p)
            if i == 0:
                t = Vector(pts[1]) - p
            elif i == n - 1:
                t = p - Vector(pts[i - 1])
            else:
                t = Vector(pts[i + 1]) - Vector(pts[i - 1])
            t.normalize()
            r0 = ref if abs(t.dot(ref)) < 0.9 else Vector((0, 1, 0))
            u = t.cross(r0).normalized()
            w = t.cross(u).normalized()
            # keep u roughly pointing +x for vertical tubes so the seam stays put
            ring = []
            for k in range(sides):
                th = 2 * math.pi * k / sides + phase
                r = radii[i] * (wobble(i, th, p) if wobble else 1.0)
                ring.append(self.add_v(p + (u * math.cos(th) + w * math.sin(th)) * r))
            rings.append(ring)
        for i in range(n - 1):
            a, b = rings[i], rings[i + 1]
            for k in range(sides):
                k2 = (k + 1) % sides
                self.f.append((a[k], a[k2], b[k2], b[k]))
        if cap_top:
            c = self.add_v(pts[-1])
            r = rings[-1]
            for k in range(sides):
                self.f.append((r[k], r[(k + 1) % sides], c))
        if cap_bottom:
            c = self.add_v(pts[0])
            r = rings[0]
            for k in range(sides):
                self.f.append((r[(k + 1) % sides], r[k], c))

    def blob(self, centre, radii, template, rough=0.18, seed=0.0):
        base = len(self.v)
        cx = Vector(centre)
        for p in template[0]:
            q = Vector(p)
            nz = noise.noise(q * 1.7 + Vector((seed, seed * 0.7, seed * 1.3)))
            s = 1.0 + rough * nz
            self.v.append(cx + Vector((q.x * radii[0], q.y * radii[1], q.z * radii[2])) * s)
        for f in template[1]:
            self.f.append(tuple(base + i for i in f))

    def line(self, pts):
        idx = [self.add_v(p) for p in pts]
        for a, b in zip(idx, idx[1:]):
            self.e.append((a, b))

    def emit(self, name, material, smooth=True):
        return make_obj(name, self.v, self.f, self.e, material, smooth)


def ico_template(subdiv):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=1.0)
    v = [tuple(x.co) for x in bm.verts]
    bm.verts.index_update()
    f = [tuple(x.index for x in face.verts) for face in bm.faces]
    bm.free()
    return v, f


def uv_template(seg, rings):
    v = [(0, 0, 1)]
    for j in range(1, rings):
        ph = math.pi * j / rings
        for i in range(seg):
            th = 2 * math.pi * i / seg
            v.append((math.sin(ph) * math.cos(th), math.sin(ph) * math.sin(th), math.cos(ph)))
    v.append((0, 0, -1))
    f = []
    for i in range(seg):
        f.append((0, 1 + i, 1 + (i + 1) % seg))
    for j in range(rings - 2):
        a0 = 1 + j * seg
        b0 = 1 + (j + 1) * seg
        for i in range(seg):
            i2 = (i + 1) % seg
            f.append((a0 + i, b0 + i, b0 + i2, a0 + i2))
    last = len(v) - 1
    lb = 1 + (rings - 2) * seg
    for i in range(seg):
        f.append((lb + i, last, lb + (i + 1) % seg))
    return v, f


ICO1 = ico_template(2)    # 80 triangles (bmesh counts the bare icosahedron as subdivision 1)
ICO2 = ico_template(3)    # 320 triangles
LOW = uv_template(6, 4)   # 36 triangles


# ---------------------------------------------------------------- landmarks
def empty(name, loc, scale=(0.3, 0.3, 0.3), kind='PLAIN_AXES'):
    ob = bpy.data.objects.new(name, None)
    ob.empty_display_type = kind
    ob.empty_display_size = 1.0
    ob.location = Vector(loc)
    ob.scale = Vector(scale)
    bpy.context.scene.collection.objects.link(ob)
    return ob


SEG_B = [0]
LANDMARKS = []


def segment(name, a, b, radius):
    """lm.trunk.<n> / lm.perch.<n>: the empty at a, a child empty at b (renamed to `b` after export).
    The parent's uniform scale is the radius (the importer reads halfExtent.x as the radius)."""
    a, b = Vector(a), Vector(b)
    p = empty(name, a, (radius, radius, radius), 'SPHERE')
    c = bpy.data.objects.new(f"b.{SEG_B[0]}", None)
    SEG_B[0] += 1
    c.empty_display_type = 'SPHERE'
    bpy.context.scene.collection.objects.link(c)
    c.parent = p
    c.matrix_parent_inverse.identity()
    c.location = (b - a) / radius
    c.scale = (1.0, 1.0, 1.0)
    LANDMARKS.append((name, a, b, radius))
    return p


def mark(name, loc, across=(0.5, 0.5), high=0.0):
    """dig / cache / scratch / lookout / start: scale x,y = half width and depth, z = how high it stands."""
    sc = (across[0], across[1], high if high > 0 else 0.0001) if not name.startswith("lm.start") else (0.25, 0.25, 0.25)
    ob = empty(name, loc, sc, 'CUBE' if not name.startswith("lm.start") else 'ARROWS')
    LANDMARKS.append((name, Vector(loc), across, high))
    return ob


# ---------------------------------------------------------------- terrain
def build_terrain():
    g = Geo()
    NZ, NX = 70, 64
    d0, d1 = -2.5, 46.0
    rows = []
    for j in range(NZ):
        t = j / (NZ - 1)
        d = d0 + (d1 - d0) * t ** 1.55
        hw = TAN_H * max(d, 1.0) + 3.5
        row = []
        for i in range(NX):
            u = -1 + 2 * i / (NX - 1)
            u = math.copysign(abs(u) ** 1.25, u)    # a little finer near the middle
            x = u * hw
            y = EYE.y + d
            row.append(g.add_v((x, y, H(x, y))))
        rows.append(row)
    for j in range(NZ - 1):
        for i in range(NX - 1):
            a, b, c, e = rows[j][i], rows[j][i + 1], rows[j + 1][i + 1], rows[j + 1][i]
            g.f.append((a, b, c, e))
    return g.emit("terrain", M_GROUND())


# ---------------------------------------------------------------- the skyline: a ridge and the Tooth of Time
RIDGE_D = 150.0


def ridge_crest(x):
    """Height of the far ridge crest at x (metres, at ~150 m away: scaled for its apparent size, not real)."""
    h = 13.0 + 3.0 * math.sin(x * 0.021 + 0.6) + 1.6 * math.sin(x * 0.067 + 2.0) + 0.6 * math.sin(x * 0.19)
    # Tooth Ridge climbs towards the Tooth from both sides
    tx = TOOTH_X
    h += 4.5 * math.exp(-((x - tx) / 30.0) ** 2)
    return h


TOOTH_X = sd(0.64, RIDGE_D)[0]


def build_ridge():
    g = Geo()
    NX, NY = 72, 7
    hw = TAN_H * (RIDGE_D + 40) + 20
    rows = []
    for j in range(NY):
        t = j / (NY - 1)
        y = EYE.y + RIDGE_D - 35 + 75 * t        # from in front of the crest to behind it
        prof = math.sin(min(1.0, t / 0.5) * math.pi / 2) if t <= 0.5 else 1.0 - 0.35 * (t - 0.5) / 0.5
        row = []
        for i in range(NX):
            x = -hw + 2 * hw * i / (NX - 1)
            z = -4.0 + (ridge_crest(x) + 4.0) * prof
            z += 0.8 * noise.noise(Vector((x * 0.08, y * 0.08, 5.0)))
            row.append(g.add_v((x, y, z)))
        rows.append(row)
    for j in range(NY - 1):
        for i in range(NX - 1):
            g.f.append((rows[j][i], rows[j][i + 1], rows[j + 1][i + 1], rows[j + 1][i]))
    return g.emit(next_name("ground", "far"), M_RIDGE())


def build_tooth():
    """The Tooth of Time: a granite fin standing out of its ridge. Seen end-on from the west it is a steep tower with
    a blunt, slightly leaning point: the left face near vertical, the right face a little longer."""
    g = Geo()
    cy = EYE.y + RIDGE_D + 4
    base_z = ridge_crest(TOOTH_X) - 7.0
    top_z = 32.0
    NS, NR = 16, 16
    rings = []
    for j in range(NR + 1):
        t = j / NR
        z = base_z + (top_z - base_z) * t
        # half width across the view and half depth; a broad foot, near-straight sides, a rounded blunt top
        w = 2.0 + 4.0 * (1 - t) ** 1.3
        w *= (1 - t ** 3) ** 0.5 if t < 1 else 0.05
        dep = (3.2 + 3.0 * (1 - t) ** 1.5) * ((1 - t ** 5) ** 0.5 if t < 1 else 0.05)
        lean = -0.7 * t ** 2          # the point leans a little to the left
        ring = []
        for k in range(NS):
            th = 2 * math.pi * k / NS
            cx, cyy = math.cos(th), math.sin(th)
            ww = w * (0.85 if cx < 0 else 1.2) * (1 + 0.35 * (1 - t) ** 3 * (1 if cx > 0 else 0.3))
            n = 0.35 * noise.noise(Vector((cx * 2 + 4, cyy * 2, z * 0.25)))
            ring.append(g.add_v((TOOTH_X + lean + ww * cx * (1 + n), cy + dep * cyy, z)))
        rings.append(ring)
    for j in range(NR):
        for k in range(NS):
            k2 = (k + 1) % NS
            g.f.append((rings[j][k], rings[j][k2], rings[j + 1][k2], rings[j + 1][k]))
    c = g.add_v((TOOTH_X - 0.7, cy, top_z + 0.2))
    for k in range(NS):
        g.f.append((rings[-1][k], rings[-1][(k + 1) % NS], c))
    return g.emit(next_name("rock", "far"), M_GRANITE())


# ---------------------------------------------------------------- trees
def plate_wobble(amp, seed):
    """Ponderosa bark: big plates split by narrow furrows."""
    def f(i, th, p):
        q = Vector((math.cos(th) * 1.6 + seed, math.sin(th) * 1.6, p.z * 1.1))
        n = noise.noise(q)
        furrow = 1.0 if abs(n) < 0.09 else 0.0
        return 1.0 - amp * furrow + 0.25 * amp * noise.noise(q * 3.0)
    return f


TREES = {}


def frame_top(d):
    return EYE.z + d * math.tan(PITCH + FOV_V / 2)


def crown_above_frame(s, d, h):
    """Ponderosas self-prune: the crown starts high. Put its base just over the top of the frame (or at half height),
    so the picture shows trunks and the sky stays clear."""
    x, y = sd(s, d)
    g0 = ground_at(x, y)
    return max(0.5, min(0.85, (frame_top(d) + rng.uniform(1.6, 2.6) - g0) / h))


def ponderosa(key, s, d, r, h, sides=8, crown_base=0.5, lean=(0.0, 0.0), clumps=10, near=False, low=False):
    x, y = sd(s, d)
    g0 = ground_at(x, y)
    base = Vector((x, y, g0 - 0.4))
    top = Vector((x + lean[0] * h, y + lean[1] * h, g0 + h))
    # rings: fine where the eye sees the trunk, coarse up in the crown
    zs = []
    z = 0.0
    step = 0.25 if near else (0.6 if sides >= 12 else 1.5)
    while z < min(h * crown_base, 9.0):
        zs.append(z)
        z += step
    while z < h:
        zs.append(z)
        z += max(step * 3, 2.0)
    zs.append(h)
    zs = [-0.4] + zs
    pts, radii = [], []
    for z in zs:
        t = max(z, 0.0) / h
        p = base.lerp(top, (z + 0.4) / (h + 0.4))
        pts.append(p)
        flare = 1.0 + 0.35 * math.exp(-max(z, 0) / 0.45)
        radii.append(r * flare * (1.0 - 0.78 * t ** 1.1) + 0.02)
    tg = Geo()
    tg.tube(pts, radii, sides, cap_top=True, wobble=plate_wobble(0.07 if near else 0.0, rng.random() * 10))
    fg = Geo()
    tmpl = LOW if low else ICO1
    # branches and needle clumps
    cb = g0 + h * crown_base
    ct = g0 + h * 0.97
    for b in range(clumps):
        zb = cb + (ct - cb) * ((b + rng.random() * 0.8) / clumps)
        az = rng.random() * 2 * math.pi
        u = (zb - cb) / max(ct - cb, 0.1)
        L = (0.45 + 0.55 * (1 - u ** 1.4)) * (h * 0.16) * (0.8 + 0.4 * rng.random())
        axis = base.lerp(top, (zb - base.z) / (top.z - base.z))
        dr = Vector((math.cos(az), math.sin(az), 0))
        p0 = axis
        p1 = axis + dr * (L * 0.5) + Vector((0, 0, -0.08 * L))
        p2 = axis + dr * L + Vector((0, 0, 0.06 * L))
        br = max(0.025, r * 0.22)
        tg.tube([p0, p1, p2], [br, br * 0.7, br * 0.4], 5, cap_top=False)
        cr = (0.55 + 0.35 * rng.random()) * (h * 0.06) * (1.15 - 0.4 * u)
        fg.blob(p2 + Vector((0, 0, cr * 0.25)), (cr * 1.2, cr * 1.2, cr * 0.75), tmpl, 0.22, rng.random() * 50)
        if L > 2.0 and not low:
            fg.blob(p1 + Vector((0, 0, cr * 0.2)), (cr * 0.8, cr * 0.8, cr * 0.55), tmpl, 0.22, rng.random() * 50)
    cr = h * 0.055
    fg.blob(top + Vector((0, 0, -cr * 0.3)), (cr, cr, cr * 1.1), tmpl, 0.2, rng.random() * 50)
    TREES[key] = dict(x=x, y=y, g=g0, r=r, h=h, base=base, top=top, cb=cb, tg=tg, fg=fg)
    return TREES[key]


def finish_tree(key, trunk_mat=None, material="trunk", variant=None):
    t = TREES[key]
    t["trunk_obj"] = t["tg"].emit(next_name(material, variant), trunk_mat or M_BARK())
    if t["fg"].f:
        t["foliage_obj"] = t["fg"].emit(next_name("foliage"), M_NEEDLES())
    return t


def axis_point(t, z):
    """The trunk axis at height z (absolute)."""
    return t["base"].lerp(t["top"], (z - t["base"].z) / (t["top"].z - t["base"].z))


def trunk_radius_at(t, z):
    zz = z - t["g"]
    tt = max(zz, 0) / t["h"]
    return t["r"] * (1.0 + 0.35 * math.exp(-max(zz, 0) / 0.45)) * (1.0 - 0.78 * tt ** 1.1) + 0.02


def side_branch(t, z, az, length, up, r0, twigs=None, lines=None):
    """A bare branch off trunk t at height z towards azimuth az: returns its base and tip on the surface/outside."""
    ax = axis_point(t, z)
    dr = Vector((math.cos(az), math.sin(az), 0))
    p0 = ax
    tip = ax + dr * length + Vector((0, 0, up * length))
    mid = ax.lerp(tip, 0.5) + Vector((0, 0, 0.05 * length))
    t["tg"].tube([p0, mid, tip], [r0, r0 * 0.7, r0 * 0.35], 6, cap_top=True)
    surf = ax + dr * trunk_radius_at(t, z)
    if lines is not None and twigs:
        for k in range(twigs):
            a = tip.lerp(mid, rng.random() * 0.5)
            dd = Vector((math.cos(az + rng.uniform(-1.0, 1.0)), math.sin(az + rng.uniform(-1.0, 1.0)), rng.uniform(0.2, 0.9)))
            dd.normalize()
            l = rng.uniform(0.18, 0.4)
            b = a + dd * l
            c = b + Vector((rng.uniform(-0.08, 0.08), rng.uniform(-0.05, 0.05), rng.uniform(0.04, 0.12)))
            lines.line([a, b, c])
    return surf, tip


def aspen(s, d, r, h, scars=True, lean=(0.0, 0.0), crown=True):
    x, y = sd(s, d)
    g0 = ground_at(x, y)
    base = Vector((x, y, g0 - 0.3))
    top = Vector((x + lean[0] * h, y + lean[1] * h, g0 + h))
    n = 14
    pts, radii = [], []
    for i in range(n + 1):
        t = i / n
        pts.append(base.lerp(top, t))
        radii.append(r * (1.0 - 0.7 * t) + 0.01)
    tg = Geo()
    tg.tube(pts, radii, 8, cap_top=True)
    t_obj = tg.emit(next_name("trunk", "aspen"), M_ASPEN())
    if scars:
        sg = Geo()
        # eye scars where lower branches fell: dark almonds facing the eye, on the visible side
        toward = (EYE - base)
        toward.z = 0
        toward.normalize()
        face_az = math.atan2(toward.y, toward.x)
        nsc = rng.randint(4, 7)
        for k in range(nsc):
            zc = g0 + 1.3 + (h * 0.55 - 1.3) * (k + rng.random() * 0.6) / nsc
            az = face_az + rng.uniform(-0.9, 0.9)
            tt = (zc - base.z) / (top.z - base.z)
            ax = base.lerp(top, tt)
            rr = (r * (1.0 - 0.7 * tt) + 0.01) * 1.04
            hw = rng.uniform(0.07, 0.11) * (1 + r * 2)   # half width (around the trunk)
            hh = rng.uniform(0.03, 0.05) * (1 + r * 2)    # half height
            M = 6
            ids_top, ids_bot = [], []
            for m in range(M + 1):
                u = -1 + 2 * m / M
                ang = az + (u * hw) / rr
                c = ax + Vector((math.cos(ang), math.sin(ang), 0)) * rr
                half = hh * (1 - u * u) ** 0.8
                ids_top.append(sg.add_v(c + Vector((0, 0, half + 0.004))))
                ids_bot.append(sg.add_v(c + Vector((0, 0, -half - 0.004))))
            for m in range(M):
                sg.f.append((ids_bot[m], ids_bot[m + 1], ids_top[m + 1], ids_top[m]))
            # the chevron above the scar, where the branch bark sagged
            cz = hh * 2.2
            a = sg.add_v(ax + Vector((math.cos(az - hw / rr), math.sin(az - hw / rr), 0)) * rr + Vector((0, 0, cz * 0.5)))
            b = sg.add_v(ax + Vector((math.cos(az), math.sin(az), 0)) * rr + Vector((0, 0, cz * 1.4)))
            c = sg.add_v(ax + Vector((math.cos(az + hw / rr), math.sin(az + hw / rr), 0)) * rr + Vector((0, 0, cz * 0.5)))
            b2 = sg.add_v(ax + Vector((math.cos(az), math.sin(az), 0)) * rr + Vector((0, 0, cz * 1.0)))
            sg.f.append((a, b2, b))
            sg.f.append((b, b2, c))
        # the dark base where the bark goes black
        sg_obj = sg.emit(next_name("trunk", "scar"), M_SCAR(), smooth=False)
    if crown:
        fg = Geo()
        cb = max(g0 + h * 0.62, frame_top(d) + 0.2)
        for k in range(4):
            z = cb + (g0 + h - cb) * (k + 0.5) / 4
            tt = (z - base.z) / (top.z - base.z)
            ax = base.lerp(top, tt)
            az = rng.random() * 2 * math.pi
            off = Vector((math.cos(az), math.sin(az), 0)) * rng.uniform(0.2, 0.6)
            cr = rng.uniform(0.6, 0.95) * (1.0 - 0.3 * k / 4)
            fg.blob(ax + off, (cr, cr, cr * 1.25), ICO1 if d < 25 else LOW, 0.25, rng.random() * 50)
        fg.emit(next_name("foliage", "aspen"), M_ASPLEAF())
    return dict(x=x, y=y, g=g0, r=r, h=h, base=base, top=top)


# ---------------------------------------------------------------- rocks, log, shrubs
def boulder(s, d, r, squash=0.6, sink=0.35, subdiv=2, stretch=1.2, az=0.0):
    x, y = sd(s, d)
    g0 = ground_at(x, y)
    g = Geo()
    tmpl = ICO2 if subdiv == 2 else ICO1
    base = len(g.v)
    seed = rng.random() * 40
    ca, sa = math.cos(az), math.sin(az)
    for p in tmpl[0]:
        q = Vector(p)
        n = noise.noise(q * 1.3 + Vector((seed, 0, 0)))
        # granite: rounded, with a few flattened faces
        k = 1.0 + 0.22 * n
        if q.z > 0.55:
            k *= 0.92
        lx, ly, lz = q.x * r * stretch * k, q.y * r * k, q.z * r * squash * k
        g.v.append(Vector((x + lx * ca - ly * sa, y + lx * sa + ly * ca, g0 + lz + r * squash * (1 - sink) - r * squash * 0.5)))
    for f in tmpl[1]:
        g.f.append(tuple(base + i for i in f))
    ob = g.emit(next_name("rock"), M_GRANITE())
    top = g0 + r * squash * (1 - sink) + r * squash * 0.5
    return dict(x=x, y=y, g=g0, r=r, top=top, obj=ob)


def fallen_log(s, d, length, r, az):
    x, y = sd(s, d)
    g0 = ground_at(x, y)
    dr = Vector((math.cos(az), math.sin(az), 0))
    c = Vector((x, y, 0))
    pts, radii = [], []
    N = 9
    for i in range(N + 1):
        t = i / N
        p = c + dr * (length * (t - 0.5))
        p.z = ground_at(p.x, p.y) + r * 0.72
        pts.append(p)
        radii.append(r * (1.12 - 0.3 * t))
    g = Geo()
    g.tube(pts, radii, 10, cap_top=True, cap_bottom=True,
           wobble=lambda i, th, p: 1.0 + 0.05 * noise.noise(Vector((th * 2, p.x, p.y))))
    # two broken branch stubs
    for t, az2, up in ((0.3, az + 1.9, 0.5), (0.7, az - 1.6, 0.8)):
        p = pts[int(t * N)]
        d2 = Vector((math.cos(az2), math.sin(az2), up)).normalized()
        g.tube([p, p + d2 * (r + 0.32)], [0.045, 0.03], 5, cap_top=True)
    ob = g.emit(next_name("prop", "log"), M_LOG())
    return dict(x=x, y=y, g=g0, centre=Vector((x, y, g0)), obj=ob, dir=dr, length=length)


def shrub(s, d, r, n=4):
    x, y = sd(s, d)
    g = Geo()
    for k in range(n):
        az = rng.random() * 2 * math.pi
        o = Vector((math.cos(az), math.sin(az), 0)) * rng.uniform(0, r * 0.8)
        cr = r * rng.uniform(0.55, 0.85)
        px, py = x + o.x, y + o.y
        g.blob(Vector((px, py, ground_at(px, py) + cr * 0.7)), (cr, cr, cr * 0.8), ICO1, 0.3, rng.random() * 50)
    return g.emit(next_name("foliage"), M_OAK())


KEEP_CLEAR = []   # (blender (x, y), radius) where no grass grows


def grass(bands):
    """Sparse tufts in the meadow, as loose edges: each blade a three-point stroke."""
    out = []
    for (d0, d1, n) in bands:
        g = Geo()
        k = 0
        tries = 0
        while k < n and tries < n * 20:
            tries += 1
            s = rng.uniform(-0.05, 1.05)
            d = rng.uniform(d0, d1)
            x, y = sd(s, d)
            # keep clear of tree feet, the log, the dig rock and the bear's two spots
            if any((Vector((x, y)) - Vector((t["x"], t["y"]))).length < t["r"] + 0.35 for t in TREES.values()):
                continue
            if any((Vector((x, y)) - Vector(c)).length < rad for c, rad in KEEP_CLEAR):
                continue
            k += 1
            gz = ground_at(x, y)
            blades = rng.randint(5, 9)
            tall = rng.uniform(0.22, 0.45) * min(1.0, 0.45 + d / 9.0)
            for b in range(blades):
                a = rng.random() * 2 * math.pi
                o = Vector((math.cos(a), math.sin(a), 0)) * rng.uniform(0, 0.06)
                lean = Vector((math.cos(a), math.sin(a), 0)) * rng.uniform(0.04, 0.16)
                hh = tall * rng.uniform(0.6, 1.0)
                p0 = Vector((x, y, gz - 0.02)) + o
                p1 = p0 + lean * 0.4 + Vector((0, 0, hh * 0.55))
                p2 = p0 + lean * 1.3 + Vector((0, 0, hh * (0.92 if lean.length < 0.12 else 0.8)))
                g.line([p0, p1, p2])
            # now and then a seed stalk standing over the tuft
            if rng.random() < 0.35:
                p0 = Vector((x, y, gz))
                g.line([p0, p0 + Vector((rng.uniform(-0.04, 0.04), rng.uniform(-0.04, 0.04), tall * 1.6))])
        out.append(g.emit(next_name("grass"), M_GRASS()))
    return out


def bear_bag_and_cable(tA, tB, bag_x):
    """The cable between two pines (loose edges, sagging to a V where the bag hangs) and the bag."""
    zA = tA["g"] + 4.55
    zB = tB["g"] + 4.5
    a_ax = axis_point(tA, zA)
    b_ax = axis_point(tB, zB)
    span = b_ax - a_ax
    span_dir = Vector((span.x, span.y, 0)).normalized()
    a = a_ax + span_dir * trunk_radius_at(tA, zA)
    b = b_ax - span_dir * trunk_radius_at(tB, zB)
    tb = (bag_x - a.x) / (b.x - a.x)
    hang = a.lerp(b, tb)
    hang.z -= 0.34                   # the bag's weight pulls the cable into a shallow V
    cg = Geo()
    pts = []
    N = 24
    for i in range(N + 1):
        t = i / N
        if t <= tb:
            p = a.lerp(hang, t / tb)
            p.z -= 0.05 * math.sin(math.pi * t / tb)
        else:
            p = hang.lerp(b, (t - tb) / (1 - tb))
            p.z -= 0.05 * math.sin(math.pi * (t - tb) / (1 - tb))
        pts.append(p)
    cg.line(pts)
    # the cable's wraps round each trunk
    for tt, z, ax in ((tA, zA, a_ax), (tB, zB, b_ax)):
        rr = trunk_radius_at(tt, z) + 0.01
        ring = [ax + Vector((math.cos(2 * math.pi * k / 12) * rr, math.sin(2 * math.pi * k / 12) * rr, 0.012 * k / 12))
                for k in range(13)]
        cg.line(ring)
    # the bag's cord from the cable down to the cinch
    bag_top = hang + Vector((0, 0, -0.42))
    cg.line([hang, hang + Vector((0, 0, -0.2)), bag_top])
    cable = cg.emit(next_name("prop"), M_CABLE())
    # the bag: a stuff sack, cinched at the top, round at the bottom
    bg = Geo()
    prof = [(0.0, 0.02), (-0.035, 0.035), (-0.08, 0.12), (-0.15, 0.175), (-0.24, 0.195), (-0.34, 0.2),
            (-0.44, 0.195), (-0.52, 0.17), (-0.58, 0.12), (-0.615, 0.06), (-0.625, 0.0)]
    pts = [bag_top + Vector((0, 0, dz)) for dz, _ in prof]
    rad = [max(rr, 0.004) for _, rr in prof]
    bg.tube(pts, rad, 12, cap_top=True, cap_bottom=True,
            wobble=lambda i, th, p: 1.0 + 0.06 * math.sin(th * 3 + i))
    bag = bg.emit(next_name("prop"), M_BAG())
    bag_centre = bag_top + Vector((0, 0, -0.32))
    return dict(cable=cable, bag=bag, a=a, b=b, hang=hang, bag_centre=bag_centre, cable_pts=pts)


# ---------------------------------------------------------------- the scene
def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = 'METRIC'
    sc.unit_settings.scale_length = 1.0
    sc.render.resolution_x, sc.render.resolution_y = 1600, 1000

    build_terrain()
    build_ridge()
    build_tooth()

    # ponderosas: (key, s, d, r, h, sides, near)
    P = [
        ("A", 0.145, 8.6, 0.26, 22.0, 20, True),       # left cable pine, framing; the bear's scratching tree
        ("B", 0.845, 8.2, 0.28, 23.0, 20, True),       # right cable pine, framing; the squirrel's trunk
        ("M1", 0.45, 14.0, 0.22, 20.0, 12, False),    # thin dark trunks in the middle distance
        ("M2", 0.585, 15.5, 0.22, 21.0, 12, False),
        ("F3", 0.97, 23.0, 0.30, 22.0, 10, False),
        ("F7", 0.80, 34.0, 0.32, 24.0, 8, False),
        ("F9", 0.16, 38.0, 0.32, 25.0, 8, False),
    ]
    for key, s, d, r, h, sides, near in P:
        ponderosa(key, s, d, r, h, sides=sides, near=near,
                  crown_base=crown_above_frame(s, d, h),
                  lean=(rng.uniform(-0.008, 0.008), rng.uniform(-0.008, 0.008)),
                  clumps=12 if d < 25 else 8, low=d >= 25)

    twig_lines = Geo()
    perches = []
    # dead lower branches on the cable pines: perches for the jay, a branch for the squirrel to start on
    A, B = TREES["A"], TREES["B"]
    sA, tipA = side_branch(A, A["g"] + 3.05, math.radians(8), 1.05, 0.18, 0.045, twigs=2, lines=twig_lines)
    perches.append((sA, tipA, 0.04))
    sB, tipB = side_branch(B, B["g"] + 2.85, math.radians(172), 1.1, 0.12, 0.05, twigs=3, lines=twig_lines)
    perches.append((sB, tipB, 0.045))
    # a few stubs on the near trunks
    for key in ("A", "B"):
        t = TREES[key]
        for k in range(3):
            z = t["g"] + rng.uniform(1.8, 5.5)
            az = rng.uniform(0, 2 * math.pi)
            side_branch(t, z, az, rng.uniform(0.25, 0.5), rng.uniform(-0.1, 0.3), 0.035, twigs=1, lines=twig_lines)
    for key, *_ in P:
        finish_tree(key)

    # the snag at the upper left: a dead ponderosa, broken at 8.5 m, grey, with bare branches into the frame
    S = ponderosa("S", 0.25, 9.6, 0.21, 8.6, sides=12, near=True, crown_base=2.0, clumps=0)
    S["fg"] = Geo()
    for (z, az, L, up) in ((2.9, 0.15, 1.15, 0.35), (3.55, -0.25, 1.4, 0.2), (4.25, 0.35, 1.0, 0.45),
                           (5.0, 2.6, 0.9, 0.3), (5.8, -0.6, 0.8, 0.5), (6.6, 2.0, 0.7, 0.4)):
        s0, tip = side_branch(S, S["g"] + z, az, L, up, 0.05, twigs=3, lines=twig_lines)
        if z < 5.0:
            perches.append((s0, tip, 0.04))
    finish_tree("S", M_SNAG(), "prop", "snag")
    twig_obj = twig_lines.emit(next_name("trunk"), M_SNAG())

    # the aspen stand, right of the meadow, and a few stems on the left
    aspens = []
    for (s, d, r, h) in ((0.69, 15.0, 0.11, 12.5), (0.735, 17.5, 0.09, 11.5), (0.755, 13.5, 0.12, 13.0),
                         (0.71, 20.0, 0.10, 12.0), (0.31, 17.0, 0.10, 12.0)):
        aspens.append(aspen(s, d, r, h, scars=d < 20,
                            lean=(rng.uniform(-0.012, 0.012), rng.uniform(-0.01, 0.01))))

    # granite boulders: the dig rock in the meadow, a few by the pines, an outcrop on the far left
    dig_rock = boulder(0.715, 5.1, 0.36, squash=0.62, sink=0.3, az=0.4)
    boulder(0.66, 5.6, 0.16, squash=0.6, sink=0.35, subdiv=1)
    boulder(0.86, 7.3, 0.28, squash=0.55, sink=0.35, az=1.2)
    boulder(0.28, 12.0, 0.45, squash=0.5, sink=0.4, subdiv=1, az=0.2)
    boulder(0.09, 9.0, 0.4, squash=0.55, sink=0.4, subdiv=1, az=-0.3)
    boulder(0.55, 16.0, 0.35, squash=0.5, sink=0.4, subdiv=1)

    # the log the bear flips for ants
    log = fallen_log(0.215, 5.4, 1.9, 0.17, math.radians(-28))

    # Gambel oak scrub at the meadow's edge
    shrub(0.06, 11.0, 0.85, 5)

    KEEP_CLEAR.extend([(sd(0.37, 4.0), 1.0), (sd(0.36, 2.9), 0.8), (sd(0.57, 8.0), 0.9), ((log["x"], log["y"]), 1.3),
                       ((dig_rock["x"], dig_rock["y"]), 0.7)])
    grass([(2.4, 5.0, 8), (5.0, 9.0, 14), (9.0, 15.0, 12)])

    bag_x = sd(0.60, 8.4)[0]
    bb = bear_bag_and_cable(A, B, bag_x)
    # the cable near the bag, where the jay lands to inspect it
    cp = bb["cable_pts"]
    perches.append((bb["hang"] + (bb["a"] - bb["hang"]).normalized() * 0.75, bb["hang"] + (bb["a"] - bb["hang"]).normalized() * 0.12, 0.008))
    # the log's top, for the jay on the ground
    lc = log["centre"]
    perches.append((lc - log["dir"] * 0.8 + Vector((0, 0, 0.32)), lc + log["dir"] * 0.6 + Vector((0, 0, 0.30)), 0.15))

    # ------------------------------------------------ landmarks
    def gpt(s, d, up=0.0):
        x, y = sd(s, d)
        return Vector((x, y, ground_at(x, y) + up))

    # trunks for the squirrel: base on the ground to where the crown begins (or the snag's top)
    ti = 0
    for key in ("B", "A", "M1", "M2", "S"):
        t = TREES[key]
        a = Vector((t["x"], t["y"], t["g"]))
        top_z = t["cb"] if key != "S" else t["g"] + 7.8
        b = axis_point(t, top_z)
        segment(f"lm.trunk.{ti}", a, b, trunk_radius_at(t, t["g"] + 1.5))
        ti += 1
    for k, (pa, pb, rad) in enumerate(perches):
        segment(f"lm.perch.{k}", pa, pb, rad)

    mark("lm.start.ground", gpt(0.45, 7.5))
    mark("lm.start.trees", (perches[1][0] + perches[1][1]) / 2)
    mark("lm.start.air", gpt(0.32, 9.4, 4.0))

    mark("lm.dig.0", Vector((log["x"], log["y"], log["g"])), (1.1, 0.45), 0.35)
    mark("lm.dig.1", Vector((dig_rock["x"], dig_rock["y"], dig_rock["g"])), (0.45, 0.4), dig_rock["top"] - dig_rock["g"])

    # ground caches where the jay and the squirrel bury seeds: dig spots too
    mark("lm.dig.2", gpt(0.19, 7.2), (0.35, 0.35), 0.05)       # needle litter at the foot of pine A
    mark("lm.dig.3", gpt(0.29, 10.0), (0.3, 0.3), 0.05)        # at the foot of the snag
    # the one thing hung up out of reach: the bear bag
    mark("lm.cache.0", bb["bag_centre"], (0.17, 0.17), bb["bag_centre"].z - ground_at(bb["bag_centre"].x, bb["bag_centre"].y))

    # the ponderosa the bear rubs its back on (pine A), on the side that faces the meadow
    # a point, its scale (radius, half height, radius): the rub covers the trunk from the ground to 1.3 m
    sa = Vector((A["x"], A["y"], A["g"] + 0.65))
    mark("lm.scratch.0", sa, (A["r"] + 0.05, A["r"] + 0.05), 0.65)
    mid1 = TREES["M1"]
    mark("lm.scratch.1", Vector((mid1["x"], mid1["y"], mid1["g"] + 0.65)), (mid1["r"] + 0.05, mid1["r"] + 0.05), 0.65)

    # lookouts: 0 is the close spot where the bear turns and looks at you, 1 is under the bag where it rears
    mark("lm.lookout.0", gpt(0.37, 4.0), (0.45, 0.35), 0.4)
    under = Vector((bb["bag_centre"].x - 0.25, bb["bag_centre"].y - 0.45, 0))
    under.z = ground_at(under.x, under.y)
    mark("lm.lookout.1", under, (0.4, 0.35), 0.4)

    # ------------------------------------------------ camera and sun
    cd = bpy.data.cameras.new("camera.hero")
    cd.type = 'PERSP'
    cd.lens_unit = 'FOV'
    cd.sensor_fit = 'VERTICAL'
    cd.angle_y = FOV_V
    cd.clip_start = 0.1
    cd.clip_end = 600.0
    cam = bpy.data.objects.new("camera.hero", cd)
    sc.collection.objects.link(cam)
    cam.location = EYE
    cam.rotation_euler = (math.radians(90) + PITCH, 0.0, 0.0)
    sc.camera = cam

    ld = bpy.data.lights.new("sun", 'SUN')
    ld.energy = 4.0
    ld.angle = math.radians(1.0)
    sun = bpy.data.objects.new("sun", ld)
    sc.collection.objects.link(sun)
    # midday in summer, facing east to the Tooth: the sun stands high in the south (right), a little behind the eye
    toward = Vector((0.36, -0.22, 0.91)).normalized()
    sun.rotation_euler = Vector((0, 0, 1)).rotation_difference(toward).to_euler()
    sun.location = EYE + toward * 10

    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)

    # report
    tris = 0
    for o in sc.objects:
        if o.type == 'MESH':
            me = o.data
            me.calc_loop_triangles()
            tris += len(me.loop_triangles)
    print("BUILD objects", len(sc.objects), "triangles", tris)
    for name, a, b, c in LANDMARKS:
        print("LM", name, tuple(round(v, 2) for v in a), b if not isinstance(b, Vector) else tuple(round(v, 2) for v in b), c)


build()
