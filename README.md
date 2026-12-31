# Galley

Galley draws animated ASCII scenes on a Mac. It runs as a live wallpaper, as a screen saver, and as an app where you choose and adjust the scene. It draws every frame while it runs, and it plays no video files.

[![The Black Hole scene: a tilted, glowing disk of gas bent around a black hole, with stars and meteors, all drawn in text characters](docs/media/blackhole.webp)](docs/media/blackhole.mp4)

The Black Hole scene during a meteor shower. Click it for the [sharper MP4](docs/media/blackhole.mp4).

## Scenes

| Scene | Id | What you see |
| --- | --- | --- |
| Reef | `reef` | 04:12 at 18 m. A parrotfish sleeps in its mucus cocoon on a coral boulder. Cardinalfish hang in the dark above it. |
| Understory | `understory` | 05:40 in a foggy forest. A tawny owl dozes on a mossy limb. About every 47 seconds it opens its eyes wide. |
| Rooftop | `rooftop` | 01:30 in the rain. A ginger tabby sits on a parapet and watches the city, beside a pink MOJO sign. |
| Black Hole | `blackhole` | A black hole with a tilted disk of gas, one small planet, blinking stars and meteors. It repeats every 144 seconds. |
| Jungle | `jungle` | A dry stream bed in an Indian sal and bamboo forest. A Bengal tiger, a Hanuman langur and a paradise flycatcher live there. Its light follows your local time. |

The first four scenes are drawn by code alone. Jungle is a small 3D simulation that uses models made in Blender.

## Build

You need:

- a Mac with Apple silicon and macOS 13 or later
- the Xcode Command Line Tools with Swift 5.9 or later (you do not need the full Xcode)

```bash
./build.sh
```

The script makes two bundles:

- `build/Galley.app`: the app, with the wallpaper agent and the screen saver inside it
- `build/Galley.saver`: the screen saver alone

The script copies the 3D models into both bundles, so an installed copy does not need this repository. Both have an ad-hoc signature. On another Mac, macOS can block the first launch until you allow the app.

## Use

Open `build/Galley.app`. Choose a scene on the left and adjust it on the right. The preview is live.

| Control | What it does |
| --- | --- |
| Detail | Sets the glyph size, from 20 pt (coarse) to 4 pt (fine). The default is 6 pt. |
| Glow | Sets the strength of the light around bright characters, from 0 to 2.5. |
| Motion | Sets the speed, from 0.2× to 3×. |
| Animals (Jungle) | Turns each species on or off. Sets how many there are, their size and how much they differ. The flycatcher can be white or rufous. |
| OLED drift (Jungle) | Moves the view slowly, so that nothing stays on the same pixels. |
| Start over (Jungle) | Restarts the scene with a new random seed. |

### Wallpaper

**Run as wallpaper** starts `GalleyAgent`. The agent puts one window on each display, above the desktop picture and below the icons. Its menu bar item can change the scene, pause, freeze a frame, open the app or stop the wallpaper.

The wallpaper runs at 60 fps. On battery or in Low Power Mode, the limit is 30 fps.

The agent stops drawing when nobody can see the wallpaper properly:

- On one display: when another app's window is in front of the wallpaper there. The window can be translucent or cover only a small part. The Galley app's own window counts too.
- On all displays: when the screen is locked, the displays or the Mac sleep, the screen saver runs, or you choose Pause.

The agent looks for windows in front twice a second, and immediately when you change app or Space. A paused display keeps its last frame.

### Screen saver

**Install screen saver** copies `Galley.saver` to `~/Library/Screen Savers`. Then choose Galley in System Settings → Screen Saver. The saver runs at 30 fps.

macOS can run a screen saver without access to your settings file. The saver then shows Jungle at 4 pt.

### Still picture

**Freeze frame as wallpaper** draws one still of the current scene and sets it as the desktop picture on every display. It always uses the scene at 42 seconds, at the size of the main display. It does not capture the frame you see.

### Settings file

The app saves your choices in `~/Library/Application Support/Galley/settings.json` and tells the running agent to reload them. `wallpaperFPS` has no control in the app. You can edit it in the file, up to 120, and then restart the wallpaper.

## How it works

```
scene ──> grid of cells ──> Metal: background + blurred glow + glyphs ──> display
                       └──> CPU: the same picture ──> PNG
```

### From a scene to pixels

1. A scene is a Swift type that follows the `Plate` protocol. For each frame it gets a time and an empty grid, and it fills the grid. Each cell holds one character, a colour, a density and optional extra glow.
2. `GlyphAtlas` draws every character once, in SF Mono, into one strip of masks. It does this at startup, and again when the glyph size, the character set or the display scale changes.
3. `LiveRenderer` sends the grid to the GPU as a small texture with one pixel per cell. A compute shader blurs the light of the cells to make the glow.
4. A fragment shader draws one triangle that covers the display. For each pixel it mixes the background gradient, the glow and the character mask.

`StillRenderer` does the same work on the CPU for still pictures. The Metal shaders are compiled from source text when Galley starts, so the build has no shader step.

### Reef, Understory and Rooftop

These scenes keep no state. The seed, the time and the grid size decide every cell, so the same input always gives the same frame.

### Black Hole

The path of the light never changes, so Galley traces it only once for each grid size:

1. It follows four rays per cell backwards from the eye, through the curved space around a non-rotating black hole.
2. It stores each place where a ray crosses the disk. The disk shows above and below the shadow because the light bends around the hole.
3. For each frame, it moves the gas texture along its orbits and looks it up at the stored places. Gas near the hole moves faster than gas far away.
4. It adds the stars, the meteors and the planet.

The orbits would wind the texture into a tight spiral, so two copies of it fade in and out in turn. The side of the disk that moves toward you is brighter, as in real physics, but the effect is softened to keep the other side visible.

If Reduce Motion is on in macOS, the live Black Hole scene holds still. The other scenes do not check that setting.

### Jungle

Jungle runs on the engine in `Sources/AsciiCore/Wild`. Parts of the engine are ported from [ASCII Reef](https://github.com/a0s/ascii-reef). The scene and the animals are Galley's own.

1. **Simulate.** The scene moves in fixed steps of 1/60 second. Each animal decides what to do from its own random numbers and from the bodies near it. The tiger patrols, sniffs trunks, rests, soaks in the pool and sometimes comes close to look at you. The langur barks when a large animal comes near, and the flycatcher flies away.
2. **Pose.** The importer reads each animal's skeleton and animation clips from a `.glb` file. Clips for starts, stops and turns also carry the movement of the body, which keeps the feet from sliding.
3. **Draw.** The ground, trees and animals go into a grid with a depth value for each cell. Galley keeps a copy of the scenery that does not move and draws it again only when the view or the light changes enough.
4. **Choose characters.** Each material has a short set of characters from light to heavy. Edges get outlines, and thin things such as whiskers get strokes that follow their direction. A mask image marks the stripes, pale areas, eyes and nose.
5. **Finish.** The scene adds shadows, reflections in the pool, and the moon and fireflies at night.

Night falls between 19:00 and 20:00 and ends between 06:00 and 07:00, local time.

## Render without the app

`galley-render` writes frames from the command line. Build it with `swift build -c release` or `./build.sh`.

```bash
# list the scenes
./.build/release/galley-render --list

# one still, through the same Metal path as the wallpaper
./.build/release/galley-render --scene blackhole --time 26 --cell 4 --gpu --out frame.png

# a scene as plain text
./.build/release/galley-render --scene reef --ascii --cols 160 --rows 50

# average drawing time per frame
./.build/release/galley-render --scene blackhole --bench

# Jungle at 21:30 with only the tiger, at four times on one sheet
./.build/release/galley-render --scene jungle --hour 21.5 --only tiger --shots 2,6,12,20 --out sheet.png

# 48 numbered frames of Jungle
./.build/release/galley-render --scene jungle --frames 48 --fps 24 --out frames/jungle
```

Without `--gpu`, the tool uses the CPU renderer. Options such as `--hour`, `--only`, `--shots` and `--frames` work only with Jungle and the test scenes. Run `galley-render --help` for the full list.

## Tests

```bash
swift build -c release

# the 3D engine, importer, animals and scenery cache
./.build/release/wild-check

# every galley-render option, and its error cases
./Tests/galley-render-cli.sh

# the wallpaper pause; needs a logged-in Mac
swiftc -I .build/release -L .build/release -lAsciiCore Tests/wallpaper-pause.swift -o .build/check-pause
.build/check-pause
```

`wild-check` takes about a minute and a half on an M5 Pro. It simulates long stretches of Jungle to find faults such as sliding feet, blocked walks and sudden jumps in a pose.

## Project layout

| Path | What is in it |
| --- | --- |
| `Sources/AsciiCore` | The shared library: grid, glyphs, renderers, settings and scenes |
| `Sources/AsciiCore/Scenes` | Reef, Understory, Rooftop and Black Hole |
| `Sources/AsciiCore/Wild` | The 3D engine, the `.glb` importer, the animals and Jungle |
| `Sources/Galley` | The app |
| `Sources/GalleyAgent` | The wallpaper agent |
| `Sources/GalleySaver` | The screen saver |
| `Sources/galley-render` | The command-line renderer |
| `Sources/wild-check` | The engine checks |
| `Tests` | The other checks and the small test models |
| `assets/export` | The models that Galley loads |
| `assets/source` | The Blender files and the scripts that make the models |
| `tools/split_passes.py` | Converts Blender render passes for `galley-render --passes` |
| `design` | Early mockups and the code that drew them |
| `docs` | Guides and the media for this page |

### Add a scene

Write a type that follows `Plate`, then add it to `PlateCatalog.all` in `Sources/AsciiCore/Frame.swift`. It then appears in the app, the agent and the saver.

For a 3D place or an animal, read [docs/CREATURES.md](docs/CREATURES.md) and [docs/ASSETS.md](docs/ASSETS.md). [docs/V2.md](docs/V2.md) is the original design plan for the 3D engine. Some of it is not built, and its frame rates are out of date.

## Known limits

- A scene that you choose in the agent's menu is not saved. The next change in the app, or a restart, brings back the scene from the settings file.
- The wallpaper does not start by itself when you log in.
- The Animals list in the app also shows two test animals and an older version of the tiger. They are off by default.
- `assets/` has models for a second 3D place, Philmont, with a bear, a squirrel and a jay. Galley does not have that scene yet.

## Credits

- The 3D engine includes code from ASCII Reef by a0s, under the MIT License. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- The tiger, flycatcher, bear and jay are based on CC BY 4.0 models by Vavtrudner, Šimon Ustal, ucdavisterc and hendrikReyneke. [assets/LICENSES.md](assets/LICENSES.md) has the links and the changes.
- The langur, the squirrel and both places were made for Galley.
