# Galley V2 asset contract

Animals and places can be made in Blender and imported into the engine. This file is the contract between the two
sides: what an exported file must contain, and what the engine does with it. Read `docs/V2.md` (scenes, heroes, look
rules) and `docs/CREATURES.md` (how the engine draws) first.

The split:

- **Blender** gives form, texture, motion clips and layout.
- **The engine** keeps what makes a scene live: behaviour picks and blends clips, light follows the clock, glyphs
  follow the look rules, and shadows, OLED drift and the Detail slider keep working.

## Folders

| Path | What | Owner |
| --- | --- | --- |
| `assets/source/` | `.blend` sources and Blender scripts | Blender session |
| `assets/export/animals/<key>.glb` | One animal, rigged, with its clips | Blender session |
| `assets/export/places/<key>.glb` | One place layout | Blender session |
| `assets/previews/` | Blender preview renders from the hero camera | Blender session |
| `assets/LICENSES.md` | Source, author, license and changes for every model and texture used | Blender session |
| `assets/passes/<shot>/` | Render passes for the frame converter (below) | Blender session |
| `Sources/AsciiCore/Wild/Import/`, `Tests/Fixtures/` | The importer, the converter, test assets | Engine session |

Only CC0 or CC-BY models and textures, credited in `assets/LICENSES.md`. Nothing from games or paid stores
without the owner's OK. Nothing that copies ASCII Reef's animals or scenes.

## Common rules

- glTF 2.0 binary (`.glb`). Units are metres, at real size (`docs/CREATURES.md`, Sizes). Y is up.
- An animal faces +Z, with its origin on the ground under the middle of its body.
- Apply all transforms on meshes before export. No modifiers left unapplied. No cameras or lights in animal files.
- Triangle budget: 2,000 to 8,000 for an animal, 60,000 for a whole place. Cells are coarse: silhouette matters,
  fine detail does not.

## Animals

### Parts

Each body part that can lie over another is its own mesh object. Its name is its part name: `body`, `head`, `jaw`,
`ear.L`, `ear.R`, `leg.FL`, `leg.FR`, `leg.BL`, `leg.BR`, `tail`, and for birds `wing.L`, `wing.R`. The order of
parts is given on the root node as glTF extras: `{"galley": {"parts": ["body", "head", ...]}}`. Part numbers follow
that order, and part numbers are what give a leg in front of the body its own outline.

### Skeleton and clips

- One armature, at most 80 joints, at most 4 joints per vertex.
- Required bone names: `root`, `spine.*`, `neck`, `head`, `tail.*`. The engine aims `neck` and `head` itself to look
  at the viewer or at another body, and adds small procedural motion to `tail.*`.
- Clips are glTF animations, named exactly as below, each in place: the root stays still. Give each loop's speed in
  its extras, in metres a second: `{"galley": {"loop": true, "speed": 1.1}}`. The engine moves the body and keeps
  feet and speed in step.
- Clip names:

| Species | Clips |
| --- | --- |
| all walkers | `idle`, `walk`, `turn.L`, `turn.R`, `sit`, `sit.idle`, `stand` (from sit), `lie`, `lie.idle`, `rise` (from lie) |
| tiger | also `trot`, `sniff`, `yawn`, `soak.in`, `soak.idle`, `soak.out` |
| bear | also `rear` (onto hind legs), `rear.idle`, `drop`, `dig`, `scratch` (back on a trunk), `amble` |
| langur, squirrel | also `climb`, `perch.idle`, `leap`, `groom`, `alarm` |
| flycatcher, jay | also `perch.idle`, `fly`, `hop`, `scold` (jay), `sally` (flycatcher) |

A one-shot clip may carry `{"galley": {"loop": false, "fadeIn": 0.2, "fadeOut": 0.3}}` (seconds of cross-fade;
defaults 0.25 each). Missing clips are allowed while the asset is in progress. The engine falls back to `idle`.

#### Clips that move the body (root motion)

Added 2026-12-15, because a body that the engine turns or stops under an in-place clip slides its feet ("ice
rink"). A clip may instead carry the body's own movement. The engine then moves and turns the body by exactly what
the clip's root does, so the planted feet stay put on the ground.

- Mark the clip `{"galley": {"loop": false, "rootMotion": true}}`.
- Animate the bone named `root`: its translation in X/Z (metres, file scale) and its rotation about the up axis
  (yaw). The engine takes the change of root X/Z and yaw from one step to the next, applies it to the body, and
  draws the pose with the root held at the origin. Root height (Y), pitch and roll stay in the pose as they are.
- The clip starts and ends with the root at the origin's height and with all four feet planted, so it joins `idle`
  (at the start or the end) and `walk` cleanly.
- A planted foot does not move in world space: in the clip's own space it moves exactly opposite to the root's
  change. Check this before export: the world speed of every planted foot is under 2 cm/s.
- Optional: mark the foot contacts in the extras, per foot, as frame ranges in seconds:
  `"contacts": {"leg.FL": [[0.0, 0.35], [0.7, 1.2]], ...}`. The engine may use them to lock feet.
- Clips with root motion for walkers:

| Clip | What it does |
| --- | --- |
| `turn.L90`, `turn.R90` | Turn on the spot by 90° to the left or right, from `idle` to `idle`, in short steps. |
| `turn.L180` | Turn round by 180° to the left (the engine mirrors nothing; add `turn.R180` if the right side differs). |
| `turn.L45`, `turn.R45`, `turn.L135`, `turn.R135` (optional) | The same by 45° and by 135°. The engine takes the turn that lands nearest the heading it wants, so with these one turn does. |
| `walk.start` | From `idle` into `walk` at the walk's speed, ending at the phase where `walk` starts. |
| `walk.stop` | From `walk` (at the phase where `walk` starts) to `idle`, slowing to a stop over 2 to 4 steps. |
| `walk.stop.half` (optional) | The same from the middle of the `walk` cycle. With it the tiger can stop on every step, not only every second one. |
| `walk.L`, `walk.R` (optional) | One walk cycle that curves 30° to the left or right, at the walk's speed. |

  The old in-place `turn.L` and `turn.R` stay valid but the tiger will stop using them once these exist.

### Textures

- `baseColor`: the animal's real colours, sRGB, 1024 or 2048 pixels.
- A mask texture, named `<key>_mask.png`, in the same UV layout, read as data (not sRGB). Embed it in the .glb as
  an image named `<key>_mask`, or put the PNG next to the .glb; the engine looks in that order.
  - Red: dark markings (tiger stripes, ear backs, the jay's head and crest bars).
  - Green: pale areas (white belly, cheeks, muzzle, the squirrel's belly).
  - Blue: features. 255 is an eye, 170 a nose, 85 a mouth or lip line.

  The engine turns red into stripe marks with hard contrast, green into the pale fill, and blue into dots. Keep
  marks bold: at the default Detail (6 pt) a stripe must come out at least 2 to 3 cells wide.
- Thin things (whiskers, ribbon tails, ear tufts) are loose edges, exported as glTF lines, with the part name of
  what they hang from plus `.thread`, for example `head.thread`. A flat material colour is fine for them.
- Threads may be skinned (JOINTS/WEIGHTS on line primitives); the engine skins them like triangles.
- Colour variants (a plumage or coat knob): the material's extras carry `galley.variant` (the default name) and
  `galley.variants` = `{"<name>": {"baseColor": <image index>}}`; a thread material may carry
  `galley.variants.<name>.color`. The engine offers the names as the species' choice knob. No
  `KHR_materials_variants`.
- Props an animal holds (the squirrel's pine cone) are meshes named `prop.<name>`, skinned to the bone that holds
  them. The engine hides them unless the behaviour shows them; small debris such as falling scales is drawn by the
  engine.
- Clips on a perch (`perch.idle`, `groom`, a perched `alarm`) assume the branch runs across the body (along glTF X),
  with its top at the origin. The engine puts the origin on the top of the `lm.perch` segment (the segment plus its
  radius, straight up) and turns the animal to face across it. Clips that the engine may hold for a while (`groom`,
  `alarm`, idles) are seamless loops.
- Mild caricature inside a real-size file (a head scaled 1.3x for readability) is fine: the file is the art. Keep
  the overall size real.
- Clips on a trunk (`climb`) are made in the body's own frame with the trunk as the ground plane; the engine pitches
  the animal onto the trunk.
- A one-shot clip may carry `speed` for the ground speed while it plays (a leap). A one-shot that ends in a held pose
  is fine: the engine holds the last frame until it plays the next clip.
- Scale: model at real size in metres. The engine uses the file's metres as they are and scales only when the user
  changes the size option.

## Places

One layout file per place:

- `terrain`: the ground mesh.
- Scenery meshes are named `<material>.<n>`, where material is one of `ground`, `rock`, `water`, `trunk`,
  `foliage`, `grass`, `prop`. Thin scenery (bamboo culms, grass blades, twigs, the bear cable) is loose edges, exported
  as glTF lines, named the same way. Bamboo culms are `trunk`, bamboo leaves `foliage`.
- A variant goes between the material and the number: `<material>.<variant>.<n>`, for example `trunk.aspen.3`,
  `trunk.scar.1` (aspen eye scars), `prop.log.1`, `prop.snag.1`, `ground.bed.1` (the stream bed, apart from the forest
  floor). The engine reads the variant by mesh name, never by glTF material name, so the place can draw each its own
  way. The variant `far` is special: `rock.far.1` is distant skyline (the Tooth of Time), drawn as a silhouette that
  fog does not hide.
- Landmarks are empties, named `lm.<kind>.<n>`:
  - `lm.start.ground`, `lm.start.trees`, `lm.start.air`
  - `lm.water`: at the surface height. Its scale gives half the width and depth.
  - `lm.trunk.<n>` and `lm.perch.<n>`: segments. The empty is one end, and a child empty named `b` is the other.
    `extras.galley.radius` gives the radius in metres.
  - `lm.scratch.<n>`: a point, its scale giving radius, half height, radius.
  - `lm.cache.<n>`: something hung up, out of reach (the bear bag) only.
  - `lm.dig.<n>`: a spot on the ground to dig or forage at: a log or rock to turn over, a squirrel's or jay's cache.
  - `lm.lookout.<n>`: `lm.lookout.0` is the main hero's close spot, where it fills about half of the frame height
    and looks at the viewer. Place it by that framing, not by a set distance. Other numbers are ordinary lookouts.
- `camera.hero`: the camera the scene is framed from (perspective, vertical field of view). Its height and angle
  set the eye.
- `sun`: a directional light for midday. The engine swings the light with the clock from there.
- Wind, sway, ripples and the light lanes stay procedural in the engine. Do not animate scenery.

## Previews

The Blender side renders stills from `camera.hero` into `assets/previews/` to judge layout and form: Eevee, real
colours, plus a flat grey version that shows the silhouettes. The engine side renders the same layout in characters
with `galley-render` once the importer reads it. Compare the two.

## Render passes for the frame converter

For stills and pre-rendered shots, Blender renders multilayer EXR frames into `assets/passes/<shot>/####.exr` with
these passes:
- Depth (Z)
- Normal
- Object Index: the part number, from the object's pass index
- Diffuse Color
- Diffuse Direct
- an AOV named `galley_mask`, holding the mask texture

The converter turns each frame into the same cell buffer the engine fills (depth, part, light, parameters). It then
runs the same resolve rules, so a pre-rendered frame and a live frame look alike.
