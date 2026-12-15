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
  - new UV layout; the colour texture baked from the original with its thin stripes taken out and about ten bold
    stripes painted on a side
  - new mask texture (stripes, pale areas, eyes, nose, mouth) designed for Galley
  - new armature, skin weights, 16 animation clips and whiskers, all made for Galley

The original download is kept in `source/animals/tiger/candidates/a_vavtrudner/` with its `license.txt`.
