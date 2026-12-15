"""Checks of the exported langur.glb, outside Blender (any python3 with numpy, e.g. Blender's own):
parts and their order, triangle and joint counts, at most 4 joints a vertex, identical weights on shared part-border
vertices, clip names and extras, the embedded mask, and the mask's values and regions.
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 verify_glb.py"""
import os, sys, json, struct, zlib
import numpy as np


def png(data):
    """8-bit, non-interlaced PNG to an array (h, w, channels), plus (bit depth, colour type)."""
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    off = 8; idat = b""
    while off < len(data):
        n, t = struct.unpack(">I4s", data[off:off + 8]); body = data[off + 8:off + 8 + n]; off += 12 + n
        if t == b"IHDR":
            w, h, depth, ctype, _, _, lace = struct.unpack(">IIBBBBB", body)
        elif t == b"IDAT":
            idat += body
    assert depth == 8 and lace == 0, (depth, lace)
    ch = {0: 1, 2: 3, 4: 2, 6: 4}[ctype]
    raw = np.frombuffer(zlib.decompress(idat), np.uint8).reshape(h, 1 + w * ch)
    out = np.zeros((h, w * ch), np.int32); prev = np.zeros(w * ch, np.int32)
    for y in range(h):
        f = raw[y, 0]; line = raw[y, 1:].astype(np.int32)
        if f == 0:
            cur = line
        elif f == 2:
            cur = (line + prev) & 255
        else:
            cur = np.zeros_like(line)
            for x in range(w * ch):
                a = cur[x - ch] if x >= ch else 0; b = prev[x]; c = prev[x - ch] if x >= ch else 0
                if f == 1:
                    pr = a
                elif f == 3:
                    pr = (a + b) // 2
                else:
                    pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                    pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                cur[x] = (line[x] + pr) & 255
        out[y] = cur; prev = cur
    return out.reshape(h, w, ch).astype(np.uint8), (depth, ctype)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))
sys.path.insert(0, os.path.join(ROOT, "assets/source/lib"))
import glb_tool
path = os.path.join(ROOT, "assets/export/animals/langur.glb")
doc, bn = glb_tool.read(path)
CT = {5126: np.float32, 5123: np.uint16, 5121: np.uint8, 5125: np.uint32}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def acc(i):
    a = doc["accessors"][i]; bv = doc["bufferViews"][a["bufferView"]]
    dt = np.dtype(CT[a["componentType"]]); n = NC[a["type"]]
    stride = bv.get("byteStride", dt.itemsize * n)
    off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    raw = np.frombuffer(bn, np.uint8, count=stride * (a["count"] - 1) + dt.itemsize * n, offset=off)
    out = np.lib.stride_tricks.as_strided(raw.view(np.uint8), (a["count"], dt.itemsize * n), (stride, 1)).copy().view(dt)
    if a.get("normalized"):
        out = out.astype(np.float32) / np.iinfo(dt).max
    return out.reshape(a["count"], n)


ok = True
root = doc["scenes"][doc.get("scene", 0)]["nodes"]
print("root nodes", [doc["nodes"][i].get("name") for i in root], [doc["nodes"][i].get("extras") for i in root])
tris = 0
skin = doc["skins"][0]
jn = [doc["nodes"][j]["name"] for j in skin["joints"]]
print("joints", len(jn), "required present:", all(n in jn for n in ("root", "neck", "head")), any(n.startswith("spine.") for n in jn), any(n.startswith("tail.") for n in jn))
verts = {}
for ni, n in enumerate(doc["nodes"]):
    if "mesh" not in n:
        continue
    m = doc["meshes"][n["mesh"]]
    for p in m["primitives"]:
        mode = p.get("mode", 4)
        if mode == 4:
            tris += doc["accessors"][p["indices"]]["count"] // 3
        if mode != 4:
            continue
        pos = acc(p["attributes"]["POSITION"]); J = acc(p["attributes"]["JOINTS_0"]); W = acc(p["attributes"]["WEIGHTS_0"])
        if "JOINTS_1" in p["attributes"]:
            print("  more than 4 joints on", n["name"]); ok = False
        for k in range(len(pos)):
            key = tuple(np.round(pos[k], 5))
            w = {jn[skin and int(J[k, c])]: round(float(W[k, c]), 3) for c in range(4) if W[k, c] > 1e-3}
            verts.setdefault(key, []).append((n["name"], w))
print("triangles", tris)
bad = {}; shared = 0
for key, lst in verts.items():
    parts = {a for a, _ in lst}
    if len(parts) > 1:
        shared += 1
        ws = [w for _, w in lst]
        if any(set(w) != set(ws[0]) or any(abs(w[j] - ws[0][j]) > 0.01 for j in w) for w in ws[1:]):
            k = tuple(sorted(parts)); bad[k] = bad.get(k, 0) + 1
            if bad[k] == 1:
                print("  differs", k, key, lst)
# the mouth is cut on purpose: the jaw and the head meet there but are not joined (the caps close each side)
print("shared border positions", shared, "with differing weights", bad)
print("clips")
for a in doc["animations"]:
    print("  ", a["name"], a.get("extras"))
mi = [i for i, im in enumerate(doc["images"]) if im.get("name") == "langur_mask"]
print("images", [im.get("name") for im in doc["images"]], "materials", [(m["name"], m.get("extras")) for m in doc["materials"]])
im = doc["images"][mi[0]]; bv = doc["bufferViews"][im["bufferView"]]
data = bn[bv.get("byteOffset", 0): bv.get("byteOffset", 0) + bv["byteLength"]]
M, fmt = png(data)
same = data == open(os.path.join(ROOT, "assets/export/animals/langur_mask.png"), "rb").read()
print("mask size", M.shape, "bit depth/colour type", fmt, "same bytes as the PNG beside the glb", same)
for c, name in ((0, "red"), (1, "green"), (2, "blue")):
    print(" ", name, "values", sorted(set(np.unique(M[..., c]).tolist())))


def regions(mask):
    seen = np.zeros_like(mask, bool); out = []
    ys, xs = np.nonzero(mask)
    for y0, x0 in zip(ys, xs):
        if seen[y0, x0]:
            continue
        st = [(y0, x0)]; seen[y0, x0] = True; n = 0
        while st:
            y, x = st.pop(); n += 1
            for yy, xx in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if 0 <= yy < mask.shape[0] and 0 <= xx < mask.shape[1] and mask[yy, xx] and not seen[yy, xx]:
                    seen[yy, xx] = True; st.append((yy, xx))
        out.append(n)
    return sorted(out, reverse=True)


for v, name in ((255, "eye"), (170, "nose"), (85, "mouth")):
    r = regions(M[..., 2] == v)
    print("  blue", v, name, "regions", len(r), r)
base = [i for i, im in enumerate(doc["images"]) if im.get("name") == "langur_base"]
bvb = doc["bufferViews"][doc["images"][base[0]]["bufferView"]]
bdata = bn[bvb.get("byteOffset", 0): bvb.get("byteOffset", 0) + bvb["byteLength"]]
print("baseColor", doc["images"][base[0]].get("mimeType"), "size", struct.unpack(">II", bdata[16:24]) if bdata[:4] == b"\x89PNG" else "?")
