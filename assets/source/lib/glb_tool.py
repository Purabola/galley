"""Read, patch and inspect .glb files without Blender (plain Python 3, no dependencies).

Used after Blender's glTF export to add what the exporter cannot write exactly as docs/ASSETS.md asks:
root extras (`galley.parts`), clip extras (`galley.loop`, `galley.speed`) and duplicate node names (`b`).

    python3 glb_tool.py info <file.glb>      # nodes, meshes, triangles, lines, clips, extras
"""
import json
import re
import struct
import sys

MAGIC = 0x46546C67  # "glTF"


def read(path):
    with open(path, "rb") as f:
        data = f.read()
    magic, version, length = struct.unpack_from("<III", data, 0)
    assert magic == MAGIC and version == 2, "not a glTF 2 binary"
    off = 12
    doc, binchunk = None, b""
    while off < length:
        clen, ctype = struct.unpack_from("<II", data, off)
        chunk = data[off + 8: off + 8 + clen]
        if ctype == 0x4E4F534A:  # JSON
            doc = json.loads(chunk.decode("utf-8"))
        elif ctype == 0x004E4942:  # BIN
            binchunk = chunk
        off += 8 + clen
    return doc, binchunk


def write(path, doc, binchunk):
    js = json.dumps(doc, separators=(",", ":")).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    bn = binchunk + b"\0" * ((4 - len(binchunk) % 4) % 4)
    total = 12 + 8 + len(js) + (8 + len(bn) if bn else 0)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", MAGIC, 2, total))
        f.write(struct.pack("<II", len(js), 0x4E4F534A))
        f.write(js)
        if bn:
            f.write(struct.pack("<II", len(bn), 0x004E4942))
            f.write(bn)


def galley_extras(obj, **kw):
    ex = obj.setdefault("extras", {})
    g = ex.setdefault("galley", {})
    g.update(kw)


def root_nodes(doc):
    scene = doc["scenes"][doc.get("scene", 0)]
    return scene.get("nodes", [])


def patch(path, parts=None, clips=None, rename=None, drop_extras=True):
    """parts: list of part names for the root node. clips: {name: {"loop": bool, "speed": float}}.
    rename: list of (regex, replacement) applied to node names (e.g. r"^b\\.\\d+$" -> "b")."""
    doc, bn = read(path)
    if drop_extras:
        # Blender writes every custom property as extras; keep only ours
        for key in ("nodes", "meshes", "materials", "animations", "scenes", "cameras"):
            for o in doc.get(key, []):
                ex = o.get("extras")
                if isinstance(ex, dict):
                    keep = {k: v for k, v in ex.items() if k == "galley"}
                    if keep:
                        o["extras"] = keep
                    else:
                        o.pop("extras", None)
    if parts is not None:
        for i in root_nodes(doc):
            galley_extras(doc["nodes"][i], parts=list(parts))
        galley_extras(doc["scenes"][doc.get("scene", 0)], parts=list(parts))
    if clips:
        for a in doc.get("animations", []):
            if a.get("name") in clips:
                galley_extras(a, **clips[a["name"]])
    if rename:
        for n in doc.get("nodes", []):
            for pat, rep in rename:
                if "name" in n and re.match(pat, n["name"]):
                    n["name"] = re.sub(pat, rep, n["name"])
    write(path, doc, bn)
    return doc


def info(path):
    doc, _ = read(path)
    acc = doc.get("accessors", [])
    out = {"triangles": 0, "lines": 0, "meshes": {}, "nodes": [], "clips": {}, "joints": 0}
    for m in doc.get("meshes", []):
        t = l = 0
        for p in m["primitives"]:
            mode = p.get("mode", 4)
            n = acc[p["indices"]]["count"] if "indices" in p else acc[p["attributes"]["POSITION"]]["count"]
            if mode == 4:
                t += n // 3
            elif mode == 1:
                l += n // 2
        out["meshes"][m.get("name")] = (t, l)
        out["triangles"] += t
        out["lines"] += l
    for n in doc.get("nodes", []):
        kind = "mesh" if "mesh" in n else "camera" if "camera" in n else "light" if "extensions" in n else "node"
        out["nodes"].append((n.get("name"), kind, n.get("extras")))
    for s in doc.get("skins", []):
        out["joints"] = max(out["joints"], len(s["joints"]))
    for a in doc.get("animations", []):
        mx = 0.0
        for s in a["samplers"]:
            mx = max(mx, max(acc[s["input"]].get("max", [0])))
        out["clips"][a.get("name")] = (round(mx, 3), a.get("extras"))
    return doc, out


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "info":
        doc, o = info(sys.argv[2])
        print("triangles", o["triangles"], "lines", o["lines"], "joints", o["joints"])
        for k, v in o["meshes"].items():
            print("  mesh", k, "tris", v[0], "lines", v[1])
        for n in o["nodes"]:
            print("  node", n)
        for k, v in o["clips"].items():
            print("  clip", k, v)
        sc = doc["scenes"][doc.get("scene", 0)]
        print("scene extras", sc.get("extras"))
        print("extensions", doc.get("extensionsUsed"))
    else:
        print(__doc__)
