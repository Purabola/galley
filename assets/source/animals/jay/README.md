# Steller's jay build

Base model: "Blue- Jay" by hendrikReyneke, CC-BY-4.0,
https://sketchfab.com/3d-models/blue-jay-6233ad12a9be46e496e27233b9b3b7de (in `source_hendrikReyneke/`, unchanged).

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `prep.py`: import the source, tag each face by its texture island (belly, back, head, mouth lining, wing, tail,
   leg, foot), weld, turn the head (it looks about 30 degrees to the bird's right in the source) straight ahead by
   a mirror fit. `work/prep.blend`
2. `build_shape.py`: the body shell (belly, back, head; wing flaps, tail plate, mouth lining and legs taken off, holes
   closed), head and bill enlarged 1.16x, torso narrowed to 0.84 of its width, then a signed distance field (OpenVDB)
   blurred over the old wing roots, made exactly symmetric, meshed and decimated to 3,000 triangles. The source legs
   and feet decimated to 600 triangles. Scaled to 0.30 m bill tip to tail tip, origin on the ground under the body.
   `work/shape.blend`
3. `build_mesh.py`: lower mandible cut free with closed caps, head cut from the body; new crest, folded wings and tail
   built from `spec.py`; one UV layout (the face and the bill are their own islands at twice the density); colour
   and mask evaluated per texel by `mask_fields.py`. `work/mesh.blend`, `work/jay_base.png`, `work/jay_mask.png`
4. `build_rig.py`: armature from `spec.py` (25 deform joints, IK and pole controls not exported), weights written
   from geometry, split into the parts. `work/rig.blend`
5. `anim.py`: the clips. `work/anim.blend`
6. `export.py`: `assets/export/animals/jay.glb` and `jay_mask.png`
7. `../preview_animal.py -- jay perch.idle:1 scold:0.5 fly:0.1`: previews in `assets/previews/`

Checks, run on `work/anim.blend` with `blender -b work/anim.blend --python <script>`:
`verify_mask.py` (the mask's blue regions as the engine finds them, and where each lands on the mesh),
`check_clips.py` (IK reach, lowest body point and toe, bill tip height, worst edge stretch, wing span per clip),
`sheet.py -- <out.png> <side|q3|front|top> [clips]` (contact sheets).

## What is in the file

- Parts, in order: `body`, `head`, `crest`, `jaw`, `wing.L`, `wing.R`, `leg.BL`, `leg.BR`, `tail`. The crest is its
  own part after the head, so it gets its own outline against the head and can rise without stretching the skull.
- Joints: `root`, `spine.0` (rump, hips), `spine.1` (chest), `neck`, `head`, `jaw`, `crest.0`, `crest.1`,
  `tail.0-2`, `wing.L/R.0-2`, `leg.BL/BR.0-3` (tibia, tarsus, front toes, hind toe).
- Wings are folded at rest. Opening them turns `wing.*.0` out about the shoulder and scales it 1.7 across the chord
  and 1.2 along the wing (the hand and tip bones inherit the scale), so the open wing is broad.
- Clips (30 fps, linear, in place): `idle` (loop, 6 s), `perch.idle` (loop, 6 s, toes curled, tail hanging), `fly`
  (loop, 0.9 s: two wingbeats and a short glide, speed 5 m/s), `hop` (loop, one two-footed hop of 0.12 m in 0.4 s,
  speed 0.3 m/s), `scold` (loop, 1.5 s: crest up, three calls with the bill open, body bob, tail and wing flicks,
  then a look round), `turn.L`, `turn.R` (one-shot hop-turns, 0.53 s, fades 0.1/0.15), `dig` (loop, 2.4 s: leaning
  down, three pecks into the ground, a look up).
- Mask: red is only the three bars across each folded wing and the three across the tail (the black hood is base
  colour, dark slate, not a mark); green is the pale forehead V and a pale brow over each eye; blue is the two eyes
  (255), the nostril bristles on top of the bill base (170) and the gape at the bill tip (85).
