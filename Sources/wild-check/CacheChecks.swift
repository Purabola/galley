import Foundation
import simd
import Darwin
import AsciiCore

/// A place over the Philmont layout file, used for the cache checks when no Philmont place is registered yet.
private final class PhilmontProbePlace: ModelPlace {
    override class var place: Place {
        Place(key: "philmont", title: "Philmont", about: "A ponderosa and aspen hillside, from its layout.", listed: false)
    }
}

private func cacheCpuNanos() -> UInt64 {
    var ts = timespec()
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts)
    return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
}

/// The grid the Detail 4 setting makes at 1512x982, scale 2, as `galley-render --detail 4 --scale 2` lays it out.
private func cacheDetail4Grid() -> Grid {
    let atlas = GlyphAtlas(ramp: .ascii, pointSize: 4, scale: 2)
    let lay = StillRenderer(atlas: atlas, ramp: .ascii).layout(width: 1512 * 2, height: 982 * 2)
    return Grid(cols: lay.cols, rows: lay.rows, cellAspect: Float(atlas.cellH) / Float(atlas.cellW))
}

private struct CacheFrameDiff {
    var cells = 0
    var glyph = 0
    var color = 0
    /// cells whose glyph differs or whose colour changes by more than one 8-bit step (1/255)
    var visible = 0
    var animalCells = 0
    /// animal cells (a creature surface in either frame) whose glyph, ownership or colour (> 1/255) differs
    var animal = 0
    var maxColorDelta: Float = 0
}

@inline(__always) private func cacheByte(_ v: Float) -> Int {
    Int((clamp01(v) * 255).rounded())
}

/// Differences between two packed frames: exact glyph and colour, visible (glyph or colour delta > 1/255), and on
/// cells that hold an animal's surface in either frame.
private func cacheFrameDiff(_ a: WildScene, _ b: WildScene) -> CacheFrameDiff {
    var out = CacheFrameDiff()
    let n = a.cols * a.rows
    guard a.glyphs.count == n, b.glyphs.count == n, a.colors.count == n, b.colors.count == n else { return out }
    out.cells = n
    for i in 0..<n {
        let ga = a.glyphs[i], gb = b.glyphs[i]
        let ca = a.colors[i], cb = b.colors[i]
        let dg = ga != gb
        let dc = ca != cb
        let delta = max(abs(ca.x - cb.x), max(abs(ca.y - cb.y), abs(ca.z - cb.z)))
        let visible = dg || delta > 1.0 / 255.0
        if dg { out.glyph += 1 }
        if dc { out.color += 1 }
        if visible { out.visible += 1 }
        if delta > out.maxColorDelta { out.maxColorDelta = delta }
        let ca2 = a.cellIsCreature(i), cb2 = b.cellIsCreature(i)
        if ca2 || cb2 {
            out.animalCells += 1
            if visible || ca2 != cb2 { out.animal += 1 }
        }
    }
    return out
}

private func cacheMakePair(_ place: Habitat.Type, _ grid: Grid, _ on: Bool, _ tolerance: Float) -> (WildScene, WildScene) {
    let cached = WildScene(place: place, grid: grid, seed: 12_345, options: SceneOptions())
    let plain = WildScene(place: place, grid: grid, seed: 12_345, options: SceneOptions())
    cached.clock = Clock(hour: 10, day: 172)
    plain.clock = Clock(hour: 10, day: 172)
    cached.sceneryCacheEnabled = on
    cached.sceneryCacheTolerance = tolerance
    plain.sceneryCacheEnabled = false
    plain.sceneryCacheTolerance = 0
    return (cached, plain)
}

func runCacheChecks() {
    let detail4 = cacheDetail4Grid()
    let small = Grid(cols: 230, rows: 75, cellAspect: 2)
    let jungle = Places.all.first { $0.place.key == "jungle" }
    let test = Places.all.first { $0.place.key == "test" }
    let philmontReal = Places.all.first { $0.place.key == "philmont" }

    // MARK: (1) scenery cache identical: tolerance 0, cache on vs off, cell for cell

    do {
        var places: [(String, Habitat.Type, String)] = []
        if let j = jungle { places.append(("jungle", j, "")) }
        if let p = philmontReal {
            places.append(("philmont", p, ""))
        } else {
            places.append(("philmont", PhilmontProbePlace.self, " [layout philmont.glb; no Philmont place in Places.all]"))
        }
        if let t = test { places.append(("test", t, "")) }
        let grids: [(String, Grid)] = [("230x75", small),
                                       ("Detail 4 1512x982 scale 2 (\(detail4.cols)x\(detail4.rows))", detail4)]
        var stages = 0
        var hitStages = 0
        var ok = places.count == 3
        var firstFail = ""
        for (pname, ptype, _) in places {
            for (gname, grid) in grids {
                let (on, off) = cacheMakePair(ptype, grid, true, 0)
                func stage(_ label: String) {
                    let hitsBefore = on.sceneryCacheHits
                    on.render()
                    off.render()
                    let first = on.glyphs == off.glyphs && on.colors == off.colors
                    // a second render of the cached scene at the same instant restores the snapshot instead of drawing it
                    on.render()
                    let second = on.glyphs == off.glyphs && on.colors == off.colors
                    let hit = on.sceneryCacheHits > hitsBefore
                    stages += 1
                    if hit { hitStages += 1 }
                    if !(first && second) {
                        ok = false
                        if firstFail.isEmpty {
                            let d = cacheFrameDiff(on, off)
                            firstFail = "\(pname)/\(gname) \(label): exact glyph diffs \(d.glyph), colour diffs \(d.color), second render \(second)"
                        }
                    }
                }
                for seconds in [0, 5, 20, 60, 300] {
                    let target = Int((Double(seconds) * 60).rounded())
                    while on.stepCount < target {
                        on.advance(1.0 / 60.0)
                        off.advance(1.0 / 60.0)
                    }
                    stage("t=\(seconds)s")
                }
                on.drift = 2
                off.drift = 2
                for _ in 0..<2 { on.advance(1.0 / 60.0); off.advance(1.0 / 60.0) }
                stage("drift 0 -> 2")
                on.clock = Clock(hour: 19, day: 172)
                off.clock = Clock(hour: 19, day: 172)
                stage("hour 19:00")
                on.clock = Clock(hour: 23, day: 172)
                off.clock = Clock(hour: 23, day: 172)
                stage("hour 23:00")
                let resized = Grid(cols: 300, rows: 90, cellAspect: 2)
                on.resize(resized)
                off.resize(resized)
                for _ in 0..<2 { on.advance(1.0 / 60.0); off.advance(1.0 / 60.0) }
                stage("resize 300x90")
            }
        }
        let philmontNote = philmontReal == nil ? " [philmont is the layout-only probe; no philmont place registered]" : ""
        expect(ok, "scenery cache identical",
               "seed 12345, tolerance 0: \(places.count) places (jungle, philmont, test) x 2 grids (230x75, Detail 4 \(detail4.cols)x\(detail4.rows)) x 8 stages (0, 5, 20, 60, 300 s, drift 0 -> 2, hour 19:00, hour 23:00, resize 300x90): \(stages) stages, packed glyphs and colours identical cache on vs off = \(ok), \(hitStages) second renders restored the snapshot\(firstFail.isEmpty ? "" : "; first failure: \(firstFail)")\(philmontNote)")
    }

    // MARK: (2) scenery cache tolerance: default 0.04 vs cache off over 60 s at Detail 4

    do {
        guard let j = jungle else {
            expect(false, "scenery cache tolerance", "no jungle place in Places.all")
            return
        }
        let tolerance = WildScene.defaultSceneryCacheTolerance
        let (on, off) = cacheMakePair(j, detail4, true, tolerance)
        let total = detail4.cols * detail4.rows
        let frames = 1800 // 60 s at 30 fps
        on.render()
        off.render()
        let defaultOK = on.sceneryCacheTolerance == tolerance && tolerance == 0.04
        var sumVisible = 0, sumGlyph = 0
        var maxVisible = 0, maxGlyph = 0
        var maxAnimal = 0
        var sumAnimal = 0, sumAnimalCells = 0
        var animalTotal = 0
        for _ in 1...frames {
            on.advance(1.0 / 30.0)
            off.advance(1.0 / 30.0)
            on.render()
            off.render()
            let d = cacheFrameDiff(on, off)
            sumVisible += d.visible
            sumGlyph += d.glyph
            if d.visible > maxVisible { maxVisible = d.visible }
            if d.glyph > maxGlyph { maxGlyph = d.glyph }
            if d.animal > maxAnimal { maxAnimal = d.animal }
            animalTotal = max(animalTotal, d.animalCells)
            sumAnimal += d.animal
            sumAnimalCells += d.animalCells
        }
        // Over all the frames, and the worst frame in cells: a share of one frame's animal cells says more about how
        // near the animals come to the eye in this minute than about the cache. The worst frames are those of a soak:
        // the water line runs along the whole tiger, and a stale edge there counts cell by cell (42 as first shipped).
        let animalShare = Double(sumAnimal) / Double(max(sumAnimalCells, 1))
        let meanVisible = Double(sumVisible) / Double(frames) / Double(total)
        let meanGlyph = Double(sumGlyph) / Double(frames) / Double(total)
        let maxVisibleShare = Double(maxVisible) / Double(total)
        let maxGlyphShare = Double(maxGlyph) / Double(total)
        let smallEnough = meanVisible < 0.01 && meanGlyph < 0.002 && animalShare <= 0.0001 && maxAnimal <= 48
        expect(smallEnough && defaultOK, "scenery cache tolerance",
               "Jungle Detail 4 (\(detail4.cols)x\(detail4.rows)), seed 12345, hour 10:00, \(frames) frames at 30 fps (60 s), default tolerance \(tolerance) (is 0.04 = \(defaultOK)) vs cache off: visible differences (glyph or colour delta > 1/255) mean \(String(format: "%.3f", meanVisible * 100))% (must be < 1%), max \(String(format: "%.3f", maxVisibleShare * 100))%; glyph changes mean \(String(format: "%.3f", meanGlyph * 100))% (must be < 0.2%), max \(String(format: "%.3f", maxGlyphShare * 100))%; animal cells max \(animalTotal), flips max \(maxAnimal) in one frame (must be <= 48), \(String(format: "%.4f", animalShare * 100))% of all animal cells (must be <= 0.01%); rebuilds \(on.sceneryCacheRebuilds), hits \(on.sceneryCacheHits) = \(smallEnough && defaultOK)")

        // artifacts for the eye: one frame both ways at Detail 4 (3024x1964 px), and a 10 s 30 fps clip with the cache on
        let root = ModelPlace.repoRoot
        let framesDir = root.appendingPathComponent("frames")
        let clipDir = framesDir.appendingPathComponent("cache-clip")
        let fm = FileManager.default
        try? fm.createDirectory(at: framesDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: clipDir.path) { try? fm.removeItem(at: clipDir) }
        try? fm.createDirectory(at: clipDir, withIntermediateDirectories: true)
        var artifactsNote = ""
        if let info = PlateCatalog.named("jungle") {
            let atlas = GlyphAtlas(ramp: .ascii, pointSize: 4, scale: 2)
            let renderer = StillRenderer(atlas: atlas, ramp: .ascii)
            let lay = renderer.layout(width: 1512 * 2, height: 982 * 2)
            let cellAspect = Double(atlas.cellW) / Double(atlas.cellH)
            func screenshot(cacheOn: Bool) -> String {
                let plate = info.make(12_345)
                if var w = plate as? WildPlateProtocol {
                    w.clockOverride = Clock(hour: 10, day: 172)
                }
                plate.apply(options: SceneOptions())
                var canvas = GlyphCanvas(cols: lay.cols, rows: lay.rows, cellAspect: cellAspect, ramp: GlyphRamp.ascii.characters)
                // first draw makes the scene at the canvas grid and advances to 2 s
                plate.draw(time: 2.0, canvas: &canvas)
                if let w = plate as? WildPlateProtocol {
                    w.scene.sceneryCacheEnabled = cacheOn
                    w.scene.sceneryCacheTolerance = tolerance
                }
                let url = framesDir.appendingPathComponent(cacheOn ? "cache-on.png" : "cache-off.png")
                do {
                    try renderer.writePNG(plate: plate, width: 1512 * 2, height: 982 * 2, time: 2.0, to: url)
                    return url.path
                } catch {
                    return "write failed (\(error))"
                }
            }
            let onPath = screenshot(cacheOn: true)
            let offPath = screenshot(cacheOn: false)
            // a 10 s clip at 30 fps with the cache on, same Detail 4 setting at 1512x982 px
            let clipAtlas = GlyphAtlas(ramp: .ascii, pointSize: 4, scale: 1)
            let clipRenderer = StillRenderer(atlas: clipAtlas, ramp: .ascii)
            let clipLay = clipRenderer.layout(width: 1512, height: 982)
            let clipPlate = info.make(12_345)
            if var w = clipPlate as? WildPlateProtocol {
                w.clockOverride = Clock(hour: 10, day: 172)
            }
            clipPlate.apply(options: SceneOptions())
            var clipOK = true
            for f in 0..<300 {
                let t = Double(f) / 30.0
                let url = clipDir.appendingPathComponent(String(format: "frame-%03d.png", f))
                do {
                    try clipRenderer.writePNG(plate: clipPlate, width: 1512, height: 982, time: t, to: url)
                } catch {
                    clipOK = false
                    break
                }
            }
            artifactsNote = "frames: on \(onPath), off \(offPath); clip \(clipDir.path)/frame-000..299.png (\(clipLay.cols)x\(clipLay.rows) cells, 10 s at 30 fps) written = \(clipOK)"
        } else {
            artifactsNote = "no jungle plate in PlateCatalog for the frames"
        }
        section("scenery cache artifacts", artifactsNote)
    }

    // MARK: (3) scenery cache cost: full render at Detail 4 over 300 moving-time frames, cache on vs off

    do {
        guard let j = jungle else {
            expect(false, "scenery cache cost", "no jungle place in Places.all")
            return
        }
        let (on, off) = cacheMakePair(j, detail4, true, WildScene.defaultSceneryCacheTolerance)
        for _ in 0..<30 {
            on.advance(1.0 / 60.0)
            off.advance(1.0 / 60.0)
            on.render()
            off.render()
        }
        let frames = 300
        var onTimes: [Double] = []
        var offTimes: [Double] = []
        onTimes.reserveCapacity(frames)
        offTimes.reserveCapacity(frames)
        for f in 0..<frames {
            on.advance(1.0 / 60.0)
            off.advance(1.0 / 60.0)
            if f % 2 == 0 {
                let t0 = cacheCpuNanos(); on.render(); let t1 = cacheCpuNanos()
                let t2 = cacheCpuNanos(); off.render(); let t3 = cacheCpuNanos()
                onTimes.append(Double(t1 - t0) / 1_000_000.0)
                offTimes.append(Double(t3 - t2) / 1_000_000.0)
            } else {
                let t2 = cacheCpuNanos(); off.render(); let t3 = cacheCpuNanos()
                let t0 = cacheCpuNanos(); on.render(); let t1 = cacheCpuNanos()
                onTimes.append(Double(t1 - t0) / 1_000_000.0)
                offTimes.append(Double(t3 - t2) / 1_000_000.0)
            }
        }
        onTimes.sort()
        offTimes.sort()
        let medOn = onTimes[frames / 2]
        let medOff = offTimes[frames / 2]
        let saving = medOff > 0 ? (1 - medOn / medOff) * 100 : 0
        let ok = medOn < medOff && on.sceneryCacheRebuilds > 0 && on.sceneryCacheHits > 0
        expect(ok, "scenery cache cost",
               "Jungle Detail 4 (\(detail4.cols)x\(detail4.rows)), seed 12345, hour 10:00, \(frames) consecutive frames at 1/60 s moving time (real sway): full render() median cache on \(String(format: "%.3f", medOn)) ms vs off \(String(format: "%.3f", medOff)) ms, saving \(String(format: "%.1f", saving))% (on < off = \(medOn < medOff)); rebuilds \(on.sceneryCacheRebuilds), hits \(on.sceneryCacheHits)")
    }

    // MARK: (4) scenery cache edges: bad tolerances behave as 0; a huge tolerance reuses safely

    do {
        guard let j = jungle else {
            expect(false, "scenery cache edges", "no jungle place in Places.all")
            return
        }
        var ok = true
        var badDetail: [String] = []
        let bad: [(String, Float)] = [("-0.5", -0.5), ("NaN", .nan), ("+inf", .infinity), ("-inf", -.infinity)]
        for (label, tol) in bad {
            let (on, off) = cacheMakePair(j, small, true, 0)
            on.sceneryCacheTolerance = tol
            on.render()
            off.render()
            let first = on.glyphs == off.glyphs && on.colors == off.colors
            for _ in 0..<30 {
                on.advance(1.0 / 60.0)
                off.advance(1.0 / 60.0)
            }
            on.render()
            off.render()
            let later = on.glyphs == off.glyphs && on.colors == off.colors
            if !(first && later) {
                ok = false
                badDetail.append("\(label) differs")
            }
        }
        let (wide, plain) = cacheMakePair(j, small, true, 1e6)
        wide.render()
        plain.render()
        for _ in 0..<30 {
            wide.advance(1.0 / 60.0)
            plain.advance(1.0 / 60.0)
        }
        wide.render()
        plain.render()
        var finiteCells = true
        for c in wide.colors where !(c.x.isFinite && c.y.isFinite && c.z.isFinite) { finiteCells = false }
        let reused = wide.sceneryCacheHits > 0
        ok = ok && finiteCells && reused && wide.glyphs.count == small.cols * small.rows
        expect(ok, "scenery cache edges",
               "230x75 seed 12345: tolerances -0.5, NaN, +inf, -inf behave as 0 (exact vs off at once and after 30 steps = \(badDetail.isEmpty)); huge tolerance 1e6 reuses the snapshot = \(reused), finite colours = \(finiteCells) = \(ok)")
    }
}
