import Foundation
import Dispatch
import AppKit
import Metal
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import simd
import AsciiCore

// Helpers for the V2 artist tools in galley-render: option parsing, driving a WildPlate over time,
// frozen snapshots, debug views, contact sheets and metrics.

func failUsage(_ message: String) -> Never {
    FileHandle.standardError.write("error: \(message)\n".data(using: .utf8)!)
    exit(2)
}

func grFormat(_ v: Float) -> String {
    String(format: "%g", v)
}

func speciesKeys() -> String {
    let keys = Creatures.all.map { $0.species.key }
    return keys.isEmpty ? "none" : keys.joined(separator: ", ")
}

/// Applies one `--set key=value` to the scene options, or exits 2 with a message naming the bad key or value.
func applySet(_ pair: String, to options: inout SceneOptions) {
    guard let eq = pair.firstIndex(of: "=") else {
        failUsage("--set takes key=value, not '\(pair)'")
    }
    let key = String(pair[..<eq])
    let value = String(pair[pair.index(after: eq)...])
    let known = speciesKeys()

    if key == "drift" {
        let lo = SceneOptions.drifts.lowerBound, hi = SceneOptions.drifts.upperBound
        guard let v = Float(value), v.isFinite else {
            failUsage("drift: '\(value)' is not a number (valid: 0 off, or \(grFormat(lo))...\(grFormat(hi)))")
        }
        guard v == 0 || SceneOptions.drifts.contains(v) else {
            failUsage("drift \(value) is out of range (valid: 0 off, or \(grFormat(lo))...\(grFormat(hi)))")
        }
        options.drift = v
        return
    }

    guard let dot = key.firstIndex(of: ".") else {
        failUsage("unknown setting '\(key)' (valid: drift, <species>.on, .count, .size, .spread or a species knob; species: \(known))")
    }
    let spKey = String(key[..<dot])
    let field = String(key[key.index(after: dot)...])
    guard let type = Creatures.all.first(where: { $0.species.key == spKey }) else {
        failUsage("unknown species '\(spKey)' (species: \(known))")
    }
    let species = type.species
    var so = options.species[spKey] ?? SpeciesOptions()

    func number(_ name: String, _ range: ClosedRange<Float>) -> Float {
        guard let v = Float(value), v.isFinite else {
            failUsage("\(spKey).\(name): '\(value)' is not a number (valid: \(grFormat(range.lowerBound))...\(grFormat(range.upperBound)))")
        }
        guard range.contains(v) else {
            failUsage("\(spKey).\(name) \(value) is out of range (valid: \(grFormat(range.lowerBound))...\(grFormat(range.upperBound)))")
        }
        return v
    }

    switch field {
    case "on":
        switch value.lowercased() {
        case "true", "on", "yes", "1": so.on = true
        case "false", "off", "no", "0": so.on = false
        default: failUsage("\(spKey).on must be true or false, got '\(value)'")
        }
    case "count":
        let most = min(max(species.most, 1), Troupe.mostAnimals)
        guard let n = Int(value), (1...most).contains(n) else {
            failUsage("\(spKey).count must be 1...\(most), got '\(value)'")
        }
        so.count = n
    case "size":
        so.size = number("size", SceneOptions.sizes)
    case "spread":
        so.spread = number("spread", SceneOptions.spreads)
    default:
        let knobs = species.knobs.filter { !$0.tool }
        guard let knob = knobs.first(where: { $0.key == field }) else {
            let names = knobs.map(\.key)
            failUsage("unknown knob '\(field)' for \(spKey) (knobs: \(names.isEmpty ? "none" : names.joined(separator: ", ")))")
        }
        switch knob.kind {
        case .amount(let range):
            so.knobs[field] = number(field, range)
        case .level(let range, _):
            so.knobs[field] = number(field, range)
        case .choice(let words):
            guard words.contains(value) else {
                failUsage("\(spKey).\(field) must be one of \(words.joined(separator: ", ")), got '\(value)'")
            }
            so.choices[field] = value
        }
    }
    options.species[spKey] = so
}

/// Applies `--only <species>`: every other species off, this one on.
func applyOnly(_ name: String, to options: inout SceneOptions) {
    guard let chosen = Creatures.all.first(where: { $0.species.key == name }) else {
        failUsage("unknown species '\(name)' (species: \(speciesKeys()))")
    }
    for type in Creatures.all {
        let k = type.species.key
        var so = options.species[k] ?? SpeciesOptions()
        so.on = (k == chosen.species.key)
        options.species[k] = so
    }
}

/// Parses `--shots t1,t2,...` (seconds, ascending).
func parseShots(_ text: String) -> [Double] {
    let parts = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    guard !parts.isEmpty else { failUsage("--shots takes seconds t1,t2,... ascending, got '\(text)'") }
    var times: [Double] = []
    var last = -Double.infinity
    for part in parts {
        guard let v = Double(part.trimmingCharacters(in: .whitespaces)), v.isFinite, v >= 0 else {
            failUsage("--shots takes seconds t1,t2,... ascending, got '\(text)'")
        }
        guard v >= last else {
            failUsage("--shots times must be ascending, got '\(text)'")
        }
        last = v
        times.append(v)
    }
    return times
}

// MARK: - driving a V2 plate

/// Steps a WildPlate over time through its own `draw`, in chunks of at most 2 s so WildPlate's long-gap rule
/// (only the last two seconds after a pause over five) never skips part of the run.
final class V2Driver {
    let wild: WildPlateProtocol
    private var last: Double?

    init(_ wild: WildPlateProtocol) { self.wild = wild }

    func draw(time raw: Double, into canvas: inout GlyphCanvas) {
        let t = raw.isFinite ? max(raw, 0) : 0
        if let prev = last, t > prev {
            var p = prev + 2.0
            if p < t - 1e-9 {
                var scratch = GlyphCanvas(cols: canvas.cols, rows: canvas.rows, cellAspect: canvas.cellAspect, ramp: canvas.ramp)
                while p < t - 1e-9 {
                    wild.draw(time: p, canvas: &scratch)
                    p += 2.0
                }
            }
        }
        wild.draw(time: t, canvas: &canvas)
        last = t
    }
}

/// A plate that returns a canvas already drawn: lets StillRenderer and LiveRenderer paint a captured frame,
/// a mesh view or a depth view the same way they paint any plate.
struct FrozenPlate: Plate {
    static var id: String { "snapshot" }
    static var title: String { "Snapshot" }
    static var subtitle: String { "" }

    let background: Backdrop
    let glowStrength: Float
    let baseRamp: GlyphRamp
    let cells: [Cell]
    let cols: Int
    let rows: Int
    let rampChars: [Character]

    init(seed: UInt64) {
        background = Backdrop(top: .clear, bottom: .clear)
        glowStrength = 0
        baseRamp = .ascii
        cells = []
        cols = 0
        rows = 0
        rampChars = GlyphRamp.ascii.characters
    }

    init(plate: Plate, canvas: GlyphCanvas) {
        background = plate.background
        glowStrength = plate.glowStrength
        baseRamp = plate.glyphRamp
        cells = canvas.cells
        cols = canvas.cols
        rows = canvas.rows
        rampChars = canvas.ramp
    }

    func apply(options: SceneOptions) {}

    func draw(time: Double, canvas: inout GlyphCanvas) {
        if canvas.cols == cols && canvas.rows == rows && canvas.ramp == rampChars {
            canvas.cells = cells
            return
        }
        for y in 0..<min(rows, canvas.rows) {
            for x in 0..<min(cols, canvas.cols) {
                let s = cells[y * cols + x]
                guard s.glyph > 0, Int(s.glyph) <= rampChars.count else { continue }
                let idx = canvas.glyphIndex(of: rampChars[Int(s.glyph) - 1])
                guard idx > 0 else { continue }
                canvas.put(x: x, y: y, glyph: idx, ink: s.ink, density: s.density)
            }
        }
    }
}

/// Builds a canvas from a WildScene debug view (mesh or depth).
func debugCanvas(_ scene: WildScene, view: DebugView, cols: Int, rows: Int, cellAspect: Double) -> GlyphCanvas {
    let ramp = GlyphRamp.ascii
    var canvas = GlyphCanvas(cols: cols, rows: rows, cellAspect: cellAspect, ramp: ramp.characters)
    let cells = scene.debugCells(view)
    let sc = min(cols, scene.cols), sr = min(rows, scene.rows)
    for y in 0..<sr {
        for x in 0..<sc {
            let i = y * scene.cols + x
            guard i < cells.count else { continue }
            let g = cells[i].glyph
            guard g >= 32 && g <= 126 else { continue }
            let c = cells[i].color
            canvas.put(x: x, y: y, glyph: g - 31, ink: Ink(r: c.x, g: c.y, b: c.z),
                       density: WildScene.inkWeight(g))
        }
    }
    return canvas
}

// MARK: - turnaround sheet

/// A canvas holding the last render of a scene: its glyphs, colours and ink, as the saver draws them.
func sceneCanvas(_ scene: WildScene, cols: Int, rows: Int, cellAspect: Double, ramp: GlyphRamp = .ascii) -> GlyphCanvas {
    var canvas = GlyphCanvas(cols: cols, rows: rows, cellAspect: cellAspect, ramp: ramp.characters)
    let sc = min(cols, scene.cols), sr = min(rows, scene.rows)
    for y in 0..<sr {
        for x in 0..<sc {
            let i = y * scene.cols + x
            guard i < scene.glyphs.count else { continue }
            let g = scene.glyphs[i]
            guard g >= 32 && g <= 126 else { continue }
            let c = scene.colors[i]
            canvas.put(x: x, y: y, glyph: g - 31, ink: Ink(r: c.x, g: c.y, b: c.z),
                       density: i < scene.ink.count ? scene.ink[i] : 1)
        }
    }
    return canvas
}

/// One eye `4 × radius` from the centre, from `dir`, looking at it, `fill` of the picture's height across the
/// bounding ball (its diameter `2 × radius` next to `rows × d / focal`), no haze.
func turnaroundEye(_ dir: V3, at centre: V3, radius: Float, cols: Int, rows: Int, aspect: Float, fill: Float) -> Camera {
    var c = Camera()
    let r = max(radius, 0.01)
    let d = 4 * r
    let dirN = norm(dir, V3(1, 0, 0))
    c.pos = centre + dirN * d
    c.fwd = -dirN
    c.right = norm(simd_cross(c.fwd, V3(0, 1, 0)), V3(1, 0, 0))
    c.up = simd_cross(c.right, c.fwd)
    c.aspect = aspect
    c.focal = fill * Float(rows) * d / (2 * r)
    c.cx = Float(cols) / 2
    c.cy = Float(rows) / 2
    c.hazeFrom = 1e9
    return c
}

/// The box of one species' drawn cells in the scene's last frame, as cell edges `(left, top, right, bottom)` in the
/// grid's cell units; nil when the species drew nothing.
func turnaroundBox(_ scene: WildScene, species key: String) -> (x0: Float, y0: Float, x1: Float, y1: Float)? {
    let cols = scene.cols, rows = scene.rows
    let who = scene.cellSpecies()
    var c0 = Int.max, r0 = Int.max, c1 = Int.min, r1 = Int.min
    for r in 0..<rows {
        for c in 0..<cols {
            let i = r * cols + c
            guard i < who.count, i < scene.glyphs.count, who[i] == key, scene.glyphs[i] != 0 else { continue }
            if c < c0 { c0 = c }
            if c > c1 { c1 = c }
            if r < r0 { r0 = r }
            if r > r1 { r1 = r }
        }
    }
    guard c1 >= c0, r1 >= r0 else { return nil }
    return (Float(c0), Float(r0), Float(c1 + 1), Float(r1 + 1))
}

/// Reframes `cam` so `box` fills `heightFill` of the rows or `widthFill` of the columns, whichever limit is hit
/// first, and its centre sits in the middle of the tile: scales the focal and shifts the principal point, which
/// scales and moves the projection exactly. The eye stays where it is, pointed the same way.
func turnaroundFit(_ cam: Camera, box: (x0: Float, y0: Float, x1: Float, y1: Float), cols: Int, rows: Int,
                   heightFill: Float, widthFill: Float) -> Camera {
    var c = cam
    let bw = max(box.x1 - box.x0, 1e-3), bh = max(box.y1 - box.y0, 1e-3)
    let s = min(heightFill * Float(rows) / bh, widthFill * Float(cols) / bw)
    guard s.isFinite, s > 0, s < 1e6, cam.focal.isFinite, cam.focal > 0 else { return c }
    let midX = (box.x0 + box.x1) * 0.5, midY = (box.y0 + box.y1) * 0.5
    let focal = cam.focal * s
    let cx = Float(cols) * 0.5 - s * (midX - cam.cx)
    let cy = Float(rows) * 0.5 - s * (midY - cam.cy)
    guard focal.isFinite, cx.isFinite, cy.isFinite else { return c }
    c.focal = focal
    c.cx = cx
    c.cy = cy
    return c
}

/// `--turnaround <species>`: the species alone on the stage, simulated to `time` and frozen, then watched from six
/// eyes around it: the top row in characters as the saver draws them, the bottom row the same views through
/// `debugCells(.mesh)`. Each view is fitted to the cells the animal actually drew: the animal alone, no scenery,
/// filling 0.85 of the tile height or 0.9 of its width, whichever limit is hit first, centred. Returns the exit
/// status.
func runTurnaround(species key: String, time rawTime: Double, seed: UInt64, hour: Float?, cell: Double, scale: Double,
                   options base: SceneOptions, out: String) -> Int32 {
    guard let type = Creatures.all.first(where: { $0.species.key == key }) else {
        failUsage("unknown species '\(key)' (species: \(speciesKeys()))")
    }
    let ramp = GlyphRamp.ascii
    let atlas = GlyphAtlas(ramp: ramp, pointSize: cell, scale: scale)
    let renderer = StillRenderer(atlas: atlas, ramp: ramp)
    let tileW = max(1, Int((504.0 * scale).rounded()))
    let tileH = max(1, Int((328.0 * scale).rounded()))
    let layout = renderer.layout(width: tileW, height: tileH)
    let cellAspect = Double(atlas.cellW) / Double(atlas.cellH)

    var opts = base
    for kind in Creatures.all {
        let k = kind.species.key
        var so = opts.species[k] ?? SpeciesOptions()
        so.on = (k == key)
        if k == key { so.count = 1 }
        opts.species[k] = so
    }

    guard let stageInfo = PlateCatalog.named("stage"), var plate = stageInfo.make(seed) as? WildPlateProtocol else {
        failUsage("the stage place is missing")
    }
    plate.clockOverride = hour.map { Clock(hour: $0, day: 172) } ?? Clock()
    plate.apply(options: opts)

    let t = rawTime.isFinite ? max(rawTime, 0) : 0
    var scratch = GlyphCanvas(cols: layout.cols, rows: layout.rows, cellAspect: cellAspect, ramp: ramp.characters)
    plate.draw(time: t, canvas: &scratch)
    let scene = plate.scene

    // The bounding ball is measured once and the scene is frozen from there: all six eyes see the same instant.
    guard let ball = scene.bounds(of: key) else {
        failUsage("species '\(key)' is not on the stage")
    }
    let f = norm(V3(ball.facing.x, 0, ball.facing.z), V3(1, 0, 0))
    let left = norm(simd_cross(V3(0, 1, 0), f), V3(0, 0, -1))
    let elev: Float = 30 * .pi / 180
    let flat = norm(f + left, f)
    let fromAbove = norm(flat * cos(elev) + V3(0, 1, 0) * sin(elev), flat)
    let views: [(name: String, dir: V3)] = [
        ("front", f),
        ("front-left three-quarter", norm(f + left, f)),
        ("left side", left),
        ("back-left three-quarter", norm(-f + left, left)),
        ("back", -f),
        ("front three-quarter from above (30°)", fromAbove),
    ]

    var tiles: [(image: CGImage, label: String)] = []
    var meshTiles: [(image: CGImage, label: String)] = []
    for v in views {
        var cam = turnaroundEye(v.dir, at: ball.centre, radius: ball.radius, cols: layout.cols, rows: layout.rows,
                                aspect: scene.grid.cellAspect, fill: 0.8)
        // The animal alone, then fitted to the cells it actually drew; the bounding-ball eye stands when nothing is.
        // Cells snap to the grid, so the fit can land on either side of the target and jitter: every framing tried is
        // measured and the one closest to the limit (0.85 of the rows or 0.9 of the columns, whichever comes first)
        // is rendered at the end.
        scene.render(eye: cam, animalsOnly: true)
        var best: (cam: Camera, score: Float)? = nil
        for _ in 0..<8 {
            guard let box = turnaroundBox(scene, species: key) else { break }
            let bh = box.y1 - box.y0, bw = box.x1 - box.x0
            let lim = max(bh / (0.85 * Float(max(layout.rows, 1))), bw / (0.9 * Float(max(layout.cols, 1))))
            let score = abs(lim - 1) + (lim > 1 ? 0.001 : 0)
            if best == nil || score < best!.score - 1e-5 {
                best = (cam, score)
            }
            if score <= 0.02 { break }
            let fitted = turnaroundFit(cam, box: box, cols: layout.cols, rows: layout.rows,
                                       heightFill: 0.85, widthFill: 0.9)
            let same = abs(fitted.focal - cam.focal) <= 1e-4 * max(abs(cam.focal), 1e-6)
                && abs(fitted.cx - cam.cx) < 0.02 && abs(fitted.cy - cam.cy) < 0.02
            if same { break }
            cam = fitted
            scene.render(eye: cam, animalsOnly: true)
        }
        if let b = best, b.cam.focal != cam.focal || b.cam.cx != cam.cx || b.cam.cy != cam.cy {
            cam = b.cam
            scene.render(eye: cam, animalsOnly: true)
        }
        if let box = turnaroundBox(scene, species: key) {
            let bh = (box.y1 - box.y0) / Float(max(layout.rows, 1))
            let bw = (box.x1 - box.x0) / Float(max(layout.cols, 1))
            print(String(format: "%@ · fills %.0f%% of height, %.0f%% of width", v.name, bh * 100, bw * 100))
        }
        let chars = sceneCanvas(scene, cols: layout.cols, rows: layout.rows, cellAspect: cellAspect)
        let frozenChars = FrozenPlate(plate: plate, canvas: chars)
        guard let image = renderer.image(plate: frozenChars, width: tileW, height: tileH, time: 0) else {
            FileHandle.standardError.write("render failed: turnaround view \(v.name)\n".data(using: .utf8)!)
            return 1
        }
        tiles.append((image, v.name))

        let meshCanvas = debugCanvas(scene, view: .mesh, cols: layout.cols, rows: layout.rows, cellAspect: cellAspect)
        let frozenMesh = FrozenPlate(plate: plate, canvas: meshCanvas)
        guard let meshImage = renderer.image(plate: frozenMesh, width: tileW, height: tileH, time: 0) else {
            FileHandle.standardError.write("render failed: turnaround mesh view \(v.name)\n".data(using: .utf8)!)
            return 1
        }
        meshTiles.append((meshImage, v.name))
    }

    let title = "\(type.species.title) (\(key)) · time \(grFormat(Float(t))) s · seed \(seed)"
    guard let sheet = makeTurnaroundSheet(title: title, tiles: tiles + meshTiles, columns: views.count) else {
        FileHandle.standardError.write("turnaround sheet failed\n".data(using: .utf8)!)
        return 1
    }
    let url = URL(fileURLWithPath: out)
    do {
        try ensureParentDirectory(url)
        try writePNGImage(sheet, to: url)
    } catch {
        FileHandle.standardError.write("render failed: \(error)\n".data(using: .utf8)!)
        return 1
    }
    print("\(key) · turnaround · \(views.count) views × 2 rows · \(layout.cols)×\(layout.rows) cells each · tile \(tileW)×\(tileH) px · sheet \(sheet.width)×\(sheet.height) px")
    print(url.path)
    return 0
}

/// The turnaround sheet: a title across the top, then rows of tiles with the view name under each.
func makeTurnaroundSheet(title: String, tiles: [(image: CGImage, label: String)], columns: Int = 6) -> CGImage? {
    guard !tiles.isEmpty, columns > 0 else { return nil }
    let tileW = tiles.map { $0.image.width }.max() ?? 1
    let tileH = tiles.map { $0.image.height }.max() ?? 1
    let pad = max(8, tileH / 41)
    let titleSize = max(CGFloat(14), CGFloat(tileH) / 18)
    let labelSize = max(CGFloat(11), CGFloat(tileH) / 26)
    let titleFont = NSFont.monospacedSystemFont(ofSize: titleSize, weight: .semibold)
    let labelFont = NSFont.monospacedSystemFont(ofSize: labelSize, weight: .regular)
    let titleH = Int((titleSize * 2.0).rounded())
    let labelH = Int((labelSize * 1.9).rounded())
    let rows = (tiles.count + columns - 1) / columns
    let totalW = pad + columns * (tileW + pad)
    let totalH = pad + titleH + rows * (tileH + labelH + pad)
    guard let ctx = CGContext(
        data: nil, width: totalW, height: totalH, bitsPerComponent: 8, bytesPerRow: totalW * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
    ctx.interpolationQuality = .none
    ctx.textMatrix = .identity

    func text(_ string: String, font: NSFont, color: NSColor, centerX: CGFloat, bottom: CGFloat, height: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let baseline = bottom + (height - (font.ascender - font.descender)) / 2 - font.descender
        var x = centerX - width / 2
        if x < CGFloat(pad) / 2 { x = CGFloat(pad) / 2 }
        ctx.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, ctx)
    }

    let titleBottom = CGFloat(totalH - pad - titleH)
    text(title, font: titleFont, color: NSColor(white: 0.95, alpha: 1), centerX: CGFloat(totalW) / 2,
         bottom: titleBottom, height: CGFloat(titleH))
    for (i, tile) in tiles.enumerated() {
        let col = i % columns
        let row = i / columns
        let x = pad + col * (tileW + pad)
        let top = totalH - pad - titleH - row * (tileH + labelH + pad)
        ctx.draw(tile.image, in: CGRect(x: x, y: top - tileH, width: tileW, height: tileH))
        text(tile.label, font: labelFont, color: NSColor(white: 0.82, alpha: 1),
             centerX: CGFloat(x) + CGFloat(tileW) / 2, bottom: CGFloat(top - tileH - labelH), height: CGFloat(labelH))
    }
    return ctx.makeImage()
}

// MARK: - output

func ensureParentDirectory(_ url: URL) throws {
    let dir = url.deletingLastPathComponent()
    if !dir.path.isEmpty && dir.path != "." && !FileManager.default.fileExists(atPath: dir.path) {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

func grWritePlate(_ plate: Plate, renderer: StillRenderer, useGPU: Bool, ramp: GlyphRamp, cell: Double, scale: Double,
                  width: Int, height: Int, time: Double, to url: URL) throws {
    try ensureParentDirectory(url)
    if useGPU {
        guard let device = MTLCreateSystemDefaultDevice(),
              let live = LiveRenderer(device: device, ramp: ramp, cellPoints: cell, scale: scale),
              let image = live.snapshot(plate: plate, time: time, glowScale: 1, width: width, height: height)
        else {
            throw NSError(domain: "Galley", code: 4, userInfo: [NSLocalizedDescriptionKey: "gpu render failed"])
        }
        try writePNGImage(image, to: url)
    } else {
        try renderer.writePNG(plate: plate, width: width, height: height, time: time, to: url)
    }
}

// MARK: - contact sheet

func makeContactSheet(tiles: [(image: CGImage, label: String)], columns: Int = 2, padding: Int = 16) -> CGImage? {
    guard !tiles.isEmpty, columns > 0 else { return nil }
    let tileW = tiles.map { $0.image.width }.max() ?? 1
    let tileH = tiles.map { $0.image.height }.max() ?? 1
    let fontSize = max(CGFloat(12), CGFloat(tileH) / 22)
    let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    let labelH = Int((fontSize * 1.9).rounded())
    let rows = (tiles.count + columns - 1) / columns
    let totalW = padding + columns * (tileW + padding)
    let totalH = padding + rows * (tileH + labelH + padding)
    guard let ctx = CGContext(
        data: nil, width: totalW, height: totalH, bitsPerComponent: 8, bytesPerRow: totalW * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
    ctx.interpolationQuality = .none
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(white: 0.92, alpha: 1)
    ]
    for (i, tile) in tiles.enumerated() {
        let col = i % columns
        let row = i / columns
        let x = padding + col * (tileW + padding)
        let cellTop = totalH - padding - row * (tileH + labelH + padding)
        let imageRect = CGRect(x: x, y: cellTop - tileH, width: tileW, height: tileH)
        ctx.draw(tile.image, in: imageRect)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: tile.label, attributes: attrs))
        let areaBottom = CGFloat(cellTop - tileH - labelH)
        let baseline = areaBottom + (CGFloat(labelH) - (font.ascender - font.descender)) / 2 - font.descender
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: CGFloat(x) + CGFloat(padding / 2), y: baseline)
        CTLineDraw(line, ctx)
    }
    return ctx.makeImage()
}

// MARK: - metrics

func grMaterialName(_ id: UInt8) -> String {
    if id == Mat.empty { return "empty" }
    if id == Mat.direct { return "direct" }
    if id == Mat.ground { return "ground" }
    if id == Mat.rock { return "rock" }
    if id == Mat.water { return "water" }
    if id == Mat.trunk { return "trunk" }
    if id == Mat.foliage { return "foliage" }
    if id == Mat.grass { return "grass" }
    if id == Mat.sky { return "sky" }
    if id == Mat.prop { return "prop" }
    if id == Mat.creature { return "creature" }
    return "mat\(id)"
}

func grMedian(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    let n = s.count
    return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
}

/// `--metrics`: fill, material counts, chars of the frame at `time`, then the median step and render cost of each
/// species present, alone in the same place and grid at its current count, over 120 frames.
func runMetrics(plate: Plate, wild: WildPlateProtocol, info: PlateInfo, seed: UInt64, hour: Float?,
                options: SceneOptions, cols: Int, rows: Int, cellAspect: Double, ramp: GlyphRamp,
                time: Double) -> Int32 {
    var canvas = GlyphCanvas(cols: cols, rows: rows, cellAspect: cellAspect, ramp: ramp.characters)
    let driver = V2Driver(wild)
    driver.draw(time: time, into: &canvas)
    let scene = wild.scene

    let f = scene.fill()
    print(String(format: "fill %.1f%%", f.filled * 100))
    for id in f.byMaterial.keys.sorted() {
        print("material \(grMaterialName(id)) \(f.byMaterial[id] ?? 0)")
    }
    print("chars \(scene.charCount)")

    for troupe in scene.troupes {
        let key = troupe.species.key
        let count = troupe.count
        var iso = options
        for type in Creatures.all {
            let k = type.species.key
            var so = iso.species[k] ?? SpeciesOptions()
            if k == key {
                so.on = true
                so.count = count
            } else {
                so.on = false
            }
            iso.species[k] = so
        }
        let isoPlate = info.make(seed)
        guard var isoWild = isoPlate as? WildPlateProtocol else { continue }
        if let h = hour { isoWild.clockOverride = Clock(hour: h, day: 172) }
        isoPlate.apply(options: iso)
        var cv = GlyphCanvas(cols: cols, rows: rows, cellAspect: cellAspect, ramp: ramp.characters)
        isoWild.draw(time: 0, canvas: &cv)
        let s = isoWild.scene
        for _ in 0..<20 {
            s.advance(1.0 / 60.0)
            s.render()
        }
        var stepTimes: [Double] = []
        var renderTimes: [Double] = []
        stepTimes.reserveCapacity(120)
        renderTimes.reserveCapacity(120)
        for _ in 0..<120 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            s.advance(1.0 / 60.0)
            let t1 = DispatchTime.now().uptimeNanoseconds
            s.render()
            let t2 = DispatchTime.now().uptimeNanoseconds
            stepTimes.append(Double(t1 - t0) / 1_000_000.0)
            renderTimes.append(Double(t2 - t1) / 1_000_000.0)
        }
        let step = grMedian(stepTimes)
        let render = grMedian(renderTimes)
        print(String(format: "species %@ count %d step %.3f ms render %.3f ms", key, count, step, render))
    }
    return 0
}
