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

At the end `build.py` prints `JUNGLE ok` or `JUNGLE FAIL` lines: where the waterline, the lookouts, the start, the
langur seat, the bird perch, the right sal foot, the main bamboo foot and the ledge top land in the frame, whether
the lookouts and the start are dry, whether the bird twig stays clear of `trunk.sal.0`, and the ground height along
the path. Read them after each build.

To see the scene in the engine, from the repo root:

```
.build/release/galley-render --scene jungle --time 3.94 --hour 9 --cell 6 --out frames/crossing.png
```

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
| `water.0` | The pool surface at y = -0.1. The scoop is centred at (0, 1.95) with radii (3.7, 1.97), so the water fills the full width of the bottom of the frame. Its far edge is near z = 0, just in front of the path (z = -0.5), and its near edge is past the bottom of the frame. The scoop rim is short and steep, so the path keeps its height. The water's edge goes a little under the bank, and the terrain hides that part |
| `rock.<n>` | Broken rock as convex hulls with flat facets: along the far shore of the pool (none out in the water), the near right ledge at (1.7, 0.1), about 89% across the frame and standing out of the water, along the foot and face of the bank, one big flat slab, and a few stones on the forest floor |
| `trunk.sal.0` to `trunk.sal.11` | Straight sal trunks with a flared foot. `.0` stands behind the path on the left. `.1` stands at the right edge at (2.6, -0.9), clear of the tiger's straight walk: it has a wider flared foot, exposed roots that pour over the near ledge into the pool, and one high crooked limb, a smooth curve, that reaches in to the langur's seat. `.2` and `.3` on the bank top have a low limb for the langur |
| `trunk.bamboo.0` to `trunk.bamboo.2` | Bamboo culms and branchlets (twigs) as loose edges (glTF lines), one mesh for each clump: `.0` is the main clump far back on the bank at (-3.12, -3.7), at the left edge of the frame (upright culms, a few leaning in with drooping sprays; the middle of the frame stays open), `.1` a clump off the left edge whose culms arch in over the frame, `.2` a far clump at the back right. The flycatcher twig is in `trunk.bamboo.0` |
| `foliage.sal.0` to `foliage.sal.4` | Small sal leaf sprays at the limb tips (`.0` to `.2`), and two high sprays at the top edge of the frame |
| `foliage.bamboo.0` to `foliage.bamboo.2` | Bamboo leaves as loose edges, one mesh for each clump, numbered as the culms |
| `grass.0`, `grass.1` | Dry grass tufts as loose edges: on the far shore of the pool (never in the water), and along the top of the bank |
| `lm.*` | Landmarks (see below) |
| `camera.hero` | Perspective camera, yfov 21.28 deg, aspect 1.6, at (0, 0.933, 7.4), tilted down 1.72 deg |
| `sun` | Directional light (KHR_lights_punctual). The direction to the light is (-0.45, 0.855, 0.25): high, from the upper left, a little from the eye's side |

### Landmarks

- `lm.water` is at the water surface. Its scale is the half width and the half depth of the waterline.
- `lm.trunk.<n>` and `lm.perch.<n>` are segments. The empty is one end, and its child `b` is the other end. Each one
  has `extras.galley.radius`. The trunk segments run from the ground to 7 m up.
- `lm.scratch.0` and `lm.scratch.1` are on the axes of the two bed trunks, 0.6 m up. The scale is
  (trunk radius, 0.6, trunk radius), so the marked part goes from the ground to 1.2 m.
- `lm.lookout.0` is the tiger's close spot at (0.9, -0.25): dry shore between the path and the water, so the tiger
  stands over its reflection. The old spot on the near sand is now under water.
  `lm.lookout.1` is on the big slab at the foot of the bank. The build checks that both are dry.
- `lm.perch.0` to `lm.perch.2` are for the langur, on the sal limbs. `lm.perch.0` is the level seat of the right
  sal's high limb, placed from the camera at 82% across and 23% down the frame (the Jungle langur is 0.55 m).
  `lm.perch.3` is the flycatcher's bamboo twig. It starts on a culm of the main clump and runs through the spot
  15.9% across and 16.5% down, left of `trunk.sal.0` and far back from the tiger's path. `lm.start.trees` is the
  middle of `lm.perch.0`.

## How the camera was set

- A 1.9 m tiger on the midground path (z = -0.5, 7.9 m away) is 40% of the frame width. This gives
  tan(yfov / 2) = 1.9 / 0.40 / 2 / 7.9 / 1.6.
- The camera tilts down by atan(0.16 x tan(yfov / 2)), so the horizon is 42% down from the top of the frame.
  (glTF cameras have no lens shift.)

The forest floor is not marked apart from the bed. `terrain` stays one full heightfield. A floor mark would be a
separate `ground.floor.<n>` mesh, not a material.
