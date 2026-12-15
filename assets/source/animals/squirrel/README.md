# Abert's squirrel build

Built from nothing in Blender: no downloaded model or texture. The form is a set of signed distance fields
(`shape.py`), meshed with surface nets, and the colour and mask are painted per texel from analytic fields.

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `build_mesh.py`: mesh the fields, smooth, decimate to about 5,600 triangles (mirror-symmetric). Cut each part
   border along the line where that part's field equals the nearest other part's field. Cut the jaw free along the
   lip and hinge planes and cap both mouth holes. Make UVs (the face is its own spherical-projection island). Paint
   the colour and the mask. Writes `work/mesh.blend`, `work/squirrel_base.png`, `work/squirrel_mask.png`.
2. `build_rig.py`: armature from `spec.py` (33 deform joints, IK targets and poles as controls), skin weights,
   split into the contract's parts, and the ear tufts as loose edges (`ear.L.thread`, `ear.R.thread`).
   Writes `work/rig.blend`.
3. `anim.py`: the 15 clips, and `prop.cone` (a ponderosa cone, 7.6 cm, 416 triangles, skinned 100% to `leg.FL.3`,
   modelled crosswise in the paws in the sit.idle pose). Writes `work/anim.blend`.
4. `export.py`: writes `assets/export/animals/squirrel.glb` and `squirrel_mask.png`.
5. `preview.py -- squirrel sit.idle:1 climb:0.3 alarm:0.5`: previews in `assets/previews/`. It runs
   `../preview_animal.py` with `prop.cone` hidden in the rest stills and the framing box, and shown in sit clips.

Modules: `spec.py` (bones, joints, face points, plain Python), `shape.py` (fields and mesher, numpy only),
`mask_fields.py` (mask and colour per surface point).

Checks and looks:
- `check_clips.py`, run on `work/anim.blend`: IK reach, the lowest toe and skin point, the worst edge stretch, and
  whether the first and last frames match, per clip. The last output is in `work/check_clips.txt`.
- `sheet.py -- <out.png> <side|q3|front> [clips]`: contact sheets of the clips, run on `work/anim.blend`.
- `look.py -- <outdir>`: parts, colour and mask views, run on `work/mesh.blend`.
- `look_tufts.py -- <outdir>`: the exported .glb with the tuft lines drawn as thin tubes, plus scene-size renders.

Weights: inverse distance to the bones each part may follow, in units of each bone's girth (power 4), smoothed
over the mesh, at most 4 per vertex. They are set before the split into parts, so a vertex on a part border has
the same weights in both parts. The only exception is the jaw seam, which is split on purpose and closed by caps.

`climb` is authored in the body's own frame. The trunk is the ground plane (z = 0 is the bark), so the engine turns
the whole animal onto the trunk: nose up to climb, nose down to come down.
