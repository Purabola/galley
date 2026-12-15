# Questions about the asset contract

Questions from the Blender side about `docs/ASSETS.md`. The contract is not changed here; the engine side or the
owner decides.

## Open

13. **Flycatcher size.** `docs/CREATURES.md` gives the paradise flycatcher 0.20 m. The model is 0.20 m from bill tip
    to tail base, plus 0.45 m ribbons. A real male is about 0.19-0.22 m long with its normal tail, so its bill to tail
    base is only about 0.10-0.11 m. Is 0.20 meant as bill to tail base (as built), or as the whole bird?
14. **Plumage variants.** `flycatcher.glb` embeds a second base colour `flycatcher_rufous`. The material extras
    carry `galley.variant` = `"white"` and `galley.variants` = `{"white": {"baseColor": 0}, "rufous": {"baseColor": 2}}`
    (image indices). The ribbon material carries `variants.<name>.color`. Is this layout fine, or should it use
    `KHR_materials_variants`? The bear's coat knob (cinnamon, black, blond) would follow the same layout.
15. **Clips on a trunk.** The squirrel's `climb` is made in the body's own frame, with the trunk as the ground plane
    (the bark is z = 0). The engine would pitch the whole animal 90° onto the trunk: nose up to climb, nose down to
    come down. Is that the convention, or should `climb` come out already vertical?
16. **Speed on a one-shot.** The squirrel's `leap` carries `speed` 1.8 although it does not loop, to give the
    horizontal speed during the jump. Keep it?
17. **Clips that end in a held pose.** The squirrel's `alarm` ends frozen in the alert pose, not at rest. Fine as a
    one-shot, or should it loop while alarmed?
18. **The pine cone.** `sit.idle` holds the fore paws at the mouth with no cone. Should the engine draw the cone and
    the falling scales, or should the animal file carry a prop mesh (not a contract part name)?
19. **Skinned threads.** Ear tufts (`ear.L.thread`) and the flycatcher ribbons (`tail.thread`) are skinned line
    primitives (JOINTS/WEIGHTS on mode 1). Does the importer skin line primitives?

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
