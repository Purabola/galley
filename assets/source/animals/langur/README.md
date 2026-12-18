# Langur build

Built procedurally in Blender: no downloaded model or texture. Run in order with
`/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `build_shape.py`: the body as one signed distance field (`sdf.py`, primitives in `spec.GROUPS`), sampled on a
   3 mm grid and meshed by OpenVDB. `work/shape.blend` (add `-- <dir>` for grey check views)
2. `build_mesh.py`: decimate to about 5,600 triangles, cut the jaw free with closed mouth caps, cut the part borders
   along planes, UVs (the face and the mouth caps are islands of their own), then paint colour and mask texel by
   texel from `mask_fields.py`. `work/mesh.blend`, `work/langur_base.png`, `work/langur_mask.png`
3. `build_rig.py`: armature from `spec.py`, skin weights (bone heat on a welded, scaled-up copy, then clean-up and
   smoothing at the groin, armpits and throat),
   split into the contract's parts, brow hairs as `head.thread`. `work/rig.blend`
4. `anim.py` writes 17 clips to `work/anim.blend`. Use `-- poses <dir>` to render key poses only.
5. `export.py`: `assets/export/animals/langur.glb` and `langur_mask.png`
6. `../preview_animal.py -- langur perch.idle:1 alarm:0.5 leap:0.3`: previews in `assets/previews/`

Checks: `check_clips.py` (run on `work/anim.blend`: root still, IK reach, lowest tip and body point, worst edge
stretch per clip), `verify_glb.py` (plain Python with numpy, e.g. Blender's own
`Contents/Resources/5.3/python/bin/python3.13`: parts, triangles, joints, shared border weights, clip extras,
embedded mask, mask values and blue region counts). Looks: `look.py` (textured and part-coloured views of a work
file), `sheet.py` (contact sheets of clips).

`spec.py` holds everything measured: bones, shape primitives, face points. The head and its parts are given in
"head space" and scaled by `HEAD_SCALE` (1.3) about the head joint: the scenes draw the langur at 2x and the face must
read.

Frames of reference for the clips off the ground (also in `anim.py`):
- `perch.idle`, `groom`, `alarm.perch`: a branch running left-right (glTF X), its top at the origin, about 5 cm in
  radius, the langur facing across it (confirmed by the engine). The rump sits on the top, the feet curl round the
  front of the branch, the tail hangs straight down behind it. `alarm.perch` starts and ends on perch.idle's first
  frame: lean onto the hands, tail up, three bounces with a bark (mouth open) at each, settle back.
- `climb`: in the body's own frame with the trunk as the ground plane (z = 0, glTF y = 0), facing up the trunk
  (glTF +Z); the engine pitches the animal onto the trunk (docs/ASSETS.md). Body low to the bark, hands and feet
  wide, tail trailing. `speed` (0.6 m/s) is along the trunk.
- `leap`: one jump in place; the body stays over the origin and the engine carries it along the arc.
- `swing` lasts 5.6 seconds. The hands grip the crown of the sal branch 14 cm to each side of the seat in model space.
  The wrists rotate, the hips pass behind the limb and the tail follows the hips with a delay along its length.
  The clip starts and ends on the first frame of `perch.idle`. The engine holds the origin at the seat and turns
  the langur across the branch before the hands take its weight.
- `alarm`: on all fours on the ground (feet at the origin's height), three bounces, a bark with the mouth open at
  each, tail up in a high loop. Loops. `alarm.perch` is the same call on the branch.

## Motion checks

The langur swings once per visit to a suitable limb. It waits for the large walker to leave and checks clearance
under the branch. In the default morning scene with seed `0x5EED0001`, it gives the first alarm near 6 seconds
and swings near 59 seconds. Other scenes can have different timing. The `langur branch swing` test in
`wild-check` measures grip drift after the scene applies the body transform. It also checks the hip arc and return.

To render the swing after a release build, run this command from the repository root.

```
.build/release/galley-render --scene jungle --hour 9 --cell 4 --time 58 --frames 480 --fps 60 --gpu --out frames/langur/swing60
```
