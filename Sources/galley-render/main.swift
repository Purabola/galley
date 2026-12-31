import Foundation
import AppKit
import Metal
import AsciiCore

func usage() -> Never {
    print("""
    galley-render — render one still frame, a sheet or a sequence, read a scene as text, or measure it

      --scene <id>      reef | understory | rooftop | blackhole (V1) | test | stage (V2)
      --time <seconds>  scene time (default 12; 0 for --frames)
      --width <pt>      logical width (default 1512)
      --height <pt>     logical height (default 982)
      --scale <n>       pixels per point (default 2)
      --cell <pt>       glyph cell height in points (default 6)
      --detail <pt>     same as --cell (V2)
      --ramp <name>     engraving | raster | blocks (V1 override; V2 uses the plate's own ramp)
      --out <path>      output PNG, sheet, or folder for --frames (default frame.png)
      --gpu             render through the live Metal path
      --list            list scenes
      --ascii           print the glyph grid as text instead of writing a PNG
      --inkmap          with --ascii, also print an ink colour map and legend
      --cols <n>        grid columns for --ascii / --bench (default from width/cell)
      --rows <n>        grid rows for --ascii / --bench (default from height/cell)
      --bench           time plate.draw over 300 frames (default 300x110) and exit

    V2 scene tools (need a V2 scene; a V1 scene prints an error and exits 2):
      --seed <n>        scene seed (default 0x5EED0001)
      --hour <h>        hour of day 0..<24, sets the plate's clock
      --set <key>=<v>   repeatable: drift=F, <species>.on=true|false, <species>.count=N,
                        <species>.size=F, <species>.spread=F, <species>.<knob>=F|word
      --only <species>  turn every other species off
      --shots <t1,t2…>  one run, PNGs at those times laid out 2 columns, half size, time under each
      --frames <n> --fps <f>  n PNGs frame-000.png… into the --out folder, starting at --time
      --mesh            view the frame through the mesh debug view
      --depth           view the frame through the depth debug view
      --metrics         print fill, material counts, chars and per-species step/render cost, then exit
      --turnaround <species>  one animal alone on the stage, simulated to T (default 6) then frozen and
                        rendered from six eyes around it, in characters and as mesh, on a 2-row sheet:
                        [--time T] [--seed N] [--hour H] [--detail PT] --out file.png
      --footslide <species> measure how much the animal's feet slide while planted, by body motion and clip:
                        [--scene S] --time <seconds> [--seed N] [--hour H], prints a table and exits

    Pre-rendered Blender pass frames (tools/split_passes.py output):
      --passes <dir>    convert the pass frames in this folder into ASCII
      --frame <n>       with --passes: the frame number to render (default the first)
      --frames-out <dir>  with --passes: render every frame into this folder as frame-NNNN.png
      --pass-light <shade|diffdir>  with --passes: Shade.lum from the pass normal, or DiffDir luminance (default shade)
                        [--cell PT] [--width PT] [--height PT] [--scale N] --out file.png
    """)
    exit(2)
}

var sceneID = "reef"
var time = 12.0
var timeGiven = false
var width = 1512
var height = 982
var scale = 2.0
var cell = 6.0
var rampName = "engraving"
var out = "frame.png"
var outGiven = false
var useGPU = false
var ascii = false
var inkmap = false
var bench = false
var colsOverride: Int? = nil
var rowsOverride: Int? = nil

// V2 tool flags
var seed: UInt64 = 0x5EED_0001
var hour: Float? = nil
var options = SceneOptions()
var v2Flags: [String] = []
var shots: [Double]? = nil
var frameCount: Int? = nil
var fps: Double? = nil
var mesh = false
var depth = false
var metrics = false
var turnaround: String? = nil
var footslide: String? = nil
var passesDir: String? = nil
var passFrame: Int? = nil
var framesOut: String? = nil
var passLight: PassLight? = nil

var args = Array(CommandLine.arguments.dropFirst())
var i = 0
while i < args.count {
    let a = args[i]
    func value() -> String {
        i += 1
        guard i < args.count else { usage() }
        return args[i]
    }
    switch a {
    case "--scene": sceneID = value()
    case "--time":
        let v = value()
        time = Double(v) ?? time
        timeGiven = true
    case "--width": width = Int(value()) ?? width
    case "--height": height = Int(value()) ?? height
    case "--scale": scale = Double(value()) ?? scale
    case "--cell": cell = Double(value()) ?? cell
    case "--ramp": rampName = value()
    case "--out":
        out = value()
        outGiven = true
    case "--gpu": useGPU = true
    case "--ascii": ascii = true
    case "--inkmap": inkmap = true
    case "--bench": bench = true
    case "--cols": colsOverride = Int(value()) ?? colsOverride
    case "--rows": rowsOverride = Int(value()) ?? rowsOverride
    case "--list":
        for s in PlateCatalog.all {
            print("\(s.id)\t\(s.title)\t\(s.subtitle)")
        }
        exit(0)
    case "--seed":
        let v = value()
        guard let n = UInt64(v) else { failUsage("--seed must be a whole number, got '\(v)'") }
        seed = n
        v2Flags.append("--seed")
    case "--hour":
        let v = value()
        guard let h = Double(v), h.isFinite, h >= 0, h < 24 else {
            failUsage("--hour must be 0..<24, got '\(v)'")
        }
        hour = Float(h)
        v2Flags.append("--hour")
    case "--detail":
        let v = value()
        guard let d = Double(v), d.isFinite, d > 0 else {
            failUsage("--detail must be above 0, got '\(v)'")
        }
        cell = d
        v2Flags.append("--detail")
    case "--set":
        applySet(value(), to: &options)
        v2Flags.append("--set")
    case "--only":
        applyOnly(value(), to: &options)
        v2Flags.append("--only")
    case "--shots":
        shots = parseShots(value())
        v2Flags.append("--shots")
    case "--frames":
        let v = value()
        guard let n = Int(v), n >= 1, n <= 10_000 else {
            failUsage("--frames must be 1...10000, got '\(v)'")
        }
        frameCount = n
        v2Flags.append("--frames")
    case "--fps":
        let v = value()
        guard let f = Double(v), f.isFinite, f > 0, f <= 240 else {
            failUsage("--fps must be above 0 and at most 240, got '\(v)'")
        }
        fps = f
        v2Flags.append("--fps")
    case "--mesh":
        mesh = true
        depth = false
        v2Flags.append("--mesh")
    case "--depth":
        depth = true
        mesh = false
        v2Flags.append("--depth")
    case "--metrics":
        metrics = true
        v2Flags.append("--metrics")
    case "--turnaround":
        turnaround = value()
    case "--footslide":
        footslide = value()
    case "--passes":
        passesDir = value()
    case "--frame":
        let v = value()
        guard let n = Int(v), n >= 0 else {
            failUsage("--frame must be a whole number 0 or more, got '\(v)'")
        }
        passFrame = n
    case "--frames-out":
        framesOut = value()
    case "--pass-light":
        let v = value().lowercased()
        guard let l = PassLight(rawValue: v) else {
            failUsage("--pass-light must be shade or diffdir, got '\(v)'")
        }
        passLight = l
    default: usage()
    }
    i += 1
}

// MARK: --passes (pre-rendered Blender pass frames; independent of --scene)
if let passes = passesDir {
    if framesOut != nil && passFrame != nil {
        failUsage("--frame cannot be used with --frames-out")
    }
    if framesOut != nil && outGiven {
        failUsage("--frames-out cannot be used with --out")
    }
    let passOut = outGiven ? out : (framesOut == nil ? "passes.png" : out)
    runPassFrames(directory: passes, frameNumber: passFrame, framesOut: framesOut, out: passOut,
                  width: width, height: height, scale: scale, cell: cell, light: passLight ?? .shade)
}
if passFrame != nil || framesOut != nil || passLight != nil {
    failUsage("--frame, --frames-out and --pass-light need --passes <dir>")
}

if shots != nil && frameCount != nil {
    failUsage("--shots and --frames cannot be used together")
}
if frameCount != nil && fps == nil {
    failUsage("--frames needs --fps F")
}
if fps != nil && frameCount == nil {
    failUsage("--fps needs --frames N")
}
if shots != nil && !outGiven { out = "shots.png" }
if frameCount != nil && !outGiven { out = "frames" }
if turnaround != nil && !outGiven { out = "turnaround.png" }
if turnaround != nil && (shots != nil || frameCount != nil) {
    failUsage("--turnaround cannot be used with --shots or --frames")
}

// MARK: --turnaround (works on the stage place, whatever --scene says)
if let species = turnaround {
    let t = timeGiven ? time : 6
    let status = runTurnaround(species: species, time: t, seed: seed, hour: hour, cell: cell, scale: scale,
                               options: options, out: out)
    exit(status)
}

guard let sceneType = PlateCatalog.named(sceneID) else {
    FileHandle.standardError.write("unknown scene: \(sceneID)\n".data(using: .utf8)!)
    usage()
}

let plate = sceneType.make(seed)
let isV2 = plate is WildPlateProtocol
if !isV2, let flag = v2Flags.first {
    failUsage("\(flag) needs a V2 scene")
}

// The canvas and atlas come from the plate's own ramp; --ramp stays as an override for V1 only.
let ramp: GlyphRamp = isV2 ? plate.glyphRamp : (GlyphRamp.named(rampName) ?? .engraving)
let atlas = GlyphAtlas(ramp: ramp, pointSize: cell, scale: scale)
let pxW = Int(Double(width) * scale)
let pxH = Int(Double(height) * scale)

let renderer = StillRenderer(atlas: atlas, ramp: ramp)
let lay = renderer.layout(width: pxW, height: pxH)
let wild = plate as? WildPlateProtocol
if let h = hour, var w = wild {
    w.clockOverride = Clock(hour: h, day: 172)
}
plate.apply(options: options)

// Same cell shape the PNG path uses, so text and image grids agree.
let cellAspect = Double(atlas.cellW) / Double(atlas.cellH)

func makeCanvas(cols: Int, rows: Int) -> GlyphCanvas {
    GlyphCanvas(cols: cols, rows: rows, cellAspect: cellAspect, ramp: ramp.characters)
}

func glyphCharacter(_ canvas: GlyphCanvas, _ index: Int) -> Character {
    let glyph = canvas.cells[index].glyph
    guard glyph > 0, Int(glyph) <= canvas.ramp.count else { return " " }
    return canvas.ramp[Int(glyph) - 1]
}

/// Quantise ink to 4 bits per channel, packed into one key.
func inkKey(_ ink: Ink) -> Int {
    func nibble(_ v: Float) -> Int {
        Int((max(0, min(1, Double(v))) * 15).rounded())
    }
    return nibble(ink.r) << 8 | nibble(ink.g) << 4 | nibble(ink.b)
}

func hexString(_ ink: Ink) -> String {
    func byte(_ v: Float) -> Int {
        Int((max(0, min(1, Double(v))) * 255).rounded())
    }
    return String(format: "#%02X%02X%02X", byte(ink.r), byte(ink.g), byte(ink.b))
}

// MARK: --footslide

if let species = footslide {
    guard let wild else { failUsage("--footslide needs a V2 scene") }
    if metrics || shots != nil || frameCount != nil || bench || ascii {
        failUsage("--footslide cannot be used with --metrics, --shots, --frames, --bench or --ascii")
    }
    let status = runFootSlide(plate: plate, wild: wild, species: species, seconds: time,
                              options: options, seed: seed)
    exit(status)
}

// MARK: --metrics

if metrics {
    guard let wild else { failUsage("--metrics needs a V2 scene") }
    let status = runMetrics(plate: plate, wild: wild, info: sceneType, seed: seed, hour: hour, options: options,
                            cols: lay.cols, rows: lay.rows, cellAspect: cellAspect, ramp: ramp, time: time)
    exit(status)
}

// MARK: --bench

if bench {
    let cols = max(1, colsOverride ?? 300)
    let rows = max(1, rowsOverride ?? 110)
    let frames = 300
    let start = Date()
    for f in 0..<frames {
        var canvas = makeCanvas(cols: cols, rows: rows)
        plate.draw(time: Double(f) / 30.0, canvas: &canvas)
    }
    let ms = Date().timeIntervalSince(start) * 1000 / Double(frames)
    print(String(
        format: "scene %@: draw %.2f ms/frame (%dx%d, %d frames)",
        sceneType.id, ms, cols, rows, frames
    ))
    exit(0)
}

// MARK: --ascii

if ascii {
    let cols = max(1, colsOverride ?? lay.cols)
    let rows = max(1, rowsOverride ?? lay.rows)
    var canvas = makeCanvas(cols: cols, rows: rows)
    plate.draw(time: time, canvas: &canvas)

    var glyphLines: [String] = []
    glyphLines.reserveCapacity(rows)
    for y in 0..<rows {
        var line = ""
        line.reserveCapacity(cols)
        for x in 0..<cols {
            line.append(glyphCharacter(canvas, y * cols + x))
        }
        glyphLines.append(line)
    }
    print(glyphLines.joined(separator: "\n"))

    if inkmap {
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var letterFor: [Int: Int] = [:]
        var firstInk: [Int: Ink] = [:]
        var counts: [Int] = []
        var order: [Int] = []

        var inkLines: [String] = []
        inkLines.reserveCapacity(rows)
        for y in 0..<rows {
            var line = ""
            line.reserveCapacity(cols)
            for x in 0..<cols {
                let index = y * cols + x
                guard canvas.cells[index].glyph > 0 else {
                    line.append(".")
                    continue
                }
                let ink = canvas.cells[index].ink
                let key = inkKey(ink)
                if let slot = letterFor[key] {
                    counts[slot] += 1
                    line.append(letters[slot])
                } else if order.count < letters.count {
                    let slot = order.count
                    letterFor[key] = slot
                    firstInk[key] = ink
                    order.append(key)
                    counts.append(1)
                    line.append(letters[slot])
                } else {
                    line.append("?")
                }
            }
            inkLines.append(line)
        }

        print("")
        print(inkLines.joined(separator: "\n"))
        for (slot, key) in order.enumerated() {
            let hex = hexString(firstInk[key] ?? .clear)
            print("\(letters[slot]) = \(hex)  (\(counts[slot]) cells)")
        }
    }
    exit(0)
}

/// Draws one frame of a V2 run into a fresh canvas and, for the mesh or depth view, rebuilds it from the scene's
/// debug cells.
func captureCanvas(driver: V2Driver, wild: WildPlateProtocol, time t: Double, cols: Int, rows: Int) -> GlyphCanvas {
    var canvas = makeCanvas(cols: cols, rows: rows)
    driver.draw(time: t, into: &canvas)
    if mesh || depth {
        let view: DebugView = mesh ? .mesh : .depth
        return debugCanvas(wild.scene, view: view, cols: cols, rows: rows, cellAspect: cellAspect)
    }
    return canvas
}

// MARK: --shots (contact sheet)

if let times = shots {
    guard let wild else { failUsage("--shots needs a V2 scene") }
    let halfW = max(1, width / 2)
    let halfH = max(1, height / 2)
    let shotW = Int(Double(halfW) * scale)
    let shotH = Int(Double(halfH) * scale)
    let slot = renderer.layout(width: shotW, height: shotH)
    let driver = V2Driver(wild)
    var tiles: [(image: CGImage, label: String)] = []
    for t in times {
        let canvas = captureCanvas(driver: driver, wild: wild, time: t, cols: slot.cols, rows: slot.rows)
        let frozen = FrozenPlate(plate: plate, canvas: canvas)
        guard let image = renderer.image(plate: frozen, width: shotW, height: shotH, time: 0) else {
            FileHandle.standardError.write("render failed: shot at \(t) s\n".data(using: .utf8)!)
            exit(1)
        }
        tiles.append((image, String(format: "%.2f s", t)))
    }
    guard let sheet = makeContactSheet(tiles: tiles, columns: 2) else {
        FileHandle.standardError.write("contact sheet failed\n".data(using: .utf8)!)
        exit(1)
    }
    let url = URL(fileURLWithPath: out)
    do {
        try ensureParentDirectory(url)
        try writePNGImage(sheet, to: url)
    } catch {
        FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
    print("\(sceneType.id) · \(times.count) shots · \(slot.cols)×\(slot.rows) cells each · sheet \(sheet.width)×\(sheet.height) px")
    print(url.path)
    exit(0)
}

// MARK: --frames N --fps F

if let n = frameCount, let fps {
    guard let wild else { failUsage("--frames needs a V2 scene") }
    let startTime = timeGiven ? time : 0
    let dirURL = URL(fileURLWithPath: out)
    do {
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    } catch {
        FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
    let driver = V2Driver(wild)
    let started = Date()
    for f in 0..<n {
        let t = startTime + Double(f) / fps
        let canvas = captureCanvas(driver: driver, wild: wild, time: t, cols: lay.cols, rows: lay.rows)
        let frozen = FrozenPlate(plate: plate, canvas: canvas)
        let url = dirURL.appendingPathComponent(String(format: "frame-%03d.png", f))
        do {
            try grWritePlate(frozen, renderer: renderer, useGPU: useGPU, ramp: ramp, cell: cell, scale: scale,
                             width: pxW, height: pxH, time: 0, to: url)
        } catch {
            FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
            exit(1)
        }
    }
    let ms = Date().timeIntervalSince(started) * 1000
    print("\(sceneType.id) · \(n) frames at \(String(format: "%g", fps)) fps from \(String(format: "%g", startTime)) s · \(lay.cols)×\(lay.rows) cells · \(pxW)×\(pxH) · \(String(format: "%.0f", ms)) ms")
    print(dirURL.appendingPathComponent("frame-000.png").path)
    exit(0)
}

// MARK: single still

let start = Date()
let url = URL(fileURLWithPath: out)
do {
    if let wild, mesh || depth {
        var canvas = makeCanvas(cols: lay.cols, rows: lay.rows)
        let driver = V2Driver(wild)
        driver.draw(time: time, into: &canvas)
        let view: DebugView = mesh ? .mesh : .depth
        let viewCanvas = debugCanvas(wild.scene, view: view, cols: lay.cols, rows: lay.rows, cellAspect: cellAspect)
        let frozen = FrozenPlate(plate: plate, canvas: viewCanvas)
        try grWritePlate(frozen, renderer: renderer, useGPU: useGPU, ramp: ramp, cell: cell, scale: scale,
                         width: pxW, height: pxH, time: time, to: url)
    } else if useGPU {
        try ensureParentDirectory(url)
        guard let device = MTLCreateSystemDefaultDevice(),
              let live = LiveRenderer(device: device, ramp: ramp, cellPoints: cell, scale: scale),
              let image = live.snapshot(plate: plate, time: time, glowScale: 1, width: pxW, height: pxH)
        else {
            FileHandle.standardError.write("gpu render failed\n".data(using: .utf8)!)
            exit(1)
        }
        try writePNGImage(image, to: url)
    } else {
        try ensureParentDirectory(url)
        try renderer.writePNG(plate: plate, width: pxW, height: pxH, time: time, to: url)
    }
} catch {
    FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
    exit(1)
}

let ms = Date().timeIntervalSince(start) * 1000
print("\(sceneType.id) · \(lay.cols)×\(lay.rows) cells · cell \(atlas.cellW)×\(atlas.cellH) px · \(pxW)×\(pxH) · \(String(format: "%.0f", ms)) ms")
print(url.path)
