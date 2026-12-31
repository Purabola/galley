# Galley

ASCII plates for the Mac desktop, the screen saver and the wallpaper.

Scenes, drawn as character grids and composited on the GPU:

- **Reef** — a small school crossing a coral shelf at 04:12.
- **Understory** — fog, trunks and a mycelium pulse at 05:40.
- **Rooftop** — rain over a low skyline at 01:30.
- **Black Hole** — a tilted accretion disk bent round its shadow, blinking stars and short meteor showers. Repeats every 144 seconds.

## Build

```
./build.sh
```

This produces:

- `build/Galley.app` — the app, with the agent and the saver inside.
- `build/Galley.saver` — the screen saver bundle.

No Xcode is needed. Shaders compile at run time.

## Use

Open `build/Galley.app`.

- **Install screen saver** copies `Galley.saver` into `~/Library/Screen Savers` and restarts the saver host. Pick Galley in System Settings → Screen Saver.
- **Run as wallpaper** starts `GalleyAgent`. It draws a window on every display, one level above the desktop picture and below the icons. Its menu bar item switches plates, pauses, freezes a frame, or stops. It targets 60 fps by default (capped at 30 on battery or in Low Power Mode) and pauses on each display with an ordinary app window in front, even if the window is translucent or only covers part of the desktop. It also pauses when the screen is locked, the displays sleep, or the screen saver runs.
- **Freeze frame as wallpaper** renders a still at display resolution and sets it as the desktop picture on every screen.

Settings live in `~/Library/Application Support/Galley/settings.json`. The app, the saver and the agent all read it, so a change in the app applies to all three. `wallpaperFPS` sets the wallpaper frame rate (default 60).

## Render a frame without the app

```
./.build/release/galley-render --scene reef --time 12 --out frame.png
./.build/release/galley-render --scene reef --gpu --out frame-gpu.png
```

`--gpu` runs the same Metal path the live view uses. The plain form uses the CPU compositor.

## How it works

Each plate writes a grid of cells. A cell holds an ink colour, a glyph index and a glow weight. A Metal fragment shader samples a glyph atlas and paints one full-screen triangle. The glow is a blurred copy of the ink density, added under the glyphs.

A plate is a Swift type that paints into `GlyphCanvas` at a fixed cell size. Add one to `PlateCatalog.all` and it appears in the app, the saver and the agent.

## Known rough edges

- The art on Understory and Rooftop is a first pass.
- The app has an ad-hoc signature. First launch may need a right click → Open.
