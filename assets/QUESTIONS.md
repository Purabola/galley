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
7. **Close spot distance (Jungle).** With the real tiger.glb, half the frame height comes at 6.4 m from the eye, not
   5.5 m (the asset is 1.23 m to the ear tips). `lm.lookout.0` is at 6.4 m. Which matters more?
8. **`lm.scratch` shape.** Jungle and Philmont make it a point with scale (radius, half height, radius). Should it be a
   segment like `lm.trunk`?
9. **Landmark radius.** Jungle adds `extras.galley.radius` on `lm.trunk.*` and `lm.perch.*`. Wanted?
10. **`lm.cache` meaning.** Philmont has `lm.cache.0` = the bear bag (as `Room.swift` describes cache) and
    `lm.cache.1-2` = ground caches for the squirrel and jay. Both kinds under one name?
11. **Secondary scenery materials.** Aspen eye scars (`aspen_scar`), the snag and the log are told apart only by glTF
    material name, and the Jungle's forest floor and stream bed share one terrain material. Should the engine key on
    material names, or should these get their own mesh names?
12. **Distant skyline (Philmont).** The Tooth of Time is a 31 m fin 150 m away. With `hazeFrom` 6 the engine fog may
    hide it. Should places mark skyline meshes to skip fog?
