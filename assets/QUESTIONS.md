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

Scale: the engine uses the file's metres as they are (the tiger is 1.9 m nose to rump at file scale).
