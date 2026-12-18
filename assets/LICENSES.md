# Asset licenses

Every model and texture used in `assets/`, with its source, author, license and what was changed.
Only CC0 and CC-BY material is used.

## Bengal tiger (`export/animals/tiger.glb`, `export/animals/tiger_mask.png`)

- Source: "Tiger" by Vavtrudner, https://sketchfab.com/3d-models/tiger-1ec8e57c13a345bf91fe8209de979637
- Author: Vavtrudner (https://sketchfab.com/Vavtrudner)
- License: CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Credit line: This work is based on "Tiger" (https://sketchfab.com/3d-models/tiger-1ec8e57c13a345bf91fe8209de979637)
  by Vavtrudner (https://sketchfab.com/Vavtrudner) licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Note: the texture files in the download are named `tripo_node_...`, which suggests the model was made with the
  Tripo AI generator. The author published it under CC-BY-4.0.
- Changes (scripts in `source/animals/tiger/`):
  - scaled to a 1.9 m body, turned to face +Z, origin on the ground under the middle of the body
  - reduced from 19,868 to 7,488 triangles, mirrored, and split into ten parts along planes
  - a hinged jaw cut out, with closed mouth surfaces
  - reshaped the brow, cheek ruff, muzzle, shoulders, haunches, flank and paws in the bind pose
  - new UV layout and baked colour with branching stripes painted in rest space
  - new mask for stripe shapes, fine fur strokes, coat shading, pale areas, eyelids, irises, nose and mouth
  - new armature, skin weights, 16 in-place clips, 10 root-motion clips and curved whiskers
  - revised walking sequence, shoulder movement, paw trajectories and tail motion

The original download is kept in `source/animals/tiger/candidates/a_vavtrudner/` with its `license.txt`.

## Indian paradise flycatcher (`export/animals/flycatcher.glb`, `export/animals/flycatcher_mask.png`)

- Source: "Titmouse - Animals" by Šimon Ustal, https://sketchfab.com/3d-models/titmouse-animals-6ce2b75341b94f68b9983182c63651c1
- Author: Šimon Ustal (https://sketchfab.com/simonustal)
- License: CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Credit line: This work is based on "Titmouse - Animals" (https://sketchfab.com/3d-models/titmouse-animals-6ce2b75341b94f68b9983182c63651c1)
  by Šimon Ustal (https://sketchfab.com/simonustal) licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Changes (scripts in `source/animals/flycatcher/`): reshaped from a great tit into a paradise flycatcher (larger
  head and bill, slimmer body), scaled to real size (bill tip to tail base 0.11 m), wings decimated, bill cut into two mandibles with closed mouth surfaces, a
  crest added, new UVs and new hand-painted textures (white and rufous plumage, mask; the source texture is not used),
  new armature and clips, independently rigged ribbon tail feathers added as lines, articulated flight feathers and branch flights.

## American black bear (`export/animals/bear.glb`, `export/animals/bear_mask.png`)

- Source: "American Black Bear" by ucdavisterc (UC Davis TERC), https://sketchfab.com/3d-models/american-black-bear-7c304db470dc4b9f801acf587962f1e5
- Author: ucdavisterc (https://sketchfab.com/ucdavisterc)
- License: CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Credit line: This work is based on "American Black Bear" (https://sketchfab.com/3d-models/american-black-bear-7c304db470dc4b9f801acf587962f1e5)
  by ucdavisterc (https://sketchfab.com/ucdavisterc) licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Changes (scripts in `source/animals/bear/`): bind-pose mesh only (the source rig and clip are not used), turned and
  scaled to a 1.5 m body, ears enlarged and rounded, head enlarged 10%, legs lengthened below the belly line,
  subdivided and decimated to a new topology with new UVs, jaw cut free with closed mouth surfaces, split into ten
  parts; colour baked from the source texture and recoloured from black to cinnamon with a tan muzzle and darker paws;
  normal, roughness and specular maps dropped; new armature, weights and 16 clips; new mask texture.

## Steller's jay (`export/animals/jay.glb`, `export/animals/jay_mask.png`)

- Source: "Blue- Jay" by hendrikReyneke, https://sketchfab.com/3d-models/blue-jay-6233ad12a9be46e496e27233b9b3b7de
- Author: hendrikReyneke (https://sketchfab.com/hendrikReyneke)
- License: CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Credit line: This work is based on "Blue- Jay" (https://sketchfab.com/3d-models/blue-jay-6233ad12a9be46e496e27233b9b3b7de)
  by hendrikReyneke (https://sketchfab.com/hendrikReyneke) licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
- Changes (scripts in `source/animals/jay/`): head turned straight and the model made symmetric, head and bill
  enlarged 16%, torso narrowed; wing flaps, tail plate and mouth lining removed; body remeshed and decimated; a tall
  crest, folding wings, a tail and a lower mandible with closed mouth surfaces added; scaled to 0.30 m; new armature
  and clips; texture fully replaced by new flat colours (Steller's blue, charcoal hood, bars, pale forehead streaks).

## Hanuman langur, Abert's squirrel, Jungle and Philmont layouts

`export/animals/langur.glb`, `export/animals/squirrel.glb`, `export/places/jungle.glb` and
`export/places/philmont.glb` were made from scratch in Blender for Galley (scripts in `source/animals/langur/`,
`source/animals/squirrel/`, `source/places/jungle/`,
`source/places/philmont/`). No third-party models or textures.
