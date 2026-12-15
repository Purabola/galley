#!/usr/bin/env python3
"""Split Blender multilayer EXR render passes into raw float32 files plus a JSON header.

Run with Blender's Python (it bundles OpenImageIO and numpy):

    /Applications/Blender.app/Contents/MacOS/Blender -b --python tools/split_passes.py -- <input.exr|folder> <output dir>

`input` is one EXR frame or a folder of `*.exr` frames. For each frame this writes, into the output folder:

    0001.json              the header: frame, width, height and the passes with their files and channel counts
    0001.depth.f32         Depth, 1 channel
    0001.normal.f32        Normal, 3 channels (x y z, world space as Blender renders it)
    0001.indexob.f32       Object Index (the object's pass index), 1 channel
    0001.diffcol.f32       Diffuse Color (albedo), 3 channels
    0001.diffdir.f32       Diffuse Direct (lighting), 3 channels
    0001.galley_mask.f32   the AOV galley_mask, 3 channels, only when the EXR has it

Every `.f32` file is little-endian float32, row-major, row 0 at the top of the picture, channels interleaved per
pixel. The pass files needed by the engine are Depth, Normal, IndexOB, DiffCol and DiffDir; `galley_mask` is optional.
"""

import json
import os
import re
import sys


def _import_oiio():
    try:
        import OpenImageIO as oiio  # type: ignore
        return oiio
    except Exception as exc:  # pragma: no cover - depends on the Python Blender provides
        raise RuntimeError(
            "OpenImageIO is not available in this Python. Run this script with Blender's Python: "
            "/Applications/Blender.app/Contents/MacOS/Blender -b --python tools/split_passes.py -- in out"
        ) from exc


# header pass name -> (file suffix, channel count)
PASS_ORDER = [
    ("Depth", "depth", 1),
    ("Normal", "normal", 3),
    ("IndexOB", "indexob", 1),
    ("DiffCol", "diffcol", 3),
    ("DiffDir", "diffdir", 3),
    ("galley_mask", "galley_mask", 3),
]
REQUIRED = ["Depth", "Normal", "IndexOB", "DiffCol", "DiffDir"]

_COMPONENTS = {"R", "G", "B", "A", "X", "Y", "Z", "V", "W"}


def _classify(prefix):
    """The canonical pass a channel prefix belongs to, or None for passes we do not keep."""
    s = prefix.lower().replace("-", " ")
    if "galley_mask" in s or "galley mask" in s:
        return "galley_mask"
    if "depth" in s:
        return "Depth"
    if "normal" in s:
        return "Normal"
    if "indexob" in s or "object index" in s or "object_index" in s or "objectindex" in s:
        return "IndexOB"
    if "diffcol" in s or "diffuse color" in s or "diffuse_color" in s:
        return "DiffCol"
    if "diffdir" in s or "diffuse direct" in s or "diffuse_direct" in s:
        return "DiffDir"
    return None


def _split_channel(name):
    """`ViewLayer.Depth.Z` -> ('ViewLayer.Depth', 'Z'); `Depth` -> ('Depth', 'V')."""
    tokens = name.split(".")
    if len(tokens) > 1 and tokens[-1].upper() in _COMPONENTS:
        return ".".join(tokens[:-1]), tokens[-1].upper()
    return name, "V"


def _pick_single(chans, what, path):
    """Pick one channel for a scalar pass such as Depth or Object Index."""
    for c in ("V", "Z", "R", "X"):
        if c in chans:
            return chans[c]
    if chans:
        return next(iter(chans.values()))
    raise RuntimeError("%s: pass %s has no channels" % (path, what))


def _pick_rgb(chans, what, path):
    """Pick three channels for a colour pass."""
    for names in (("R", "G", "B"), ("X", "Y", "Z")):
        if all(n in chans for n in names):
            import numpy as np  # type: ignore
            return np.stack([chans[n] for n in names], axis=-1)
    if len(chans) == 1:
        # a single value is repeated across the three channels
        import numpy as np  # type: ignore
        only = next(iter(chans.values()))
        return np.repeat(only[:, :, None], 3, axis=-1)
    raise RuntimeError("%s: pass %s needs three channels (RGB or XYZ), got %s" % (path, what, sorted(chans)))


def read_exr(path):
    """Reads one multilayer/multi-part EXR into {pass name: float32 array (h, w, channels)}."""
    oiio = _import_oiio()
    import numpy as np  # type: ignore

    inp = oiio.ImageInput.open(str(path))
    if not inp:
        raise RuntimeError("%s: cannot open EXR: %s" % (path, oiio.geterror()))
    raw = []  # (channel names, data)
    try:
        index = 0
        while True:
            spec = inp.spec()
            data = inp.read_image("float")
            if data is None:
                raise RuntimeError("%s: failed to read subimage %d: %s" % (path, index, inp.geterror()))
            arr = np.asarray(data, dtype=np.float32)
            if arr.ndim == 2:
                arr = arr[:, :, None]
            raw.append((list(spec.channelnames), arr))
            index += 1
            if not inp.seek_subimage(index, 0):
                break
    finally:
        inp.close()

    if not raw:
        raise RuntimeError("%s: EXR has no images" % path)

    height, width = raw[0][1].shape[0], raw[0][1].shape[1]
    collected = {}  # pass name -> {component: 2D array}
    for names, arr in raw:
        if arr.shape[0] != height or arr.shape[1] != width:
            raise RuntimeError("%s: subimages differ in size (%dx%d vs %dx%d)" % (
                path, width, height, arr.shape[1], arr.shape[0]))
        if arr.shape[2] != len(names):
            raise RuntimeError("%s: channel name count does not match pixel data" % path)
        for i, name in enumerate(names):
            prefix, comp = _split_channel(name)
            canonical = _classify(prefix)
            if canonical is None:
                continue
            slot = collected.setdefault(canonical, {})
            if comp not in slot:
                slot[comp] = arr[:, :, i]

    if not collected:
        raise RuntimeError("%s: no known render passes in EXR (channels: %s)" % (path, raw[0][0]))

    passes = {}
    for name in REQUIRED + ["galley_mask"]:
        chans = collected.get(name)
        if chans is None:
            if name in REQUIRED:
                raise RuntimeError("%s: EXR is missing required pass %s" % (path, name))
            continue
        if name in ("Depth", "IndexOB"):
            arr = _pick_single(chans, name, path)
            passes[name] = np.ascontiguousarray(arr, dtype=np.float32).reshape(height, width, 1)
        else:
            passes[name] = _pick_rgb(chans, name, path).astype(np.float32, copy=False)
    return passes, width, height


def _frame_stem(path, fallback_number):
    """The numeric frame number of an EXR path, from its trailing digits, else the fallback."""
    base = os.path.splitext(os.path.basename(path))[0]
    m = re.search(r"(\d+)\s*$", base)
    if m:
        return int(m.group(1))
    m = re.search(r"(\d+)", base)
    if m:
        return int(m.group(1))
    return fallback_number


def split_frame(path, out_dir, frame_number=None):
    """Splits one EXR frame into out_dir; returns the frame number written."""
    import numpy as np  # type: ignore

    passes, width, height = read_exr(path)
    number = frame_number if frame_number is not None else _frame_stem(path, 1)
    stem = "%04d" % number
    os.makedirs(out_dir, exist_ok=True)

    header_passes = {}
    for name, suffix, channels in PASS_ORDER:
        arr = passes.get(name)
        if arr is None:
            continue
        filename = "%s.%s.f32" % (stem, suffix)
        out_path = os.path.join(out_dir, filename)
        flat = np.ascontiguousarray(arr, dtype="<f4")
        if channels == 1:
            flat = np.ascontiguousarray(flat.reshape(height, width), dtype="<f4")
        else:
            flat = np.ascontiguousarray(flat.reshape(height, width, channels), dtype="<f4")
        flat.tofile(out_path)
        header_passes[name] = {"file": filename, "channels": channels}
    written_passes = len(header_passes)

    header = {
        "frame": number,
        "width": width,
        "height": height,
        "rowOrder": "top-left",
        "passes": header_passes,
    }
    header_path = os.path.join(out_dir, stem + ".json")
    with open(header_path, "w", encoding="utf-8") as f:
        json.dump(header, f, indent=1, sort_keys=True)
        f.write("\n")
    return number, written_passes


def split_paths(input_path, out_dir):
    """Splits one EXR file or every EXR in a folder into out_dir. Returns the frame numbers written."""
    input_path = os.path.abspath(input_path)
    out_dir = os.path.abspath(out_dir)
    if not os.path.exists(input_path):
        raise RuntimeError("input not found: %s" % input_path)
    if os.path.isdir(input_path):
        files = sorted(
            os.path.join(input_path, f) for f in os.listdir(input_path)
            if f.lower().endswith(".exr") and os.path.isfile(os.path.join(input_path, f))
        )
        if not files:
            raise RuntimeError("no .exr files in %s" % input_path)
    else:
        files = [input_path]

    os.makedirs(out_dir, exist_ok=True)
    used = set()
    written = []
    for i, path in enumerate(files):
        number = _frame_stem(path, i + 1)
        while number in used:
            number += 1
        used.add(number)
        _, pass_count = split_frame(path, out_dir, number)
        written.append(number)
        print("split %s -> %04d (%d passes)" % (os.path.basename(path), number, pass_count))
    return written


def _cli_args():
    argv = list(sys.argv)
    if "--" in argv:
        return argv[argv.index("--") + 1:]
    # plain `python3 split_passes.py in out`
    if argv and argv[0].endswith("split_passes.py"):
        return argv[1:]
    return argv[1:]


def main():
    args = _cli_args()
    if len(args) != 2 or args[0] in ("-h", "--help"):
        print("usage: split_passes.py <input.exr|folder> <output dir>", file=sys.stderr)
        return 2
    try:
        written = split_paths(args[0], args[1])
    except Exception as exc:
        print("split_passes.py: error: %s" % exc, file=sys.stderr)
        return 1
    print("split %d frame(s) into %s" % (len(written), os.path.abspath(args[1])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
