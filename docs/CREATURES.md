# Writing an animal or a place for Galley V2

This is what an animal or a place is written against. Read `docs/V2.md` first: it has the scenes, the heroes and
the ten look rules. ASCII Reef's own guide (`.reference/ascii-reef/docs/CREATURES.md`) explains the same engine at
more length. Where the two differ, this file wins: Galley's scenes are on land.

## Where things go

| What | File | Registry |
| --- | --- | --- |
| An animal | `Sources/AsciiCore/Wild/Creatures/<Name>.swift`, one class | add `<Name>.self` to `Creatures.all` in `Creatures/CreatureList.swift` |
| A place | `Sources/AsciiCore/Wild/Places/<Name>.swift`, one class | add `<Name>.self` to `Places.all` in `Places/PlaceList.swift` |

`Creatures/Probe.swift` and `Places/TestPlace.swift` are small working examples of each.

## What an animal may use

Only these: `Engine/Core.swift` (`V3`, `RNG`, `lerp`, `smooth`, `clamp01`, `clampf`, `wrapAngle`, `rgb`, `ch`,
`hash01`, `vnoise`, `Camera.project`, `Camera.fog`), `Engine/Pen.swift` (`Pen`, `Patch`), `Engine/Creature.swift`
(`Creature`, `Species`, `Birth`, `World`, `Body`, `Clock`, `closest`), `Engine/Room.swift` (`Room`, `Landmark`), and
from `Engine/CellBuffer.swift` only `Vtx`, `strokeGlyph`, `rimGlyph` and `shellRamp`.

An animal never names a place, the scene, the cell buffer, a troupe, or another species' class. It knows the others
only by their `Body`: size, heft, position, alarm, whether they are on the ground. So the langur alarms at any large
walker, the bear or the tiger, and the jay scolds both.

## The parts of an animal

`final class <Name>: Creature`, as in ASCII Reef's guide, with these land changes:

- `Species.realms`: any of `.ground`, `.trees`, `.air`. `home`: the scenes where it is on by default.
- `step(dt:world:)` is 1/60 s of its life. All movement and every dice roll happens here.
- `draw(_ pen:, world:)` draws, and changes nothing. It may be called more than once a frame.
- `cell(_ patch:)` picks each of its cells' glyph and colour. It changes nothing.
- Each animal draws its random numbers from `birth.dice` only. One seed gives one run, bit for bit.

### Drawing

- `pen.surface(a, b, c, part:)`: a triangle of `Vtx` (projected point, light `lum`, three numbers `p` that `cell`
  reads back). Bodies are real 3D surfaces: rings around a bending spine, as ASCII Reef's fish and crab are made.
  Use enough rings that the silhouette is smooth at the finest Detail setting.
- `pen.thread(a, b, lumA:lumB:par:part:)`: a line thinner than a cell. Whiskers, tail ribbons, claws, the tips of
  ears.
- `pen.dot(at, lum:par:part:)`: one cell. Eyes, noses, ear spots.
- `parts`: give each body part that can lie over another its own part number (head, body, each leg, tail). That is
  what gives a leg in front of the body an outline of its own.
- Light: `lum = floor + k × max(0, dot(normal, world.light))`, times `0.45 + 0.55 × cam.fog(z)`.

### Choosing characters (`cell`)

In this order:

1. A dot part: its fixed glyph (`@` or `o` for an eye, `*` for a nose catching light).
2. A marking, from `patch.par`: its own glyph and colour (tiger stripes, ear spots, the squirrel's back stripe).
3. A rim, from `patch.rim()`: `rimGlyph(gx, gy, round:)`, darker than the fill. Rims are what make a silhouette read.
4. Otherwise the material's ramp by `lum`: a short ramp of 6 to 11 characters, light to heavy.

Colour is `base × (floor + k × lum)`. Keep one or two strong hues per animal.

### Rules for a still that reads

What made the first tiger read as a noisy slab, and what ASCII Reef's fish does right:

- **Use `Shade` for light and glyphs** (`Engine/Shade.swift`). Its light term makes the side that faces the eye
  brightest and rounds the form. The scene smooths light within each part before `cell` sees it, so a ramp gives
  long even runs of one glyph. Never add per-cell noise to light.
- **Few ramp steps show at once.** A fill should mostly read as two or three glyphs across a body, not a new glyph
  in every cell.
- **Markings are big and few.** At the default Detail (6 pt) a mark is at least 2 to 3 cells wide where the body faces the
  eye. A tiger shows about 8 to 10 stripes on its visible flank, not 30. Each mark has a dark edge or a contrasting
  colour, like the clownfish's bars.
- **Outlines go where the form turns away from the light** (`Shade.rim`), and always between parts.
- **The hero comes close.** Every main hero has a moment where it faces the eye in three-quarter view and fills
  about half of the frame height. Stills of that moment are what we judge first.
- **Judge the head first.** Check it at the hero's normal distance in the scene. If it does not read at a glance,
  make it bigger: ASCII art rewards slight caricature.

## Sizes

One world unit is one metre. Use the real animal's size: tiger 1.9 (body, without tail), black bear 1.5, langur
0.65, Abert's squirrel 0.28, Steller's jay 0.30, paradise flycatcher 0.20. Tails and ribbons come on top. A place
frames its scene so that its main hero is about 115 to 185 columns long at the default Detail (6 pt). Where a small
animal comes out under about 10 columns, give it a larger `sizes` entry for that scene and say why in a comment.

## Places

A place builds its `Room`:

- the ground height (use `Terrain`)
- how wide the picture is at each depth
- the ceiling
- its landmarks: `.start` for every realm, `.trunk`, `.perch`, `.water`, `.dig`, `.cache`, `.scratch`, `.lookout`

It draws its scenery in `draw`, and picks the glyphs of its own materials in `resolve`. Scenery follows the same look
rules: outlines, short ramps, threads for thin things, and grain keyed to the world (`cam.laid`). Most of the frame
stays dark. A place sets `light` and its `backdrop` from the clock (`setClock`), and moves its eye with `look(t)`:
a slow sway, plus `flight.offset(...)` for OLED drift.

## Checks and tools

Run all of these before an animal or place is done:

```
swift build -c release
swift run -c release wild-check
./.build/release/galley-render --scene <place> --shots 2,6,12,20 --out frames/<name>-sheet.png
./.build/release/galley-render --scene <place> --frames 24 --fps 12 --out frames/<name>-seq
./.build/release/galley-render --scene <place> --mesh --out frames/<name>-mesh.png
./.build/release/galley-render --scene <place> --metrics
./.build/release/galley-render --scene stage --only <key> --shots 2,4,6,8 --out frames/<name>-closeup.png
```

`wild-check` puts three of every species in every place and checks:
- that it draws
- that it stays in the room
- that it does not overlap others
- that it gives the same frame for the same seed
- what it costs

An animal costs at most 0.5 ms a frame at 230 × 75 (from `--metrics`). Fill stays at or under about 35%. Look at
the PNGs yourself and compare them with the mockups in `design/mockups/` before you call it done.
