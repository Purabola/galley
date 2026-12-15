# Jungle place layout

The layout of the Jungle scene (`docs/V2.md`, key `jungle`) for the importer: a dry stream bed in Central Indian sal
and bamboo forest in the hot season. Everything is made in `bpy` from code. Nothing is downloaded.

## How to run

From this folder, run these two steps in order:

```
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python build.py
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python preview.py
python3 ../../lib/glb_tool.py info ../../../export/places/jungle.glb
```

1. `build.py` makes `jungle.blend` and exports `assets/export/places/jungle.glb`. Then it runs `glb_tool.patch`,
   which renames the segment end empties `b.000`, `b.001`, ... to `b` and keeps only the `galley` extras.
2. `preview.py` opens `jungle.blend` and renders `assets/previews/jungle_hero_colour.png` (Eevee) and
   `jungle_hero_grey.png` (Workbench, flat grey with outlines) from `camera.hero`. It also prints the framing of
   the two tigers and where each landmark falls on the screen. The preview adds two tigers from
   `assets/export/animals/tiger.glb`, thin tubes in place of the loose-edge lines (render engines do not draw loose
   edges), and a distance fade to dark. The preview does not save these changes to the blend or the .glb.

The build is deterministic: the random seed is fixed.

## Coordinates

All positions in `build.py` are engine coordinates (x right, y up, z toward the camera), as in
`Sources/AsciiCore/Wild/Places/Jungle.swift`. `B(x, y, z)` gives the Blender position `(x, -z, y)`. The glTF export
with +Y up turns them back, so the numbers in the .glb are the same as in the script.

## What is in the file

Mesh names follow `<material>.<variant>.<n>` (docs/ASSETS.md, Places). The engine reads the variant from the mesh
name, never from the glTF material name. The materials only carry real base colours for the previews.

| Name | What |
| --- | --- |
| `terrain` | The ground heightfield, 24 m x 39.5 m, step 0.3 m across and 0.25 to 1 m in depth: the sand bed, the pool scoop, a 0.6 m cut bank, then the forest floor that rises slowly |
| `water.0` | The pool surface at y = -0.1. Its edge goes a little under the bank, and the terrain hides that part |
| `rock.<n>` | Broken rock as convex hulls with flat facets: round the pool, along the foot and face of the bank, one big flat slab, and a few stones on the forest floor |
| `trunk.sal.0` to `trunk.sal.11` | Straight sal trunks with a flared foot. Three of them have a low limb for the langur |
| `trunk.bamboo.0` to `trunk.bamboo.2` | Bamboo culms and branchlets (twigs) as loose edges (glTF lines), one mesh for each clump: `.0` is the main clump on the bank, `.1` a clump off the left edge whose culms arch in over the frame, `.2` a far clump at the back right. The flycatcher twig is in `trunk.bamboo.0` |
| `foliage.sal.0` to `foliage.sal.4` | Small sal leaf sprays at the limb tips (`.0` to `.2`), and two high sprays at the top edge of the frame |
| `foliage.bamboo.0` to `foliage.bamboo.2` | Bamboo leaves as loose edges, one mesh for each clump, numbered as the culms |
| `grass.0`, `grass.1` | Dry grass tufts as loose edges: by the pool and on the near sand, and along the top of the bank |
| `lm.*` | Landmarks (see below) |
| `camera.hero` | Perspective camera, yfov 21.28 deg, aspect 1.6, at (0, 0.933, 7.4), tilted down 1.72 deg |
| `sun` | Directional light (KHR_lights_punctual). The direction to the light is (-0.45, 0.855, 0.25): high, from the upper left, a little from the eye's side |

### Landmarks

- `lm.water` is at the water surface. Its scale is the half width and the half depth of the waterline.
- `lm.trunk.<n>` and `lm.perch.<n>` are segments. The empty is one end, and its child `b` is the other end. Each one
  has `extras.galley.radius`. The trunk segments run from the ground to 7 m up.
- `lm.scratch.0` and `lm.scratch.1` are on the axes of the two bed trunks, 0.6 m up. The scale is
  (trunk radius, 0.6, trunk radius), so the marked part goes from the ground to 1.2 m.
- `lm.lookout.0` is the tiger's close "looks at you" spot on the near sand, to the right of the pool. It is placed by
  framing, not by distance: at 6.4 m from the eye the real `tiger.glb` (1.23 m to the ear tips) fills about 55% of
  the frame height. At 5.5 m it filled 65%.
  `lm.lookout.1` is on the big slab at the foot of the bank.
- `lm.perch.0` to `lm.perch.2` are for the langur, on the sal limbs. `lm.perch.3` is the flycatcher's bamboo twig,
  about 2 m over the bed. `lm.start.trees` is the middle of `lm.perch.0`.

## How the camera was set

- A 1.9 m tiger on the midground path (z = -0.5, 7.9 m away) is 40% of the frame width. This gives
  tan(yfov / 2) = 1.9 / 0.40 / 2 / 7.9 / 1.6.
- The camera tilts down by atan(0.16 x tan(yfov / 2)), so the horizon is 42% down from the top of the frame.
  (glTF cameras have no lens shift.)

The forest floor is not marked apart from the bed. `terrain` stays one full heightfield. A floor mark would be a
separate `ground.floor.<n>` mesh, not a material.
