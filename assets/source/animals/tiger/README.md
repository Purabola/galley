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

`mask_fields.py` paints on the original rest coordinates. Each stroke in `BRUSH` has a series of stops in metres (height, position along the body, half width). The mesh keeps its UVs through the sculpt. Keep the mask in Non-Color mode. The tiger reads all three channels in a single texture lookup.

| Channel | Coat | Eye |
| --- | --- | --- |
| Red | 0–0.30 for fine strokes, above 0.5 for stripes | 0.01–0.39 from the inner to the outer corner |
| Green | 0.02–0.43 for orange fur, 0.57–0.98 for cream. Each range goes from shadow to light. | 0.02–0.98 from the upper lid to the lower lid |
| Blue | 0 for fur, 1/3 for the lip and 2/3 for the nose | 1 for the iris |

## Walk

The right hind paw lands first at phase 0. The right forepaw follows at 0.25, the left hind paw at 0.5 and the left forepaw at 0.75. Change `WALK_OFFS` in `anim.py` to adjust all walking clips and contact windows together. The foot targets stay on the ground during stance. The shoulder blades glide over the ribs while the leg solver keeps the paws in place. The engine controls the gaze and eyelids independently of the clip.

`walk.start` takes one stride from the standing prints and ends at walk phase 0. The first two lifts have their own timing because all four paws start on the ground. On short paths the tiger can enter `walk.stop` immediately at that phase. The two clips together travel 1.62 m at model scale 1. The last left steps land directly on their resting prints.

Check both the exported rig and the scene. The Blender checks measure the paw targets in the clips. The `tiger opening footwork` check in `wild-check` follows the centre of each skinned sole in the populated scene from touchdown to lift. It includes clip changes and collision corrections. A planted sole must stay within 1 cm of its first position in the ground plane.

Run these commands from the repository root after export and a release build. The three views use the same seed, camera and stride at 3024 × 1964 pixels. The concept reference is `design/mockups/jungle-first-light.png`.

```
mkdir -p frames/tiger-study
for size in 4 5 6; do
    .build/release/galley-render --scene jungle --hour 9 --time 4.5 --cell "$size" --gpu --out "frames/tiger-study/tiger-$size.png"
done
.build/release/galley-render --scene jungle --hour 9 --cell 4 --time 2 --frames 480 --fps 60 --gpu --out frames/tiger-study/stride60
.build/release/galley-render --scene jungle --hour 9 --cell 4 --footslide tiger --time 60
```
