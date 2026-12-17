# Tiger build

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `prep.py`: import the source glTF, weld, turn to face -Y (glTF +Z), scale to a 1.9 m body. `work/prep.blend`
2. `build_mesh.py`: stripe/pale/feature fields on a subdivided copy, decimate, cut the jaw and the part borders,
   new UVs (then a repair pass: faces with collapsed or oversized UVs are re-unwrapped), bake colour and mask. `work/mesh.blend`, `work/tiger_base.png`, `work/tiger_mask.png`
3. `build_rig.py` fits the armature and skin weights before sculpting the mesh. The sculpt moves shared vertices before the split into parts. The whisker roots use the same transform. Output is `work/rig.blend`.
4. `anim.py`: the 16 in-place clips and 10 root-motion clips (`walk.start`, `walk.stop`, `walk.L`, `walk.R`,
   `turn.L45`, `turn.R45`, `turn.L90`, `turn.R90`, `turn.L180`, `turn.R180`; docs/ASSETS.md, "Clips that move the body").
   In the 45-degree turns the hind feet step twice and the fore feet once. `work/anim.blend`
5. `export.py`: `assets/export/animals/tiger.glb` and `tiger_mask.png`
6. `../preview_animal.py -- tiger [clip:seconds ...]`: previews in `assets/previews/`

Every clip carries `galley.contacts` (per foot, seconds). Checks and looks: `check_contacts.py` (each clip's contacts
against the posed paws), `check_inplace_slide.py` (in-place clips: paw slide by the engine's own planted rule, each leg's
deepest joint within 0.068 m of the ground; the lowest paw), `check_root_motion.py` (root-motion clips: world speed of every planted foot, want < 2 cm/s;
IK miss; how the ends join idle / walk; the walk's paw speed against its declared `speed`), `check_clips.py` (IK reach, lowest toe, worst edge stretch per clip, run on `work/anim.blend`),
`sheet.py` (contact sheets of clips), `look_low.py`, `test_pose.py`, `refviews.py`.
`spec.py` holds the bone positions and face points, read off orthographic views of the prep mesh.

## Coat and render checks

`mask_fields.py` paints on the original rest coordinates. Each stroke in `BRUSH` has a series of stops in metres (height, position along the body, half width). The mesh keeps its UVs through the sculpt. The red channel marks stripes. Green uses 0.02–0.43 for orange fur and 0.57–0.98 for cream. The position within each band controls coat shading. Blue identifies the eyes, nose and lip. Keep the mask in Non-Color mode.

Run these commands from the repository root after export and a release build. The three views use the same seed, camera and stride at 3024 × 1964 pixels. The concept reference is `design/mockups/jungle-first-light.png`.

```
mkdir -p frames/tiger-study
for size in 4 5 6; do
    .build/release/galley-render --scene jungle --hour 9 --time 3.44 --cell "$size" --gpu --out "frames/tiger-study/tiger-$size.png"
done
.build/release/galley-render --scene jungle --hour 9 --cell 4 --time 2.5 --frames 96 --fps 30 --gpu --out frames/tiger-study/stride
```
