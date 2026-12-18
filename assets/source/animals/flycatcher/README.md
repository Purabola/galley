# Flycatcher build (Indian paradise flycatcher, adult male)

Base model: "Titmouse - Animals" by Šimon Ustal (https://sketchfab.com/3d-models/titmouse-animals-6ce2b75341b94f68b9983182c63651c1),
CC-BY-4.0, a great tit, kept unchanged in `source_simonustal/`. Only its geometry is used; its texture is not.

Changes to the source (for the credit): reshaped into a paradise flycatcher (head and bill 1.2x larger, body 14 %
narrower, belly pressed up, legs a little longer), scaled to real size (bill tip to tail base 0.11 m), wings decimated (12,416 to 1,800
triangles), bill cut into upper and lower mandible with closed mouth caps, leg openings closed, a pointed crest
added, new UVs, new hand-made colour textures (white and rufous plumage) and mask, a new rig and clips, and the
two ribbon tail feathers added as loose-edge lines.

Scale: the Blender work files are built at a design scale (0.20 m body, `spec.py` lengths). `export.py` scales the
finished .glb by `spec.EXPORT_SCALE` (0.55) to real size: bill tip to tail base 0.11 m, ribbons 0.27 m beyond the
tail feathers (0.34 m from the tail base). It scales vertex positions, node translations, the inverse bind
matrices' translations and the clips' translation channels. Clip speeds are given in real-size metres in `anim.py`
(fly 3.3 m/s, hop 0.132 m/s). `check_clips.py` reports in real-size millimetres. The engine draws side heroes at 2x.

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `prep.py`: import, weld, turn to face -Y (glTF +Z), reshape, scale (design scale: bill tip to tail base 0.20 m), origin on the
   perch line under the middle of the body. `work/prep.blend`
2. `build_mesh.py`: decimate the wings, cut the jaw and the part borders, close the leg holes, add the crest, new
   UVs (the face on its own island, projected from the middle of the head), paint `paint.py`'s colours and mask
   texel by texel, check the mask's feature regions. `work/mesh.blend`, `work/flycatcher_base.png`,
   `work/flycatcher_rufous.png`, `work/flycatcher_mask.png`
3. `build_rig.py`: armature from `spec.py`, analytic skin weights, split into the parts, the ribbons
   (`tail.thread`, 2 ribbons x 4 strands), and 9 flight feathers per wing. `work/rig.blend`
4. `anim.py`: the 9 clips at 60 fps. `work/anim.blend`
5. `export.py`: `assets/export/animals/flycatcher.glb` (real size) and `flycatcher_mask.png`
6. `../preview_animal.py -- flycatcher perch.idle:1 fly:0.1 sally:0.5`: the standard previews (no ribbons: renders
   skip loose edges)
7. `preview_ribbons.py -- [clip:seconds ...]`: previews with the ribbons skinned as thin tubes (look only, never
   exported): `assets/previews/flycatcher_ribbons_*`

Checks and looks: `check_clips.py` (run as `Blender -b work/anim.blend --python check_clips.py`: IK miss, lowest
toe, lowest body point, worst edge stretch per clip), `sheet.py` (contact sheets with ribbons, same way, `-- out.png
side|q3|front|top [clips]`), `refviews.py` (orthographic reference views of a .blend).

`spec.py` holds the bone positions, cut planes and face points, read off `work/prep.blend`. `paint.py` holds the
colours and the mask as functions of the surface point.

The rufous plumage (docs/V2.md knob) is a second baseColor image embedded in the .glb as `flycatcher_rufous`; the
bird material's extras list both (`galley.variants.white/rufous.baseColor`, image indices) and the ribbon
material's extras give each variant's ribbon colour.


## Branch flights

The two non-looping clips start and end in the first pose of `perch.idle`. In
`flight.short`, the feet leave at frame 21 and touch down at frame 87. In
`flight.long`, they leave at frame 21 and touch down at frame 129. Both clips
allow 39 more frames for the wings to fold and the streamers to settle.
Keep these contact times in sync with `Flycatcher.branchFlight` in Swift.

Blender controls the shoulder, elbow and wrist, spreads the primary and
secondary feathers, and sends a delayed wave down each streamer. The scene
supplies the path, body pitch, bank and extra tail bend through the turn.
The two streamers share `tail.0` and `tail.1`, then follow `tail.2…7` and
`ribbon.R.2…7`. Rebuild from `build_rig.py` after changing the bones.
