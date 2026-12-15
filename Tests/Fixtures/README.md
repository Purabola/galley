# Galley V2 glTF test fixtures

Small generated assets that follow `docs/ASSETS.md`, used to build and test the
glTF importer before real art exists in `assets/`. Everything here is produced by
`make_fixtures.py`, both `.glb` files and `testdog_mask.png`.

## Regenerate

```sh
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup \
    --python Tests/Fixtures/make_fixtures.py -- Tests/Fixtures
```

The script builds the dog, exports it, builds the place, exports it, then reads
both `.glb` files back and prints a summary of node names, animation names,
primitive modes, skins, images and mask samples. It exits non-zero if a contract
check fails.

## `testdog.glb`

A low-poly quadruped at real scale: 1.0 m body length, facing glTF +Z, origin on
the ground under the middle of the body. 108 triangles in total.

- Meshes (triangles, glTF mode 4): `body`, `head`, `ear.L`, `ear.R`, `leg.FL`,
  `leg.FR`, `leg.BL`, `leg.BR`, `tail`, each skinned to the armature.
- `head.thread`: whiskers as loose edges (glTF LINES, mode 1), skinned to `head`.
- Root node `testdog` carries extras
  `{"galley": {"parts": ["body", "head", "ear.L", "ear.R", "leg.FL", "leg.FR",
  "leg.BL", "leg.BR", "tail"]}}`.
- Armature (15 joints, one skin): `root`, `spine.1`, `spine.2`, `neck`, `head`,
  `tail.1`, `tail.2`, and two bones per leg: `leg.FL`/`leg.FL.2`,
  `leg.FR`/`leg.FR.2`, `leg.BL`/`leg.BL.2`, `leg.BR`/`leg.BR.2`. The root joint
  stays still in every clip.
- Clips (glTF animations, in place):
  - `idle`: loop, slow breathing (spine scale, small head/tail motion),
    extras `{"galley": {"loop": true, "speed": 0.0}}`.
  - `walk`: loop, diagonal leg swing, extras
    `{"galley": {"loop": true, "speed": 0.8}}`.
  - `sit`: non-loop, settles onto the haunches, extras
    `{"galley": {"loop": false}}`.
- Textures:
  - baseColor 256x256 PNG embedded in the `.glb`: orange with a white belly band.
  - `testdog_mask.png`, 256x256 RGB data mask in the same UV layout:
    red = 4 vertical stripes across the body UVs, green = belly band,
    blue = 255 at the eyes and 170 at the nose.

## `testplace.glb`

A 20x20 m place layout. 360 triangles in total.

- Meshes: `terrain` (20x20 m gently sloped grid, 200 tris), `rock.1` and `rock.2`
  (boxes), `trunk.1` (12-sided cylinder, 4 m tall), `water.1` (flat 24-sided disc),
  `grass.1` (loose edges, glTF LINES, mode 1). All transforms applied.
- Empties: `lm.start.ground`, `lm.water` at the surface height with scale
  2 x 1 x 1.5 (glTF), `lm.trunk.1` and `lm.perch.1` each with a child empty named
  `b` for the far end of the segment, `lm.lookout.1`.
- `camera.hero`: perspective camera at 1.2 m height looking along glTF -Z.
- `sun`: directional light (`KHR_lights_punctual`).
