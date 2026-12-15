"""Check the exported mask as the engine reads it (ModelCreature.maskFeatures): connected regions (4-neighbour) of
blue >= 24, each one feature of the kind of its largest blue; and where each region's UV centre lands on the rest
mesh. Also the channel values (red, green hard 0/255; blue 0/85/170/255).
Run: blender -b work/anim.blend --python verify_mask.py"""
import bpy, os
import numpy as np
HERE = os.path.dirname(bpy.data.filepath) + "/.."
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
im = bpy.data.images.load(os.path.join(ROOT, "assets/export/animals/jay_mask.png"))
im.colorspace_settings.name = "Non-Color"
W, H = im.size
px = np.round(np.array(im.pixels[:]).reshape(H, W, 4) * 255).astype(int)
for c, n in enumerate("RGB"):
    u, k = np.unique(px[..., c], return_counts=True)
    print("VALUES", n, dict(zip(u.tolist(), k.tolist())))
B = px[..., 2]
seen = np.zeros((H, W), bool); feats = []
for y0 in range(H):
    for x0 in range(W):
        if seen[y0, x0] or B[y0, x0] < 24:
            continue
        st = [(y0, x0)]; seen[y0, x0] = True; reg = []
        while st:
            y, x = st.pop(); reg.append((y, x))
            for q in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if 0 <= q[0] < H and 0 <= q[1] < W and not seen[q] and B[q] >= 24:
                    seen[q] = True; st.append(q)
        r = np.array(reg)
        feats.append((int(B[r[:, 0], r[:, 1]].max()), len(reg), (r[:, 1].mean() + 0.5) / W, (r[:, 0].mean() + 0.5) / H))
kinds = {255: "eye", 170: "nose", 85: "mouth"}
print("REGIONS", len(feats), {kinds.get(k, k): sum(1 for f in feats if f[0] == k) for k in (255, 170, 85)})


def locate(u, v):
    for o in bpy.data.objects:
        if o.type != 'MESH' or not o.data.uv_layers:
            continue
        me = o.data; uvl = me.uv_layers["UVMap"].data
        for p in me.polygons:
            t = np.array([uvl[li].uv[:] for li in p.loop_indices])
            a, b, c = t
            den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
            if abs(den) < 1e-14:
                continue
            w0 = ((b[1] - c[1]) * (u - c[0]) + (c[0] - b[0]) * (v - c[1])) / den
            w1 = ((c[1] - a[1]) * (u - c[0]) + (a[0] - c[0]) * (v - c[1])) / den
            w = np.array([w0, w1, 1 - w0 - w1])
            if (w >= -1e-6).all():
                P = sum(w[i] * np.array(me.vertices[p.vertices[i]].co[:]) for i in range(3))
                return o.name, P
    return None, None


for k, n, u, v in feats:
    part, P = locate(u, v)
    print("FEATURE", kinds.get(k, k), "texels", n, "uv", round(u, 4), round(v, 4), "->", part, None if P is None else tuple(np.round(P, 4)))
