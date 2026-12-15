import Foundation
import simd
import AsciiCore

/// The checks of the V2 wild engine: one line per check, exit non-zero on any failure.

var failures = 0

func expect(_ ok: Bool, _ name: String, _ detail: String) {
    if ok {
        print("ok   \(name): \(detail)")
    } else {
        failures += 1
        print("FAIL \(name): \(detail)")
    }
}

func section(_ name: String, _ message: String) {
    print("--   \(name): \(message)")
}

let testGrid = Grid(cols: 160, rows: 50, cellAspect: 2)
let smallGrid = Grid(cols: 120, rows: 40, cellAspect: 2)

guard let testPlace = Places.all.first(where: { $0.place.key == "test" }) else {
    print("FAIL setup: no place with key test in Places.all")
    exit(1)
}
guard let probeType = Creatures.all.first(where: { $0.species.key == "probe" }) else {
    print("FAIL setup: no species with key probe in Creatures.all")
    exit(1)
}
let probeKey = probeType.species.key

func probeOptions(on: Bool = true, count: Int? = nil, size: Float? = nil, spread: Float? = nil) -> SceneOptions {
    var o = SceneOptions()
    o.species[probeKey] = SpeciesOptions(on: on, count: count, size: size, spread: spread)
    return o
}

func allSpeciesOptions(count: Int) -> SceneOptions {
    var o = SceneOptions()
    for type in Creatures.all {
        o.species[type.species.key] = SpeciesOptions(on: true, count: count, spread: 0.5)
    }
    return o
}

func finite(_ v: V3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }

// MARK: (a) determinism

do {
    let opts = probeOptions(count: 3, spread: 0.35)
    let a = WildScene(place: testPlace, grid: testGrid, seed: 12_345, options: opts)
    let b = WildScene(place: testPlace, grid: testGrid, seed: 12_345, options: opts)
    for _ in 0..<600 {
        a.advance(1.0 / 60.0)
        b.advance(1.0 / 60.0)
    }
    a.render()
    b.render()
    let same = a.glyphs == b.glyphs && a.colors == b.colors && a.ink == b.ink
    let steps = a.stepCount == 600 && b.stepCount == 600
    expect(same && steps, "determinism",
           "two scenes, seed 12345, 600 steps: identical packed cells = \(same), steps = \(a.stepCount)/\(b.stepCount)")
}

// MARK: (b) a different seed gives different cells

do {
    let opts = probeOptions(count: 2, spread: 0.2)
    let a = WildScene(place: testPlace, grid: smallGrid, seed: 1, options: opts)
    let b = WildScene(place: testPlace, grid: smallGrid, seed: 2, options: opts)
    for _ in 0..<300 {
        a.advance(1.0 / 60.0)
        b.advance(1.0 / 60.0)
    }
    a.render()
    b.render()
    let differ = a.glyphs != b.glyphs || a.colors != b.colors
    expect(differ, "different seed", "seed 1 and seed 2 after 300 steps give different cells = \(differ)")
}

// MARK: (c) keeping apart

do {
    let scene = WildScene(place: testPlace, grid: testGrid, seed: 7, options: probeOptions(count: 5, spread: 0.3))
    let animals = scene.troupe(probeKey)?.animals ?? []
    let room = scene.room
    let at = V3(0, 0, 0.8)
    let gy = room.ground(at.x, at.z)
    for a in animals { a.pos = V3(at.x, gy + a.radius, at.z) }
    for _ in 0..<300 { scene.advance(1.0 / 60.0) }
    var worst: Float = -Float.greatestFiniteMagnitude
    var finiteAll = true
    func makeBody(_ a: Creature, _ id: Int) -> Body {
        Body(species: probeKey, id: id, pos: a.pos, vel: a.vel, facing: a.facing, size: a.size, radius: a.radius,
             reach: a.reach, heft: 1, onGround: true, alarm: 0, mood: "")
    }
    let bodies = animals.enumerated().map { makeBody($0.element, $0.offset) }
    for b in bodies where !finite(b.pos) { finiteAll = false }
    for i in bodies.indices {
        for j in (i + 1)..<bodies.count {
            worst = max(worst, -bodies[i].gap(to: bodies[j]))
        }
    }
    expect(animals.count == 5 && finiteAll && worst <= 0.02, "keeping apart",
           "5 probes from one point after 300 steps: worst overlap \(String(format: "%.4f", worst)) (must be <= 0.02)")
}

// MARK: (d) every species in every place

do {
    let opts = allSpeciesOptions(count: 3)
    var allOK = true
    var details: [String] = []
    for place in Places.all {
        let scene = WildScene(place: place, grid: smallGrid, seed: 99, options: opts)
        for _ in 0..<300 { scene.advance(1.0 / 60.0) }
        scene.render()
        let room = scene.room
        for type in Creatures.all {
            let s = type.species
            let want = min(max(s.most, 1), 3)
            guard let t = scene.troupe(s.key) else {
                allOK = false
                details.append("\(place.place.key)/\(s.key): no troupe")
                continue
            }
            if t.animals.count != want {
                allOK = false
                details.append("\(place.place.key)/\(s.key): \(t.animals.count) animals, want \(want)")
            }
            for a in t.animals {
                if !finite(a.pos) {
                    allOK = false
                    details.append("\(place.place.key)/\(s.key): non-finite position")
                } else {
                    let c = room.contain(a.pos, radius: a.radius)
                    if simd_distance(c, a.pos) > 0.01 {
                        allOK = false
                        details.append("\(place.place.key)/\(s.key): outside room.contain by \(String(format: "%.4f", simd_distance(c, a.pos)))")
                    }
                }
            }
            let drawn = scene.drawnCells(of: s.key)
            if drawn < 1 {
                allOK = false
                details.append("\(place.place.key)/\(s.key): draws no cell")
            } else {
                details.append("\(place.place.key)/\(s.key): \(drawn) cells")
            }
        }
    }
    expect(allOK, "every species in every place", "3 of each, 300 steps: " + details.joined(separator: ", "))
}

// MARK: (e) NaN does not spread

do {
    let scene = WildScene(place: testPlace, grid: smallGrid, seed: 21, options: probeOptions(count: 3, spread: 0.2))
    for _ in 0..<30 { scene.advance(1.0 / 60.0) }
    guard let animals = scene.troupe(probeKey)?.animals, animals.count == 3 else {
        expect(false, "NaN", "no 3 probes")
        exit(1)
    }
    let bad = V3(Float.nan, Float.nan, Float.nan)
    animals[0].pos = bad
    scene.render()
    var cellsFinite = true
    for c in scene.colors where !finite(c) { cellsFinite = false }
    var glyphsOK = true
    for g in scene.glyphs where g > 126 { glyphsOK = false }
    let othersFinite1 = animals.dropFirst().allSatisfy { finite($0.pos) }
    animals[0].pos = bad
    for _ in 0..<60 { scene.advance(1.0 / 60.0) }
    scene.render()
    for c in scene.colors where !finite(c) { cellsFinite = false }
    let allFinite = animals.allSatisfy { finite($0.pos) && finite($0.vel) && finite($0.facing) }
    expect(cellsFinite && glyphsOK && othersFinite1 && allFinite, "NaN",
           "a probe forced to NaN: cells finite = \(cellsFinite), glyphs in range = \(glyphsOK), others finite = \(othersFinite1), all finite after 60 steps = \(allFinite)")
}

// MARK: (f) options

do {
    let scene = WildScene(place: testPlace, grid: smallGrid, seed: 3, options: probeOptions(count: 1))
    let c1 = scene.troupe(probeKey)?.animals.count ?? 0
    scene.apply(probeOptions(count: 3))
    let c3 = scene.troupe(probeKey)?.animals.count ?? 0
    let t = scene.troupe(probeKey)
    let base = t?.animals.first?.size ?? 0
    let ident = t?.animals.map { ObjectIdentifier($0) } ?? []
    scene.apply(probeOptions(count: 3, size: 1))
    let doubled = t?.animals.first?.size ?? 0
    let sizeOK = base > 0 && abs(doubled - 2 * base) < 1e-5
    let liveSizeSame = (scene.troupe(probeKey)?.animals.map { ObjectIdentifier($0) } ?? []) == ident
    scene.apply(probeOptions(count: 3, size: 1, spread: 0.2))
    var withKnob = probeOptions(count: 3, size: 1, spread: 0.2)
    withKnob.species[probeKey]?.knobs["speed"] = 0.4
    scene.apply(withKnob)
    let liveKnobSame = (scene.troupe(probeKey)?.animals.map { ObjectIdentifier($0) } ?? []) == ident
    scene.apply(probeOptions(count: 4))
    let c4 = scene.troupe(probeKey)?.animals.count ?? 0
    let rebuilt = (scene.troupe(probeKey)?.animals.map { ObjectIdentifier($0) } ?? []) != ident
    scene.apply(probeOptions(on: false, count: 3))
    let none = scene.troupe(probeKey) == nil || (scene.troupe(probeKey)?.animals.isEmpty ?? true)

    // A scene with no options has the probe on in its home, one of it.
    let defaults = WildScene(place: testPlace, grid: smallGrid, seed: 3)
    let defaultCount = defaults.troupe(probeKey)?.animals.count ?? 0

    // JSON with missing keys decodes, and a full round trip is equal.
    var decodeOK = false
    var roundOK = false
    var detail = ""
    do {
        let json = "{\"drift\":1.5,\"species\":{\"probe\":{\"on\":true,\"count\":2}}}"
        let d = try JSONDecoder().decode(SceneOptions.self, from: Data(json.utf8))
        decodeOK = d.drift == 1.5 && d.seed == nil && d.species[probeKey]?.on == true
            && d.species[probeKey]?.count == 2 && d.species[probeKey]?.size == nil
            && d.species[probeKey]?.spread == nil && (d.species[probeKey]?.knobs.isEmpty ?? false)

        let original = SceneOptions(drift: 0.5, species: [probeKey: SpeciesOptions(on: true, count: 2, size: 0.25, spread: 0.1,
                                                                                knobs: ["speed": 0.3], choices: [:])], seed: 77)
        let encoded = try JSONEncoder().encode(original)
        let back = try JSONDecoder().decode(SceneOptions.self, from: encoded)
        roundOK = back == original

        let empty = try JSONDecoder().decode(SceneOptions.self, from: Data("{}".utf8))
        detail = "empty = drift \(empty.drift), species \(empty.species.count), seed \(String(describing: empty.seed))"
    } catch {
        detail = "decode threw \(error)"
    }

    let ok = c1 == 1 && c3 == 3 && c4 == 4 && sizeOK && liveSizeSame && liveKnobSame && rebuilt
        && none && defaultCount == 1 && decodeOK && roundOK
    expect(ok, "options",
           "count 1 -> \(c1), count 3 -> \(c3), count 4 -> \(c4), size 1 doubles size \(String(format: "%.3f", base)) -> \(String(format: "%.3f", doubled)) = \(sizeOK), size live same animals = \(liveSizeSame), knob live same animals = \(liveKnobSame), count change rebuilds = \(rebuilt), off gives none = \(none), default count = \(defaultCount), missing keys decode = \(decodeOK), round trip = \(roundOK) (\(detail))")
}

// MARK: (f2) option bounds, a changed seed, and advance edges

do {
    let usual = probeType.species.size
    let sc = WildScene(place: testPlace, grid: smallGrid, seed: 4, options: probeOptions(count: 0, size: -10, spread: 9))
    let cLow = sc.troupe(probeKey)?.animals.count ?? 0
    let szLow = sc.troupe(probeKey)?.animals.first?.size ?? 0
    let lowOK = cLow == 1 && abs(szLow - usual * 0.05) < 1e-5

    sc.apply(probeOptions(count: 99, spread: 9))
    let cHigh = sc.troupe(probeKey)?.animals.count ?? 0
    let sizes = sc.troupe(probeKey)?.animals.map { $0.size } ?? []
    let hi = sizes.max() ?? 0, lo = sizes.min() ?? 0
    let highOK = cHigh == min(probeType.species.most, 9) && hi <= usual * 1.5 + 1e-4 && lo >= usual * 0.5 - 1e-4 && hi > usual

    sc.apply(SceneOptions(species: [probeKey: SpeciesOptions(on: true, count: -5, size: .nan, spread: .nan)]))
    let cNaN = sc.troupe(probeKey)?.animals.count ?? 0
    let szNaN = sc.troupe(probeKey)?.animals.first?.size ?? 0
    let nanOK = cNaN == 1 && abs(szNaN - usual) < 1e-5
    expect(lowOK && highOK && nanOK, "option bounds",
           "count 0 -> \(cLow), size -10 -> \(String(format: "%.4f", szLow)) of usual \(String(format: "%.2f", usual)), count 99 -> \(cHigh), spread 9 -> sizes \(String(format: "%.3f", lo))..\(String(format: "%.3f", hi)) (usual 0.5..1.5 = \(String(format: "%.3f", usual * 0.5))..\(String(format: "%.3f", usual * 1.5))), NaN options -> count \(cNaN), size \(String(format: "%.3f", szNaN))")

    let ss = WildScene(place: testPlace, grid: smallGrid, seed: 55, options: probeOptions(count: 2))
    for _ in 0..<10 { ss.advance(1.0 / 60.0) }
    let moved = ss.stepCount == 10
    ss.apply(SceneOptions(species: [probeKey: SpeciesOptions(on: true, count: 2)], seed: 77))
    let restarted = ss.seed == 77 && ss.stepCount == 0 && ss.time == 0
    ss.render()
    ss.advance(0)
    ss.advance(-1)
    ss.advance(.nan)
    ss.advance(.infinity)
    let stillZero = ss.stepCount == 0
    ss.advance(0.1)
    let six = ss.stepCount
    ss.advance(0.05)
    let nine = ss.stepCount
    expect(moved && restarted && stillZero && six == 6 && nine == 9, "seed and advance",
           "changed seed restarts (seed \(ss.seed), steps \(ss.stepCount - 9) before advancing), 10 steps before = \(moved), zero/negative/NaN advance = no step \(stillZero), advance(0.1) -> \(six) steps, +0.05 -> \(nine)")
}

// MARK: test place landmarks

do {
    let sc = WildScene(place: testPlace, grid: smallGrid, seed: 1)
    let room = sc.room
    let trunks = room.landmarks(.trunk)
    let perches = room.landmarks(.perch)
    let waters = room.landmarks(.water)
    var perchesOK = perches.count == trunks.count && perches.count == 2
    for p in perches {
        let onATrunk = trunks.contains { t in
            let near = closest(t.a, t.b, p.a, p.a).0
            return simd_distance(near, p.a) <= t.radius + 0.02
        }
        if !onATrunk { perchesOK = false }
    }
    var startsOK = true
    for place in Places.all {
        let r = WildScene(place: place, grid: smallGrid, seed: 1).room
        for realm in [Realm.ground, .trees, .air] where r.landmarks(.start(realm)).isEmpty { startsOK = false }
    }
    let ok = trunks.count == 2 && perchesOK && waters.count == 1 && (waters.first?.across.x ?? 0) > 0 && startsOK
    expect(ok, "test place landmarks",
           "\(trunks.count) trunks, \(perches.count) perches each on a trunk = \(perchesOK), \(waters.count) water, starts for every realm in every place = \(startsOK)")
}

// MARK: (g) resize keeps the animals

do {
    let scene = WildScene(place: testPlace, grid: Grid(cols: 200, rows: 60, cellAspect: 2), seed: 5, options: probeOptions(count: 3, spread: 0.2))
    for _ in 0..<60 { scene.advance(1.0 / 60.0) }
    let before = scene.troupe(probeKey)?.animals.map { $0.pos } ?? []
    let ids = scene.troupe(probeKey)?.animals.map { ObjectIdentifier($0) } ?? []
    scene.resize(Grid(cols: 300, rows: 90, cellAspect: 2))
    let after = scene.troupe(probeKey)?.animals.map { $0.pos } ?? []
    let idsAfter = scene.troupe(probeKey)?.animals.map { ObjectIdentifier($0) } ?? []
    scene.render()
    var samePos = before.count == after.count && !before.isEmpty
    if samePos {
        for (p, q) in zip(before, after) where p != q { samePos = false }
    }
    let ok = samePos && ids == idsAfter && scene.cols == 300 && scene.rows == 90 && scene.glyphs.count == 300 * 90
    expect(ok, "resize",
           "200x60 -> 300x90: \(before.count) animals, same positions = \(samePos), same animals = \(ids == idsAfter), grid \(scene.cols)x\(scene.rows)")
}

// MARK: (h) WildPlate stepping

do {
    guard let info = PlateCatalog.named("test") else {
        expect(false, "WildPlate", "PlateCatalog.named(\"test\") found nothing")
        exit(1)
    }
    let plate = info.make(0x5EED_0001)
    var ok = info.id == "test"
    var detail = ""
    if var wild = plate as? WildPlateProtocol {
        wild.clockOverride = Clock(hour: 12, day: 172)
        var canvas = GlyphCanvas(cols: 120, rows: 40, cellAspect: 2, ramp: GlyphRamp.ascii.characters)
        wild.draw(time: 12, canvas: &canvas)
        let s12 = wild.scene.stepCount
        let t12 = wild.scene.time
        let nonEmpty = canvas.cells.filter { $0.glyph > 0 }.count
        // a second plate, same seed, same fixed clock and time: the same frame
        let other = info.make(0x5EED_0001)
        var canvas2 = GlyphCanvas(cols: 120, rows: 40, cellAspect: 2, ramp: GlyphRamp.ascii.characters)
        if var w2 = other as? WildPlateProtocol {
            w2.clockOverride = Clock(hour: 12, day: 172)
            w2.draw(time: 12, canvas: &canvas2)
        }
        let same = canvas.cells.map(\.glyph) == canvas2.cells.map(\.glyph)
            && canvas.cells.map(\.ink) == canvas2.cells.map(\.ink)
        wild.draw(time: 12.05, canvas: &canvas)
        let s1205 = wild.scene.stepCount
        wild.draw(time: 5, canvas: &canvas)
        let s5 = wild.scene.stepCount
        // a long gap jumps: only the last two seconds are lived through
        if var jump = info.make(0x5EED_0001) as? WildPlateProtocol {
            jump.clockOverride = Clock(hour: 12, day: 172)
            var cv = GlyphCanvas(cols: 80, rows: 30, cellAspect: 2, ramp: GlyphRamp.ascii.characters)
            jump.draw(time: 0, canvas: &cv)
            let z0 = jump.scene.stepCount
            jump.draw(time: 2, canvas: &cv)
            let j1 = jump.scene.stepCount
            jump.draw(time: 10, canvas: &cv)
            let j2 = jump.scene.stepCount
            jump.draw(time: 10 + 1.0 / 60.0, canvas: &cv)
            let j3 = jump.scene.stepCount
            ok = ok && z0 == 0 && j1 == 120 && j2 == 240 && j3 == 241
            detail = "draw(12) -> \(s12) steps (time \(String(format: "%.3f", t12))), draw(12.05) -> \(s1205) steps, draw(5) -> \(s5) steps, \(nonEmpty) cells, same seed same frame = \(same); draw(0) \(z0), draw(2) \(j1), draw(10) gap 8 s -> \(j2), +1/60 -> \(j3)"
        } else {
            ok = false
            detail = "jump plate not a WildPlateProtocol"
        }
        ok = ok && s12 == 720 && abs(t12 - 12) < 1e-3 && s1205 == 723 && s5 == 300 && nonEmpty > 0 && same
            && plate.glyphRamp.characters == GlyphRamp.ascii.characters
        _ = detail
    } else {
        ok = false
        detail = "plate is not a WildPlateProtocol"
    }
    expect(ok, "WildPlate", detail + ", named test ok = \(info.id == "test")")

    // listed places appear in the catalog after the V1 plates, unlisted ones do not
    let listedKeys = Places.all.filter { $0.place.listed }.map { $0.place.key }
    let allIDs = PlateCatalog.all.map(\.id)
    let v1First = Array(allIDs.prefix(3)) == ["reef", "understory", "rooftop"]
    let hasListed = listedKeys.allSatisfy { allIDs.contains($0) }
    let hidden = Places.all.filter { !$0.place.listed }.allSatisfy { !allIDs.contains($0.place.key) }
    expect(v1First && hasListed && hidden, "catalog",
           "V1 first = \(v1First), listed wild places in all = \(hasListed), unlisted absent = \(hidden), all = \(allIDs)")
}

// MARK: (h2) WildPlate cell aspect: canvas gives width / height, the engine's grid wants height / width

do {
    guard let info = PlateCatalog.named("test") else {
        expect(false, "cell aspect", "PlateCatalog.named(\"test\") found nothing")
        exit(1)
    }
    func gridAspect(canvasAspect: Double) -> Float? {
        let plate = info.make(0x5EED_0002)
        guard var wild = plate as? WildPlateProtocol else { return nil }
        wild.clockOverride = Clock(hour: 12, day: 172)
        var canvas = GlyphCanvas(cols: 120, rows: 40, cellAspect: canvasAspect, ramp: GlyphRamp.ascii.characters)
        wild.draw(time: 1, canvas: &canvas)
        return wild.scene.grid.cellAspect
    }
    let ga = gridAspect(canvasAspect: 0.5) ?? 0
    let gridOK = abs(ga - 2) < 1e-4

    // A round object 1 world unit across, projected through the scene's own camera: columns / rows = cell aspect.
    var ratio: Float = 0
    var camAspect: Float = 0
    do {
        let plate = info.make(0x5EED_0002)
        if var wild = plate as? WildPlateProtocol {
            wild.clockOverride = Clock(hour: 12, day: 172)
            var canvas = GlyphCanvas(cols: 120, rows: 40, cellAspect: 0.5, ramp: GlyphRamp.ascii.characters)
            wild.draw(time: 1, canvas: &canvas)
            let cam = wild.scene.cam
            camAspect = cam.aspect
            let centre = cam.pos + cam.fwd * 5
            let r: Float = 0.5
            let l = cam.project(centre - cam.right * r)
            let rr = cam.project(centre + cam.right * r)
            let t = cam.project(centre + cam.up * r)
            let b = cam.project(centre - cam.up * r)
            let colsSpan = abs(rr.x - l.x)
            let rowsSpan = abs(b.y - t.y)
            ratio = rowsSpan > 0 ? colsSpan / rowsSpan : 0
        }
    }
    let roundOK = ratio >= 1.6 && ratio <= 2.4 && abs(camAspect - 2) < 1e-4

    // bad canvas aspects fall back to the engine default of 2
    let gZero = gridAspect(canvasAspect: 0) ?? 0
    let gNeg = gridAspect(canvasAspect: -0.5) ?? 0
    let gNaN = gridAspect(canvasAspect: .nan) ?? 0
    let gInf = gridAspect(canvasAspect: .infinity) ?? 0
    let fallbackOK = abs(gZero - 2) < 1e-4 && abs(gNeg - 2) < 1e-4 && abs(gNaN - 2) < 1e-4 && abs(gInf - 2) < 1e-4

    expect(gridOK && roundOK && fallbackOK, "cell aspect",
           "canvas cellAspect 0.5 -> grid cellAspect \(ga) (want 2), unit sphere projected through camera spans \(String(format: "%.3f", ratio)) columns per row (1.6..2.4), cam aspect \(camAspect); 0 -> \(gZero), -0.5 -> \(gNeg), NaN -> \(gNaN), inf -> \(gInf) (want 2)")
}

// MARK: (j) diagnostics

do {
    let scene = WildScene(place: testPlace, grid: smallGrid, seed: 8, options: probeOptions(count: 3, spread: 0.2))
    for _ in 0..<90 { scene.advance(1.0 / 60.0) }
    scene.render()
    let n = scene.cols * scene.rows
    let final = scene.debugCells(.final)
    let mesh = scene.debugCells(.mesh)
    let depth = scene.debugCells(.depth)
    var finalMatches = final.count == n
    var meshOK = true
    var depthOK = true
    var nonEmpty = 0
    for i in 0..<n {
        if scene.glyphs[i] != 0 {
            nonEmpty += 1
            if final[i].glyph != scene.glyphs[i] || final[i].color != scene.colors[i] { finalMatches = false }
            if mesh[i].glyph != ch("#") { meshOK = false }
            if !finite(mesh[i].color) || !finite(depth[i].color) { depthOK = false }
            let dc = depth[i].color
            if abs(dc.x - dc.y) > 1e-5 || abs(dc.y - dc.z) > 1e-5 { depthOK = false }
            if depth[i].glyph == 0 { depthOK = false }
        } else {
            if final[i].glyph != 0 || mesh[i].glyph != 0 || depth[i].glyph != 0 { meshOK = false; depthOK = false }
        }
    }
    let f = scene.fill()
    let bySum = f.byMaterial.values.reduce(0, +)
    let matsOK = (f.byMaterial[Mat.ground] ?? 0) > 0 && (f.byMaterial[Mat.water] ?? 0) > 0
        && (f.byMaterial[Mat.trunk] ?? 0) > 0 && (f.byMaterial[Mat.creature] ?? 0) > 0 && (f.byMaterial[Mat.empty] ?? 0) == 0
    let fillOK = scene.charCount == nonEmpty && bySum == nonEmpty && abs(f.filled - Float(nonEmpty) / Float(n)) < 1e-5 && matsOK
    // ink weights: 0.3 for '.', 0.6 for ':', 1 for '#'
    let inkOK = WildScene.inkWeight(ch(".")) == 0.3 && WildScene.inkWeight(ch(":")) == 0.6
        && WildScene.inkWeight(ch("#")) == 1 && WildScene.inkWeight(0) == 0 && WildScene.inkWeight(ch(" ")) == 0
    expect(finalMatches && meshOK && depthOK && fillOK && inkOK, "diagnostics",
           "final matches packed = \(finalMatches), mesh glyph # = \(meshOK), depth grey = \(depthOK), charCount \(scene.charCount) fill \(String(format: "%.3f", f.filled)) sum \(bySum) = \(fillOK), ink weights = \(inkOK)")
}

// MARK: (i) cost

do {
    let scene = WildScene(place: testPlace, grid: Grid(cols: 230, rows: 75, cellAspect: 2), seed: 11, options: probeOptions(count: 3, spread: 0.2))
    for _ in 0..<20 {
        scene.advance(1.0 / 60.0)
        scene.render()
    }
    var times: [Double] = []
    times.reserveCapacity(100)
    for _ in 0..<100 {
        scene.advance(1.0 / 60.0)
        let t0 = DispatchTime.now().uptimeNanoseconds
        scene.render()
        let t1 = DispatchTime.now().uptimeNanoseconds
        times.append(Double(t1 - t0) / 1_000_000.0)
    }
    times.sort()
    let median = times[times.count / 2]
    let p90 = times[Int(Double(times.count) * 0.9)]
    expect(median < 4.0, "cost",
           "TestPlace with 3 probes at 230x75: render median \(String(format: "%.3f", median)) ms (p90 \(String(format: "%.3f", p90)) ms, max \(String(format: "%.3f", times.last ?? 0)) ms), under 4 ms = \(median < 4.0)")
}

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
print("all checks passed")
