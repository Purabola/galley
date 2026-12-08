import Foundation
import AppKit
import Metal
import AsciiCore

func usage() -> Never {
    print("""
    galley-render — render one still frame, or read a scene as text

      --scene <id>      reef | understory | rooftop
      --time <seconds>  scene time (default 12)
      --width <pt>      logical width (default 1512)
      --height <pt>     logical height (default 982)
      --scale <n>       pixels per point (default 2)
      --cell <pt>       glyph cell height in points (default 13)
      --ramp <name>     engraving | raster | blocks (default engraving)
      --out <path>      output PNG (default frame.png)
      --gpu             render through the live Metal path
      --list            list scenes
      --ascii           print the glyph grid as text instead of writing a PNG
      --inkmap          with --ascii, also print an ink colour map and legend
      --cols <n>        grid columns for --ascii / --bench (default from width/cell)
      --rows <n>        grid rows for --ascii / --bench (default from height/cell)
      --bench           time plate.draw over 300 frames (default 300x110) and exit
    """)
    exit(2)
}

var sceneID = "reef"
var time = 12.0
var width = 1512
var height = 982
var scale = 2.0
var cell = 12.0
var rampName = "engraving"
var out = "frame.png"
var useGPU = false
var ascii = false
var inkmap = false
var bench = false
var colsOverride: Int? = nil
var rowsOverride: Int? = nil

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
    case "--time": time = Double(value()) ?? time
    case "--width": width = Int(value()) ?? width
    case "--height": height = Int(value()) ?? height
    case "--scale": scale = Double(value()) ?? scale
    case "--cell": cell = Double(value()) ?? cell
    case "--ramp": rampName = value()
    case "--out": out = value()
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
    default: usage()
    }
    i += 1
}

guard let sceneType = PlateCatalog.named(sceneID) else {
    FileHandle.standardError.write("unknown scene: \(sceneID)\n".data(using: .utf8)!)
    usage()
}

let ramp = GlyphRamp.named(rampName) ?? .engraving
let atlas = GlyphAtlas(ramp: ramp, pointSize: cell, scale: scale)
let pxW = Int(Double(width) * scale)
let pxH = Int(Double(height) * scale)

let renderer = StillRenderer(atlas: atlas, ramp: ramp)
let lay = renderer.layout(width: pxW, height: pxH)
let plate = sceneType.make(0x5EED_0001)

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

let start = Date()
let url = URL(fileURLWithPath: out)
do {
    if useGPU {
        guard let device = MTLCreateSystemDefaultDevice(),
              let live = LiveRenderer(device: device, ramp: ramp, cellPoints: cell, scale: scale),
              let image = live.snapshot(plate: plate, time: time, glowScale: 1, width: pxW, height: pxH)
        else {
            FileHandle.standardError.write("gpu render failed\n".data(using: .utf8)!)
            exit(1)
        }
        try writePNGImage(image, to: url)
    } else {
        try renderer.writePNG(plate: plate, width: pxW, height: pxH, time: time, to: url)
    }
} catch {
    FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
    exit(1)
}

let ms = Date().timeIntervalSince(start) * 1000
print("\(sceneType.id) · \(lay.cols)×\(lay.rows) cells · cell \(atlas.cellW)×\(atlas.cellH) px · \(pxW)×\(pxH) · \(String(format: "%.0f", ms)) ms")
print(url.path)
