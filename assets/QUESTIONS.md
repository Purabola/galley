# Questions about the asset contract

Questions from the Blender side about `docs/ASSETS.md`. The contract is not changed here; the engine side or the
owner decides.

## Open

1. **Where the importer finds the mask.** The contract names the file `<key>_mask.png` but not how the `.glb`
   carries it. `tiger.glb` does both of these, so either works:
   - the mask PNG is embedded as a glTF image named `tiger_mask`, and the material `tiger` has
     `extras.galley.mask` = that image's index (and `extras.galley.maskFile` = `"tiger_mask.png"`);
   - `tiger_mask.png` also sits next to `tiger.glb` in `assets/export/animals/`.
   Which one should the importer read? Is one of them enough?
2. **Which node is "the root node".** `galley.parts` is on the armature node `tiger` (the only root node of the
   scene) and also on the scene's extras. Is that right?
3. **Extras on clips that do not loop.** Every clip has `{"galley": {"loop": ...}}`; only `walk` and `trot` have a
   `speed`. Should the one-shot clips carry anything else (for example where the engine may blend out)?
4. **Whisker material.** `head.thread` (glTF lines) uses its own plain material `whisker`, not the tiger texture.
   Is a flat colour fine for threads?
5. **Thin bamboo culms in places.** Culms are loose edges. Should they be named `trunk.<n>` (woody stems, my
   default) or `grass.<n>` (bamboo is a grass)? Bamboo leaves would be `foliage.<n>`.
6. **The tiger's close "looks at you" spot.** The contract has no landmark kind for it. Should it be
   `lm.lookout.0`, or a new kind?
