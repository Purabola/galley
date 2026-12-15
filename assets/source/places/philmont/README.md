# Philmont place layout

A ponderosa and aspen hillside in the Sangre de Cristo foothills (Philmont Scout Ranch). The eye stands in a
mountain meadow and looks east. It sees ponderosa trunks, a stand of aspens, a bear cable with a bag, and the Tooth
of Time on the skyline. All geometry is procedural (`bpy`). No downloaded models or textures are used.

## Build

Run in order with `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python <script>`:

1. `build.py`: builds the scene and saves `philmont.blend` (in this folder).
2. `export.py`: writes `assets/export/places/philmont.glb`. It renames the segment ends `b.<n>` to `b` with
   `glb_tool`, adds `extras.galley.radius` to every trunk and perch landmark, and checks the contract. It stops with an error if a name, mode, transform or count is wrong.
3. `preview.py`: renders `assets/previews/philmont_hero_colour.png` (Eevee) and `philmont_hero_grey.png`
   (Workbench, flat grey, outlines) from `camera.hero` at 1600 x 1000. It also prints a coverage estimate.

Check the file: `python3 assets/source/lib/glb_tool.py info assets/export/places/philmont.glb`.

## Frame

- Engine coordinates (glTF): x right, y up, z towards the camera. Blender (x, y, z) = engine (x, -z, y).
- `camera.hero`: engine position (0, 1.2, 6), pitched up 3 degrees, vertical FOV 40 degrees (0.6981 rad),
  aspect 1.6. The horizontal FOV is 60.4 degrees. The horizon is at 57% of the frame height from the top.
- The meadow lies from 3 m to 12 m in front of the eye. At 4 m the frame is 2.91 m high and 4.66 m wide.
- `sun`: a directional light. The direction to the sun is engine (0.36, 0.91, 0.22): high in the south (right of
  the view), at 65 degrees elevation.

## Contents

Scenery is named `<material>.<n>` or `<material>.<variant>.<n>` (docs/ASSETS.md). The engine reads the variant
from the mesh name only. The glTF material names are for the Blender previews.

| Node | What |
| --- | --- |
| `terrain` | The meadow and the hillside behind it, from 2.5 m behind the eye to 46 m in front |
| `ground.far.0` | The far ridge, about 150 m away (scaled for its apparent size, not real size) |
| `rock.far.0` | The Tooth of Time: a granite fin on the ridge, 64% of the frame width from the left |
| `rock.0`..`rock.5` | Granite boulders. `rock.0` is the rock that the bear turns over (`lm.dig.1`) |
| `trunk.0`, `trunk.1` | Ponderosas: the cable pines. A is on the left (scratch tree), B on the right (squirrel tree) |
| `trunk.2`, `trunk.3` | Two thin ponderosas in the middle distance |
| `trunk.4`..`trunk.6` | Far ponderosas |
| `trunk.7` | Twigs (loose edges) on the snag and the pines |
| `trunk.aspen.0`..`trunk.aspen.4` | Aspens |
| `trunk.scar.0`..`trunk.scar.3` | Dark eye scars on the four nearer aspens |
| `prop.snag.0` | The snag at the upper left: a dead ponderosa with bare branches, for the jay |
| `prop.log.0` | The fallen log that the bear flips (`lm.dig.0`) |
| `foliage.0`..`foliage.6` | Ponderosa needle clumps. Most are above the frame, so the sky stays clear |
| `foliage.7` | Gambel oak scrub |
| `foliage.aspen.0`..`foliage.aspen.4` | Aspen crowns |
| `grass.0`..`grass.2` | Grass tufts (loose edges) in three depth bands |
| `prop.0` | The bear cable, its wraps round the two trunks, and the cord to the bag (loose edges) |
| `prop.1` | The bear bag |

## Landmarks

Positions are in engine coordinates. `lm.trunk.*` and `lm.perch.*` carry `extras.galley.radius`, and their uniform
scale is the same radius. For `lm.scratch.*` the scale is (radius, half height, radius). For the other kinds, x and z
are the half width and depth, and y is the height.

- `lm.trunk.0` to `lm.trunk.4`: pine B, pine A, the two middle pines, the snag. Each runs from the ground to the
  base of the crown.
- `lm.perch.0` to `lm.perch.6`: a dead branch on pine A, a branch on pine B, three snag branches, the cable next
  to the bag, the top of the log.
- `lm.start.ground` is in the meadow. `lm.start.trees` is on the branch of pine B. `lm.start.air` is beside the
  snag, at 4 m.
- `lm.dig.0` is the log. `lm.dig.1` is the rock. `lm.dig.2` and `lm.dig.3` are seed caches of the jay and the
  squirrel, at the feet of pine A and the snag.
- `lm.cache.0` is the bear bag, the only thing hung out of reach.
- `lm.scratch.0` is pine A, and `lm.scratch.1` is the left middle pine. Each covers the trunk from the ground to
  1.3 m.
- `lm.lookout.0` is the close spot, 4 m in front of the eye, left of centre. There, a reared bear (1.75 m) fills
  60% of the frame height. `lm.lookout.1` is under the bag, where the bear rears to sniff.
