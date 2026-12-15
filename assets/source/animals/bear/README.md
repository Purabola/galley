# Bear build

Source: "American Black Bear" by ucdavisterc (CC-BY-4.0), in `source_ucdavisterc/` (see its `license.txt`).

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `prep.py`: import the source glTF in its bind pose, weld, stand it Z up facing -Y (glTF +Z), scale to a 1.5 m
   body (nose to rump), origin on the ground under the middle. Shape changes: bigger, rounder ears; head 10%
   bigger; legs 15% longer below the belly (shoulder about 0.85 m, back 0.91 m); one level of Catmull-Clark.
   `work/prep.blend`
2. `build_mesh.py`: decimate to about 5,400 triangles, cut the jaw with mouth caps, cut the part borders along the
   planes in `spec.py`, new UVs with the face on its own island, bake the source colour, recolour it per texel to
   each coat (`mask_fields.COATS`: cinnamon, the default; black; blond; all with a tan muzzle, dark paws and ear
   backs, nose, eyes, mouth line) and write the mask (`mask_fields.py`).
   `work/mesh.blend`, `work/bear_base.png` (cinnamon), `work/bear_black.png`, `work/bear_blond.png`, `work/bear_mask.png`
3. `build_rig.py`: armature from `spec.py` (27 deform joints plus IK targets and poles), heat weights, clean-up
   (jaw, ears, left/right, per-part bones, smoothing where the limbs meet the body), split into the parts.
   `work/rig.blend`
4. `anim.py`: the 16 clips. `work/anim.blend`
5. `export.py`: `assets/export/animals/bear.glb` and `bear_mask.png`. The black and blond coats are embedded as
   images `bear_black` and `bear_blond` (JPEG), listed with the default in the material extras
   (`galley.variant` = "cinnamon", `galley.variants.<coat>.baseColor` = image index).
6. `../preview_animal.py -- bear amble:0.5 rear.idle:1 dig:1 scratch:1`: previews in `assets/previews/`
   (its camera is framed on the standing bear, so reared poses are cut off at the top; use `poses.py` for those)
7. `variant_previews.py`: one three-quarter still per coat, `assets/previews/bear_variant_<coat>.png`

Checks and looks, run on a work file (`blender -b work/anim.blend --python <script> -- ...`):
`check_clips.py` (IK miss, lowest toe, lowest skin point, worst edge stretch, root still, per clip),
`sheet.py <out.png> <side|q3|front|back> [clips]` (contact sheets), `poses.py <out.png> <views> <clip:sec ...>`
(close renders of chosen frames), `look.py <blend> <prefix> <colour|mask|parts>` (texture, mask and part colours
on the mesh), `refviews.py <blend> <outdir> [views]` (orthographic views with a 10 cm / 5 cm grid, which
`spec.py` was read from).
