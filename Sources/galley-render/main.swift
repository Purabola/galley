import Foundation
import AppKit
import Metal
import AsciiCore

func usage() -> Never {
    print("""
    galley-render — render one still frame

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
