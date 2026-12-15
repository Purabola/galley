# Galley V2 mockups (2026-12-15)

Files: `heroes.png` (six heroes on black), `jungle.png` (frozen v1, also `jungle-v1.png`), `philmont.png`, `philmont-night.png`. Source: `../mock.swift` (engine), `../animals.swift`, `../main.swift`. Build with `swiftc -O mock.swift animals.swift main.swift -o mock`, then run `./mock <heroes|jungle|philmont|philmont-night> <outdir>`. Each frame renders in under 1 s.

**Ramps, light to heavy.** Fur `.:;=+xX%&`. Dark fur (bear) `.:;=+x`. Feather `.-~=oO0@`. Sal bark `.:!|lI[#` with `|` furrows. Stone `.:-=+#%`. Water is sparse `-` bands, `~` ripples and a `~` sun glint. Sand is `.` and `:` ripple lines in every other column. Leaf litter is `, ' ` .`, one cell each. Rims are `/ \ | ( ) - _`. Threads are `- | / \`.

**Hero palettes.**
- Tiger: orange #E8892C, white #EDE6D4, stripes #70240A as strokes, ears #3A2418, eyes #F2C443.
- Bear: charcoal #34363E with blue-grey rim and sheen #A4B4D0, tan muzzle #C89A64, nose #22242A.
- Langur: #BDB7A6, face #4A423E.
- Flycatcher: #F0EFE8, head #4A5878, eye ring #74A8E8.
- Squirrel: grey #9A9DA4, rufous stripe #B65C2C, belly #E4E4DE, tufts #C8C8D0.
- Jay: blue #3C74F0, head #3E4658, crest streaks #9CC4FF.

**Scenery palettes.**
- Philmont: bark #806A5C, needles #46524A, aspen #A8ACA6, grass #6E6C4C, granite #7E7C8A, bag #7A5444, sky #04060E to #121A30 to #30262A.
- Jungle: sal #A08A74, sand #C2AE88, rock #9A8E78, bamboo #B4A260, water #6A7C78.

**Composition (Philmont).**
- The bear stands at the centre-left and fills about 60% of the frame height, its nose toward the bag.
- The cable runs near the top edge between two pines, which frame the scene as dark outlines.
- The Tooth of Time stands on the skyline to the right of centre.
- The jay is on a snag at the upper left. The squirrel is on the right trunk.
- The top half is mostly dark sky.

**Mockup shortcuts (not the real engine).**
- Each scene is one still frame.
- The ridge and the Tooth are a 2D skyline in the background pass.
- Ground grain uses screen-column parity.
- The squirrel is scaled 2.1x and the jay 1.7x for legibility.
- There are no shadows.
- The glow is blurred at cell resolution and then upscaled.
- Solid objects fill their cells with a dark backdrop so the sky gradient does not show through.

**Weakest points.**
- The quadruped bear in `heroes.png` is still a long box.
- In the jungle, the tiger's head is small, and the langur's face and the flycatcher are hard to read.

**Open questions for the owner.**
- Bear coat: black by default, or cinnamon? Many New Mexico bears are brown.
- How much may side heroes be exaggerated in size?
- Should the night variant keep the warm tan muzzle, or go fully moonlit?
