# Tiger build

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `prep.py`: import the source glTF, weld, turn to face -Y (glTF +Z), scale to a 1.9 m body. `work/prep.blend`
2. `build_mesh.py`: stripe/pale/feature fields on a subdivided copy, decimate, cut the jaw and the part borders,
   new UVs (then a repair pass: faces with collapsed or oversized UVs are re-unwrapped), bake colour and mask. `work/mesh.blend`, `work/tiger_base.png`, `work/tiger_mask.png`
3. `build_rig.py`: armature from `spec.py`, skin weights, split into parts, whiskers. `work/rig.blend`
4. `anim.py`: the 16 in-place clips and 8 root-motion clips (`walk.start`, `walk.stop`, `walk.L`, `walk.R`,
   `turn.L90`, `turn.R90`, `turn.L180`, `turn.R180`; docs/ASSETS.md, "Clips that move the body"). `work/anim.blend`
5. `export.py`: `assets/export/animals/tiger.glb` and `tiger_mask.png`
6. `../preview_animal.py -- tiger [clip:seconds ...]`: previews in `assets/previews/`

Checks and looks: `check_root_motion.py` (root-motion clips: world speed of every planted foot, want < 2 cm/s;
IK miss; how the ends join idle / walk; the walk's paw speed against its declared `speed`), `check_clips.py` (IK reach, lowest toe, worst edge stretch per clip, run on `work/anim.blend`),
`sheet.py` (contact sheets of clips), `look_low.py`, `test_pose.py`, `refviews.py`.
`spec.py` holds the bone positions and face points, read off orthographic views of the prep mesh.
