# Questions about the asset contract

Questions from the Blender side about `docs/ASSETS.md`. The contract is not changed here; the engine side or the
owner decides.

## Open

None.

## Done

Answered by the engine session in `docs/ASSETS.md` (commit 4dd100f).

1. **Where the importer finds the mask.** Both ways work: embedded first (image `<key>_mask`, material extras
   `galley.mask`), else the sibling `<key>_mask.png`. Keep both.
2. **Which node is "the root node".** The armature node `<key>`, as `tiger.glb` does. Scene extras are fine too.
3. **Extras on one-shot clips.** Optional `fadeIn` / `fadeOut` in seconds (default 0.25).
4. **Whisker material.** A flat colour is fine for threads.
5. **Thin bamboo culms.** Culms are `trunk.<n>`, leaves `foliage.<n>` (with a variant in the name, see 11).
6. **The hero's close spot.** `lm.lookout.0`.
7. **Close spot distance (Jungle).** The framing wins: 6.4 m is right.
8. **`lm.scratch` shape.** A point; its scale gives radius, half height, radius.
9. **Landmark radius.** Yes: `extras.galley.radius` on `lm.trunk.*` and `lm.perch.*`.
10. **`lm.cache` meaning.** Only something hung out of reach (the bear bag). Ground caches are `lm.dig.<n>`.
11. **Secondary scenery materials.** Never keyed on glTF material names. A variant goes in the mesh name:
    `<material>.<variant>.<n>` (`trunk.aspen.3`, `trunk.scar.1`, `prop.log.1`, `prop.snag.1`, `ground.bed.1`).
12. **Distant skyline.** The variant `far` (`rock.far.1`) is drawn as a silhouette that fog does not hide.

Answered by the engine session in `docs/ASSETS.md` (second round).

13. **Flycatcher size.** Real size: bill to tail base about 0.11 m, ribbons about 0.25-0.30 m. The engine draws side
    heroes at 2x itself.
14. **Variants.** `galley.variant` / `galley.variants` with image indices on the material extras is the convention
    (no `KHR_materials_variants`); the bear's coat uses it too.
15. **Clips on a trunk.** `climb` is made in the body's frame with the trunk as the ground plane; the engine pitches.
16. **Speed on a one-shot.** Keep `speed` on `leap`.
17. **Clips that end in a held pose.** Fine as a one-shot that holds its last frame.
18. **The pine cone.** The file carries it as a mesh `prop.cone` skinned to the paw bone; the engine shows it when
    the behaviour wants it and draws the falling scales.
19. **Skinned threads.** The importer skins line primitives.

Third round:

20. **Animals on a perch.** The branch runs along glTF X with its top at the origin; the engine puts the origin on the
    perch segment plus its radius, facing across it.
21. **Held loops.** Seamless loops are right for `groom` and `alarm`.
22. **Alarm on a branch.** On a branch the alarm starts from and ends in the perch pose with feet and seat on the
    top line. Where one clip cannot serve both, add `alarm.perch` and keep `alarm` for the ground.
23. **Head caricature.** A 1.3x head inside a real-size file is fine; overall size stays real.

Fourth round:

24. **A mark on a black area.** Red holds only the jay's dark wing and tail bars; the hood stays dark-slate base
    colour (the engine lights its rim against the canvas), and the jay sets its own mark colour.
25. **Bill dots.** Fine as placed.
26. **Loops for birds.** Loops are right for `scold`, `dig` and `hop`; the engine holds a loop as long as it wants.

Scale: the engine uses the file's metres as they are (the tiger is 1.9 m nose to rump at file scale).
