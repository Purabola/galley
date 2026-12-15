import Foundation
import AppKit
import CoreGraphics
import AsciiCore

/// The sky behind a pass frame's cells: the same dark blue-black gradient the engine's test place uses.
struct PassSkyPlate: Plate {
    static var id: String { "passes" }
    static var title: String { "Pass frames" }
    static var subtitle: String { "" }

    init(seed: UInt64) {}

    var background: Backdrop { PassFrame.skyBackdrop }
    var glowStrength: Float { 0.34 }
    var glyphRamp: GlyphRamp { .ascii }
    func apply(options: SceneOptions) {}
    func draw(time: Double, canvas: inout GlyphCanvas) {}
}

private func passErrorMessage(_ error: Error) -> String {
    if let e = error as? PassFrameError { return e.message }
    return error.localizedDescription
}

/// `--passes <dir> [--frame N] [--frames-out dir] [--pass-light shade|diffdir] --out file.png`: converts pre-rendered
/// Blender pass frames into Galley ASCII frames. Every pass-folder or header error exits 2 with a message.
func runPassFrames(directory: String, frameNumber: Int?, framesOut: String?, out: String,
                   width: Int, height: Int, scale: Double, cell: Double, light: PassLight) -> Never {
    let dirURL = URL(fileURLWithPath: directory)
    let infos: [PassFrameInfo]
    do {
        infos = try PassFrame.frames(in: dirURL)
    } catch {
        failUsage("passes: \(passErrorMessage(error))")
    }

    let ramp = GlyphRamp.ascii
    let atlas = GlyphAtlas(ramp: ramp, pointSize: cell, scale: scale)
    let renderer = StillRenderer(atlas: atlas, ramp: ramp)
    let pxW = max(1, Int(Double(width) * scale))
    let pxH = max(1, Int(Double(height) * scale))
    let lay = renderer.layout(width: pxW, height: pxH)
    let cellAspect = Double(atlas.cellW) / Double(atlas.cellH)
    let look = ModelLook()
    let sky = PassSkyPlate(seed: 0)

    func canvas(for info: PassFrameInfo) -> GlyphCanvas {
        let frame: PassFrame
        do {
            frame = try PassFrame.load(info)
        } catch {
            failUsage("passes: \(passErrorMessage(error))")
        }
        return frame.canvas(cols: lay.cols, rows: lay.rows, cellAspect: cellAspect, ramp: ramp, look: look,
                            light: light)
    }

    func write(_ canvas: GlyphCanvas, to url: URL) {
        do {
            try ensureParentDirectory(url)
            let frozen = FrozenPlate(plate: sky, canvas: canvas)
            try renderer.writePNG(plate: frozen, width: pxW, height: pxH, time: 0, to: url)
        } catch {
            FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    if let dir = framesOut {
        let outDir = URL(fileURLWithPath: dir)
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
            exit(1)
        }
        for (index, info) in infos.enumerated() {
            let canvas = canvas(for: info)
            let number = info.frameNumber ?? (index + 1)
            let url = outDir.appendingPathComponent(String(format: "frame-%04d.png", number))
            write(canvas, to: url)
        }
        print("passes · \(infos.count) frame(s) · \(lay.cols)×\(lay.rows) cells · \(pxW)×\(pxH) px · light \(light.rawValue)")
        let firstNumber = infos.first?.frameNumber ?? 1
        print(outDir.appendingPathComponent(String(format: "frame-%04d.png", firstNumber)).path)
        exit(0)
    }

    let info: PassFrameInfo
    do {
        info = try PassFrame.select(frame: frameNumber, in: infos)
    } catch {
        failUsage("passes: \(passErrorMessage(error))")
    }
    let canvas = canvas(for: info)
    let url = URL(fileURLWithPath: out)
    write(canvas, to: url)
    print("passes · \(info.name) · \(lay.cols)×\(lay.rows) cells · \(pxW)×\(pxH) px · light \(light.rawValue)")
    print(url.path)
    exit(0)
}
