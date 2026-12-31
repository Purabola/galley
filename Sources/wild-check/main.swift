import Foundation
import simd
import Darwin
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
    // probes only: every other species is off, even one whose home is this place (the test dog)
    for type in Creatures.all where type.species.key != probeKey {
        o.species[type.species.key] = SpeciesOptions(on: false)
    }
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
                    let c = room.contain(a.pos, radius: a.radius, sink: a.sink)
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

// MARK: (k) Shade: light, ramp, rim, colour, band

do {
    // light: the formula, the facing term, the haze, and the explicit weights
    var cam = Camera()
    cam.pos = V3(0, 0.5, 5)
    cam.right = V3(1, 0, 0)
    cam.up = V3(0, 1, 0)
    cam.fwd = V3(0, 0, -1)
    cam.focal = 100
    cam.aspect = 2
    cam.cx = 0
    cam.cy = 0
    cam.hazeFrom = 4.7
    let near = V3(0, 0, 2)
    let far = V3(0, 0, -2)
    let light = norm(V3(-0.4, 0.8, 0.4))
    let normals: [V3] = [V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, -1), norm(V3(0.3, -0.5, 0.8)),
                         norm(V3(0, 0.5, 1))]
    var formulaOK = true
    var formulaWorst: Float = 0
    for n in normals {
        for p in [near, far] {
            let toCam = norm(cam.pos - p)
            let f = max(0, simd_dot(n, toCam))
            let z = cam.project(p).z
            let exp = min(0.3 + 0.5 * max(0, simd_dot(n, light)) + 0.3 * f * f, 1) * (0.45 + 0.55 * cam.fog(z))
            let got = Shade.lum(normal: n, at: p, cam: cam, light: light)
            let err = abs(got - exp)
            formulaWorst = max(formulaWorst, err)
            if !(err < 1e-5) { formulaOK = false }
        }
    }
    // explicit weights: ambient only, sun only, facing only
    let toEye = norm(cam.pos - near)
    let amb = Shade.lum(normal: toEye, at: near, cam: cam, light: light, ambient: 0.4, sun: 0, facing: 0)
    let sun = Shade.lum(normal: light, at: near, cam: cam, light: light, ambient: 0, sun: 1, facing: 0)
    let face = Shade.lum(normal: toEye, at: near, cam: cam, light: light, ambient: 0, sun: 0, facing: 0.25)
    let nearFog = cam.fog(cam.project(near).z)
    let weightsOK = abs(amb - 0.4 * (0.45 + 0.55 * nearFog)) < 1e-5
        && abs(sun - 1 * (0.45 + 0.55 * nearFog)) < 1e-5
        && abs(face - 0.25 * (0.45 + 0.55 * nearFog)) < 1e-5
    // facing the eye with the light behind the eye: brightest on the eye-facing normal, lower toward the silhouette
    let on = Shade.lum(normal: toEye, at: near, cam: cam, light: toEye)
    let half = Shade.lum(normal: norm(toEye + V3(1, 0, 0)), at: near, cam: cam, light: toEye)
    let edge = Shade.lum(normal: norm(simd_cross(toEye, V3(0, 1, 0))), at: near, cam: cam, light: toEye)
    let directionOK = on > half && half > edge && abs(on - 1) < 1e-5 && abs(edge - 0.3) < 1e-5
    // fog: the same normal far off is dimmer, by the haze at its depth
    let nearL = Shade.lum(normal: toEye, at: near, cam: cam, light: toEye)
    let farL = Shade.lum(normal: toEye, at: far, cam: cam, light: toEye)
    let farFog = cam.fog(cam.project(far).z)
    let fogOK = farFog < 1 && abs(farL - 1 * (0.45 + 0.55 * farFog)) < 1e-5 && farL < nearL
    // a normal that is not a number gives a finite value, the ambient term
    let nanL = Shade.lum(normal: V3(.nan, .nan, .nan), at: near, cam: cam, light: light)
    let nanOK = nanL.isFinite && abs(nanL - 0.3 * (0.45 + 0.55 * nearFog)) < 1e-5
    expect(formulaOK && weightsOK && directionOK && fogOK && nanOK, "shade lum",
           "formula matches for \(normals.count) normals x 2 depths (worst err \(String(format: "%.2e", formulaWorst))), explicit weights = \(weightsOK), eye-facing \(String(format: "%.3f", on)) > half \(String(format: "%.3f", half)) > silhouette \(String(format: "%.3f", edge)) = \(directionOK), fog near \(String(format: "%.3f", nearL)) > far \(String(format: "%.3f", farL)) = \(fogOK), NaN normal -> \(String(format: "%.3f", nanL)) finite = \(nanOK)")

    // colour: base x (floor + k x lum)
    let base = rgb(200, 120, 60)
    let c1 = Shade.color(base, lum: 0.5)
    let c1exp = base * (0.36 + 0.7 * 0.5)
    let c2 = Shade.color(base, lum: 0.25, floor: 0.2, k: 0.5)
    let c2exp = base * (0.2 + 0.5 * 0.25)
    let cNaN = Shade.color(base, lum: .nan)
    let colorOK = simd_distance(c1, c1exp) < 1e-6 && simd_distance(c2, c2exp) < 1e-6
        && finite(cNaN) && simd_distance(cNaN, base * 0.36) < 1e-6
    expect(colorOK, "shade color",
           "lum 0.5 -> \(String(format: "%.4f", c1.x))/\(String(format: "%.4f", c1exp.x)) (floor 0.36 k 0.7), explicit -> \(String(format: "%.4f", c2.x))/\(String(format: "%.4f", c2exp.x)), NaN -> finite \(finite(cNaN)) = \(colorOK)")

    // ramp: mapping table for 0, 0.25, 0.5, 0.75, 1 and NaN
    let rampText = " .:-=+*#%@"
    let bytes = Array(rampText.utf8)
    let n = Float(bytes.count)
    let gamma: Float = 0.85
    let ramp = Ramp(rampText)
    var rampOK = ramp.count == bytes.count
    var table: [String] = []
    for l: Float in [0, 0.25, 0.5, 0.75, 1] {
        let idx = min(Int(pow(clamp01(l), gamma) * n), bytes.count - 1)
        let exp = bytes[idx]
        let got = ramp.glyph(l)
        if got != exp { rampOK = false }
        table.append("\(l)->\(got == 32 ? "_" : String(UnicodeScalar(got)))")
    }
    let nanGlyph = ramp.glyph(.nan)
    let nanRampOK = nanGlyph == bytes[0]
    let clampRampOK = ramp.glyph(-1) == bytes[0] && ramp.glyph(.infinity) == bytes[bytes.count - 1]
        && ramp.glyph(2) == bytes[bytes.count - 1]
    let linear = Ramp("ab", gamma: 1)
    let gammaOK = linear.glyph(0.2) == ch("a") && linear.glyph(0.5) == ch("b")
        && Ramp("ab", gamma: .nan).glyph(0.5) == Ramp("ab").glyph(0.5)
    let emptyRampOK = Ramp("").glyph(0.5) == 0 && Ramp("").count == 0
    expect(rampOK && nanRampOK && clampRampOK && gammaOK && emptyRampOK, "ramp",
           "Ramp(\" .:-=+*#%@\", gamma 0.85): \(table.joined(separator: " ")), NaN -> first glyph (space) = \(nanRampOK), -1/inf/2 clamp = \(clampRampOK), gamma 1 and bad gamma = \(gammaOK), empty = \(emptyRampOK)")
}

// MARK: (k2) Shade.band

do {
    let count: Float = 4, duty: Float = 0.5
    let width = duty / count
    var boundsOK = true
    for k in 0..<4 {
        let start = Float(k) / count
        let mid = start + width * 0.5
        let justBefore = start + width - 1e-4
        let justAfter = start + width + 1e-4
        if !Shade.band(mid, count: count, duty: duty) { boundsOK = false }
        if !Shade.band(justBefore, count: count, duty: duty) { boundsOK = false }
        if Shade.band(justAfter, count: count, duty: duty) { boundsOK = false }
        if k > 0 && Shade.band(start - 1e-4, count: count, duty: duty) { boundsOK = false }
    }
    // count transitions of a fine sampling: 8 for 4 half-bands ending at 1 (the last falls off at u = 1)
    var transitions = 0
    var prev = Shade.band(0, count: count, duty: duty)
    let samples = 4000
    for k in 1...samples {
        let u = Float(k) / Float(samples)
        let on = Shade.band(u, count: count, duty: duty)
        if on != prev { transitions += 1 }
        prev = on
    }
    let edgesOK = transitions == 8
    let fullOn = (0...10).allSatisfy { Shade.band(Float($0) / 10, count: count, duty: 1) }
    let allOff = (0...10).allSatisfy { !Shade.band(Float($0) / 10, count: count, duty: 0) }
    let badOK = !Shade.band(0.5, count: 0, duty: 0.5) && !Shade.band(0.5, count: -3, duty: 0.5)
        && !Shade.band(.nan, count: count, duty: duty) && !Shade.band(0.5, count: count, duty: .nan)
        && !Shade.band(0.5, count: .nan, duty: duty) && !Shade.band(0.5, count: count, duty: -1)
    // wobble: zero wobble is the plain bands; a wobble moves some edges
    var wobbleSame = true
    var wobbleMoved = false
    for k in 0..<200 {
        let u = (Float(k) + 0.5) / 200
        let plain = Shade.band(u, count: count, duty: duty)
        if Shade.band(u, count: count, duty: duty, wobble: 0) != plain { wobbleSame = false }
        if Shade.band(u, count: count, duty: duty, wobble: 0.2) != plain { wobbleMoved = true }
    }
    let wobbleOK = wobbleSame && wobbleMoved
    expect(boundsOK && edgesOK && fullOn && allOff && badOK && wobbleOK, "shade band",
           "4 bands of duty 0.5 in [0,1): starts/mids/ends on = \(boundsOK), \(transitions) transitions sampled 4000 (want 8) = \(edgesOK), duty 1 all on = \(fullOn), duty 0 all off = \(allOff), count 0/negative and NaN off = \(badOK), wobble 0 same and 0.2 moves = \(wobbleOK)")
}

// MARK: (k3) Shade.rim through Probe.cell: dark rim, bright silhouette, part boundary, another animal, threshold

do {
    let scene = WildScene(place: testPlace, grid: smallGrid, seed: 1, options: probeOptions(count: 1))
    guard let probe = scene.troupe(probeKey)?.animals.first else {
        expect(false, "shade rim", "no probe")
        exit(1)
    }
    let cols = 12, rows = 7
    let buf = CellBuffer(cols: cols, rows: rows)
    let ids = Pen.Ids(100..<108)
    // rows 1...5: part 0 (oid 100) cols 1...3, part 1 (oid 101) cols 4...5, another animal (oid 500) cols 6...7
    for r in 1...5 {
        for c in 1...7 {
            let i = r * cols + c
            buf.mat[i] = Mat.creature
            buf.depth[i] = 5
            switch c {
            case 1...3: buf.oid[i] = 100
            case 4...5: buf.oid[i] = 101
            default: buf.oid[i] = 500
            }
            buf.lum[i] = 0.8
        }
    }
    var cursor = Patch.Cursor(buf)
    func cellAt(_ c: Int, _ r: Int) -> (glyph: UInt8, color: V3) {
        cursor.cell(probe, c, r, r * cols + c, ids: ids)
    }
    // dark silhouette cell: col 1 is the left edge of part 0
    let iDark = 3 * cols + 1
    buf.lum[iDark] = 0.2
    var e = buf.rim(1, 3)
    let darkGot = cellAt(1, 3).glyph
    let darkExp = rimGlyph(e.gx, e.gy, round: true)
    let darkOK = e.edge && darkGot == darkExp
    // bright silhouette cell: keeps the ramp instead of an outline
    buf.lum[iDark] = 0.8
    let brightGot = cellAt(1, 3).glyph
    let brightOK = brightGot == Ramp(" .:-=+*#%@").glyph(0.8) && brightGot != darkExp
    // exactly on the threshold: lum < below is false, so the ramp
    buf.lum[iDark] = 0.5
    let atGot = cellAt(1, 3).glyph
    let atOK = atGot == Ramp(" .:-=+*#%@").glyph(0.5)
    buf.lum[iDark] = 0.4999
    let belowGot = cellAt(1, 3).glyph
    let belowOK = belowGot == darkExp
    // part boundary in the light: col 3 of part 0 borders part 1 (col 4), same animal
    let iPart = 3 * cols + 3
    buf.lum[iPart] = 0.9
    e = buf.rim(3, 3)
    let partGot = cellAt(3, 3).glyph
    let partExp = rimGlyph(e.gx, e.gy, round: true)
    let partOK = e.edge && partGot == partExp && partGot != Ramp(" .:-=+*#%@").glyph(0.9)
    // boundary with another animal's part: no outline in the light
    let iOther = 3 * cols + 5
    buf.lum[iOther] = 0.9
    e = buf.rim(5, 3)
    let otherGot = cellAt(5, 3).glyph
    let otherOK = e.edge && otherGot == Ramp(" .:-=+*#%@").glyph(0.9)
    // interior: no rim at all, even in the dark
    let iMid = 3 * cols + 2
    buf.lum[iMid] = 0.2
    let interiorGot = cellAt(2, 3).glyph
    let interiorOK = !buf.rim(2, 3).edge && interiorGot == Ramp(" .:-=+*#%@").glyph(0.2)
    // color: finite, and from Shade.color
    buf.lum[iDark] = 0.2
    let col = cellAt(1, 3).color
    let base = lerp(rgb(120, 104, 70), rgb(224, 206, 150), 0.2)
    let colOK = finite(col) && simd_distance(col, Shade.color(base, lum: 0.2, floor: 0.3, k: 0.6)) < 1e-6
    // Pen.Ids.owns: a run owns its own ids and nothing else
    let ownsOK = ids.owns(100) && ids.owns(107) && !ids.owns(99) && !ids.owns(108) && Pen.Ids(5..<5).owns(5)
    expect(darkOK && brightOK && atOK && belowOK && partOK && otherOK && interiorOK && colOK && ownsOK,
           "shade rim",
           "dark silhouette rim = \(darkOK), bright silhouette ramp = \(brightOK), lum 0.5 -> ramp = \(atOK), lum 0.4999 -> rim = \(belowOK), part boundary in the light -> rim = \(partOK), another animal -> ramp = \(otherOK), interior dark -> ramp = \(interiorOK), colour = \(colOK), Ids.owns = \(ownsOK)")
}

// MARK: (l) light smoothing: kernel, rim blend, parts apart, factor 0, NaN

do {
    let cols = 16, rows = 10
    func kernelExpected(_ buf: CellBuffer, _ orig: [Float], _ c: Int, _ r: Int) -> Float {
        let i = r * cols + c
        let oid = buf.oid[i]
        let own = orig[i]
        var num: Float = 0, den: Float = 0
        for dr in -1...1 {
            let rr = r + dr
            if rr < 0 || rr >= rows { continue }
            let wr: Float = dr == 0 ? 2 : 1
            for dc in -1...1 {
                let cc = c + dc
                if cc < 0 || cc >= cols { continue }
                let j = rr * cols + cc
                if buf.mat[j] != Mat.creature || buf.oid[j] != oid { continue }
                let w = wr * (dc == 0 ? 2 : 1)
                num += w * orig[j]
                den += w
            }
        }
        let avg = num / den
        let target = buf.rim(c, r).edge ? 0.5 * own + 0.5 * avg : avg
        return target
    }
    // one part, alternating light 0.2 / 0.8 per cell
    let one = CellBuffer(cols: cols, rows: rows)
    for r in 1..<9 {
        for c in 2..<14 {
            let i = r * cols + c
            one.mat[i] = Mat.creature
            one.oid[i] = 100
            one.depth[i] = 5
            one.lum[i] = (c + r) % 2 == 0 ? 0.2 : 0.8
        }
    }
    let orig = one.lum
    var scratch = [Float](repeating: 0, count: cols * rows)
    WildScene.smoothLights(one, scratch: &scratch, factor: { _ in 1 })
    var worstInterior: Float = 0
    for r in 2..<8 {
        for c in 3..<13 {
            worstInterior = max(worstInterior, abs(one.lum[r * cols + c] - 0.5))
        }
    }
    let interiorOK = worstInterior <= 0.1
    var kernelOK = true
    var rimBlended = 0
    var worstKernel: Float = 0
    for r in 0..<rows {
        for c in 0..<cols {
            let i = r * cols + c
            guard one.mat[i] == Mat.creature else { continue }
            let exp = kernelExpected(one, orig, c, r)
            let err = abs(one.lum[i] - exp)
            worstKernel = max(worstKernel, err)
            if !(err < 1e-5) { kernelOK = false }
            if one.rim(c, r).edge { rimBlended += 1 }
        }
    }
    // a rim cell differs from its full average, dragged 50/50 toward its own value
    let rimCell = 1 * cols + 2
    var rimNotPlain = true
    do {
        // plain neighbourhood average for the rim cell at (2, 1)
        let c = 2, r = 1
        let oid = one.oid[r * cols + c]
        var num: Float = 0, den: Float = 0
        for dr in -1...1 {
            let rr = r + dr
            if rr < 0 || rr >= rows { continue }
            let wr: Float = dr == 0 ? 2 : 1
            for dc in -1...1 {
                let cc = c + dc
                if cc < 0 || cc >= cols { continue }
                let j = rr * cols + cc
                if one.mat[j] != Mat.creature || one.oid[j] != oid { continue }
                let w = wr * (dc == 0 ? 2 : 1)
                num += w * orig[j]
                den += w
            }
        }
        let avg = num / den
        let plain = orig[r * cols + c] + (avg - orig[r * cols + c])
        if abs(one.lum[rimCell] - plain) < 1e-4 { rimNotPlain = false }
        if abs(one.lum[rimCell] - (0.5 * orig[r * cols + c] + 0.5 * avg)) > 1e-5 { rimNotPlain = false }
    }
    // factor 0 leaves every light as it was
    let zero = CellBuffer(cols: cols, rows: rows)
    for i in 0..<(cols * rows) { zero.mat[i] = one.mat[i]; zero.oid[i] = one.oid[i]; zero.depth[i] = one.depth[i]; zero.lum[i] = orig[i] }
    var scratchZero = [Float](repeating: 0, count: cols * rows)
    WildScene.smoothLights(zero, scratch: &scratchZero, factor: { _ in 0 })
    let zeroOK = zero.lum == orig
    // two adjacent parts do not mix
    let two = CellBuffer(cols: cols, rows: 6)
    for r in 1..<5 {
        for c in 1..<15 {
            let i = r * cols + c
            two.mat[i] = Mat.creature
            two.depth[i] = 5
            if c < 7 {
                two.oid[i] = 100
                two.lum[i] = 0.2
            } else {
                two.oid[i] = 101
                two.lum[i] = 0.8
            }
        }
    }
    var scratchTwo = [Float](repeating: 0, count: cols * 6)
    WildScene.smoothLights(two, scratch: &scratchTwo, factor: { _ in 1 })
    var mixOK = true
    var worstMix: Float = 0
    for r in 0..<6 {
        for c in 0..<cols {
            let i = r * cols + c
            guard two.mat[i] == Mat.creature else { continue }
            let want: Float = two.oid[i] == 100 ? 0.2 : 0.8
            worstMix = max(worstMix, abs(two.lum[i] - want))
            if abs(two.lum[i] - want) > 1e-5 { mixOK = false }
        }
    }
    let seamA = two.lum[3 * cols + 6], seamB = two.lum[3 * cols + 7]
    // a light that is not a number comes out finite; a factor that is not a number turns the pass off
    let nanBuf = CellBuffer(cols: 4, rows: 3)
    for c in 0..<4 {
        let i = 1 * 4 + c
        nanBuf.mat[i] = Mat.creature
        nanBuf.oid[i] = 1
        nanBuf.depth[i] = 5
        nanBuf.lum[i] = c == 1 ? .nan : 0.4
    }
    var scratchNaN = [Float](repeating: 0, count: 12)
    WildScene.smoothLights(nanBuf, scratch: &scratchNaN, factor: { _ in 1 })
    let nanLumOK = nanBuf.lum.allSatisfy { $0.isFinite }
    let nanFactorBuf = CellBuffer(cols: 4, rows: 3)
    for c in 0..<4 {
        let i = 1 * 4 + c
        nanFactorBuf.mat[i] = Mat.creature
        nanFactorBuf.oid[i] = 1
        nanFactorBuf.depth[i] = 5
        nanFactorBuf.lum[i] = 0.4
    }
    var scratchNF = [Float](repeating: 0, count: 12)
    WildScene.smoothLights(nanFactorBuf, scratch: &scratchNF, factor: { _ in .nan })
    var nanFactorOK = true
    for i in 0..<nanFactorBuf.count where nanFactorBuf.mat[i] == Mat.creature {
        if abs(nanFactorBuf.lum[i] - 0.4) >= 1e-6 { nanFactorOK = false }
    }
    expect(interiorOK && kernelOK && rimNotPlain && rimBlended > 0, "smoothing kernel",
           "alternating 0.2/0.8 one part: interior worst |lum - 0.5| = \(String(format: "%.4f", worstInterior)) <= 0.1 = \(interiorOK), all cells match [1,2,1]x[1,2,1] same-oid average with 50/50 rim blend (worst err \(String(format: "%.2e", worstKernel)), \(rimBlended) rim cells) = \(kernelOK), rim cell is half its own = \(rimNotPlain)")
    expect(zeroOK && mixOK && nanLumOK && nanFactorOK, "smoothing parts",
           "factor 0 unchanged = \(zeroOK), two adjacent parts (0.2 | 0.8) keep their values, worst drift \(String(format: "%.5f", worstMix)) = \(mixOK), seam cells \(String(format: "%.2f", seamA))/\(String(format: "%.2f", seamB)), NaN light finite = \(nanLumOK), NaN factor leaves lights = \(nanFactorOK)")

    // Species.smoothing: default 1, kept in 0...1
    let plain = Species(key: "x", name: "x", names: "xs", about: "", realms: [.ground], size: 1)
    let zeroS = Species(key: "x", name: "x", names: "xs", about: "", realms: [.ground], size: 1, smoothing: 0)
    let over = Species(key: "x", name: "x", names: "xs", about: "", realms: [.ground], size: 1, smoothing: 2)
    let neg = Species(key: "x", name: "x", names: "xs", about: "", realms: [.ground], size: 1, smoothing: -1)
    let nanS = Species(key: "x", name: "x", names: "xs", about: "", realms: [.ground], size: 1, smoothing: .nan)
    let speciesOK = plain.smoothing == 1 && probeType.species.smoothing == 1 && zeroS.smoothing == 0
        && over.smoothing == 1 && neg.smoothing == 0 && nanS.smoothing == 0
    expect(speciesOK, "species smoothing",
           "default = \(plain.smoothing), probe = \(probeType.species.smoothing), 0 -> \(zeroS.smoothing), 2 -> \(over.smoothing), -1 -> \(neg.smoothing), NaN -> \(nanS.smoothing)")
}

// MARK: (m) probe and tiger renders: smoothing reduces glyph changes along body rows

do {
    let big = Grid(cols: 230, rows: 75, cellAspect: 2)
    // transitions between adjacent cells of one species along each row of the frame
    func changes(of key: String, _ scene: WildScene) -> (changes: Int, cells: Int) {
        let n = scene.cols * scene.rows
        guard scene.glyphs.count == n else { return (0, 0) }
        let who = scene.cellSpecies()
        var changes = 0, cells = 0
        for r in 0..<scene.rows {
            let base = r * scene.cols
            var prev: UInt8 = 0
            var prevOurs = false
            for c in 0..<scene.cols {
                let i = base + c
                let g = scene.glyphs[i]
                let ours = g != 0 && who[i] == key
                if ours {
                    cells += 1
                    if prevOurs && g != prev { changes += 1 }
                }
                prev = g
                prevOurs = ours
            }
        }
        return (changes, cells)
    }
    func probeScene(_ smoothing: Float?) -> WildScene {
        let s = WildScene(place: testPlace, grid: big, seed: 12_345, options: probeOptions(count: 1, spread: 0.2))
        s.smoothingOverride = smoothing
        for _ in 0..<90 { s.advance(1.0 / 60.0) }
        s.render()
        return s
    }
    let pOff = changes(of: probeKey, probeScene(0))
    let pOn = changes(of: probeKey, probeScene(nil))
    let probeDrop = pOff.changes > 0 ? 1 - Double(pOn.changes) / Double(pOff.changes) : 0

    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, "probe and tiger smoothing", "no jungle place in Places.all")
        exit(1)
    }
    // The tiger is sampled every 10 s for two minutes and the counts summed, so the check does not hang on a few moments
    // of its behaviour (turning on the spot changes its light for real, and smoothing should not remove that).
    let sampleSteps = (1...12).map { $0 * 600 }
    func tigerScenes(_ smoothing: Float?, _ each: (WildScene) -> Void) {
        let s = WildScene(place: jungle, grid: big, seed: 12_345)
        s.smoothingOverride = smoothing
        var done = 0
        for target in sampleSteps {
            while done < target { s.advance(1.0 / 60.0); done += 1 }
            s.render()
            each(s)
        }
    }
    var tOff = (cells: 0, changes: 0), tOn = (cells: 0, changes: 0)

    // the tiger's shaded fill: the glyphs the ramp picks from its light. Rim and mark glyphs are fixed rules, so
    // the smoothing pass can only change the fill glyph runs; count changes between neighbouring fill cells.
    let rimOrMark = Set<UInt8>("()-_/\\|".utf8)
    func fillChanges(by key: String, _ scene: WildScene) -> (changes: Int, cells: Int, rows: Int) {
        let who = scene.cellSpecies()
        var total = 0, cells = 0, rows = 0
        for r in 0..<scene.rows {
            let base = r * scene.cols
            var prev: UInt8 = 0
            var prevFill = false
            var rowChanges = 0
            for c in 0..<scene.cols {
                let i = base + c
                let g = scene.glyphs[i]
                // a stripe drawn as dark fill (ModelLook.stripeAsFill) is a mark, not shaded fill: its edges are the
                // coat's pattern, which smoothing must keep. Stripe cells are far darker than any lit fur (red
                // under 0.27; the fur's floor keeps its red above 0.3).
                let stripeFill = scene.colors[i].x < 0.27
                let fill = g != 0 && who[i] == key && !rimOrMark.contains(g) && !stripeFill
                if fill {
                    cells += 1
                    if prevFill && g != prev {
                        total += 1
                        rowChanges += 1
                    }
                }
                prev = g
                prevFill = fill
            }
            if rowChanges > 0 { rows += 1 }
        }
        return (total, cells, rows)
    }
    var fOff = (changes: 0, cells: 0, rows: 0), fOn = (changes: 0, cells: 0, rows: 0)
    tigerScenes(0) { s in
        let a = changes(of: "tiger", s); tOff.cells += a.cells; tOff.changes += a.changes
        let b = fillChanges(by: "tiger", s); fOff.changes += b.changes; fOff.cells += b.cells; fOff.rows += b.rows
    }
    tigerScenes(nil) { s in
        let a = changes(of: "tiger", s); tOn.cells += a.cells; tOn.changes += a.changes
        let b = fillChanges(by: "tiger", s); fOn.changes += b.changes; fOn.cells += b.cells; fOn.rows += b.rows
    }
    let tigerDrop = tOff.changes > 0 ? 1 - Double(tOn.changes) / Double(tOff.changes) : 0
    let fillDrop = fOff.changes > 0 ? 1 - Double(fOn.changes) / Double(fOff.changes) : 0
    // per-cell fill change rate with smoothing off: a fill that is already smooth has nothing to drop
    let fillRateOff = fOff.cells > 0 ? Double(fOff.changes) / Double(fOff.cells) : 1
    let alreadySmooth = fillRateOff < 0.15
    let ok = fOn.cells > 0 && ((fOff.changes > 0 && fillDrop >= 0.10) || alreadySmooth) && pOn.changes <= pOff.changes
    expect(ok, "probe and tiger smoothing",
           "230x75, seed 12345: probe (test place, 90 steps) \(pOn.cells) cells, glyph changes along its body rows \(pOff.changes) -> \(pOn.changes) (drop \(String(format: "%.1f", probeDrop * 100))%); tiger (Jungle, every 10 s to 120 s summed, \(tOn.cells) cells) all glyph changes \(tOff.changes) -> \(tOn.changes) (drop \(String(format: "%.1f", tigerDrop * 100))%), shaded-fill glyph changes \(fOff.changes) -> \(fOn.changes) (drop \(String(format: "%.1f", fillDrop * 100))%, must be >= 10% or fill already smooth with smoothing off, \(String(format: "%.3f", fillRateOff)) changes per fill cell, must be < 0.15, over \(fOn.rows) rows of \(fOn.cells) fill cells)")
}

// MARK: (n) cost: smoothing in the Jungle at 230x75 with three tigers

do {
    if let jungle = Places.all.first(where: { $0.place.key == "jungle" }) {
        var opts = SceneOptions()
        for type in Creatures.all {
            let key = type.species.key
            if key == "tiger" {
                opts.species[key] = SpeciesOptions(on: true, count: 3, spread: 0.35)
            } else {
                opts.species[key] = SpeciesOptions(on: false)
            }
        }
        let big = Grid(cols: 230, rows: 75, cellAspect: 2)
        let scene = WildScene(place: jungle, grid: big, seed: 0x5EED_0001, options: opts)
        for _ in 0..<1200 { scene.advance(1.0 / 60.0) }
        scene.smoothingOverride = 1
        for _ in 0..<8 { scene.render() }
        let cells = scene.drawnCells(of: "tiger")
        // process CPU time: other work on the machine cannot stretch it the way it stretches the wall clock
        func cpuNanos() -> UInt64 {
            var ts = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts)
            return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
        }
        func timed(_ smoothing: Float?) -> Double {
            scene.smoothingOverride = smoothing
            let t0 = cpuNanos()
            scene.render()
            let t1 = cpuNanos()
            return Double(t1 - t0) / 1_000_000.0
        }
        var diffs: [Double] = []
        var onTimes: [Double] = []
        var offTimes: [Double] = []
        let pairs = 120
        for k in 0..<pairs {
            if k % 2 == 0 {
                let a = timed(1), b = timed(0)
                onTimes.append(a)
                offTimes.append(b)
                diffs.append(a - b)
            } else {
                let b = timed(0), a = timed(1)
                onTimes.append(a)
                offTimes.append(b)
                diffs.append(a - b)
            }
        }
        let meanDiff = diffs.reduce(0, +) / Double(max(diffs.count, 1))
        let medOn = onTimes.sorted()[max(onTimes.count / 2, 0)]
        let medOff = offTimes.sorted()[max(offTimes.count / 2, 0)]
        let medDiff = medOn - medOff
        let under = meanDiff < 0.3
        expect(under, "smoothing cost",
               "Jungle 230x75, 3 tigers (\(cells) cells) at 20 s: smoothing adds \(String(format: "%.3f", meanDiff)) ms/frame of CPU time (mean of \(pairs) paired renders, on \(String(format: "%.3f", medOn)) ms vs off \(String(format: "%.3f", medOff)) ms, median diff \(String(format: "%.3f", medDiff)) ms); must be under 0.3 ms = \(under)")
    } else {
        expect(false, "smoothing cost", "no jungle place in Places.all")
    }
}

// MARK: (o) smoothing edges: empty buffer, factor above 1, scene override values

do {
    // an empty buffer passes through without touching anything
    let empty = CellBuffer(cols: 0, rows: 0)
    var scratchEmpty: [Float] = []
    WildScene.smoothLights(empty, scratch: &scratchEmpty, factor: { _ in 1 })
    let emptyOK = empty.count == 0 && empty.lum.isEmpty

    // a factor above 1 is the full pass
    func checkerBuffer() -> CellBuffer {
        let b = CellBuffer(cols: 12, rows: 8)
        for r in 1..<7 {
            for c in 1..<11 {
                let i = r * 12 + c
                b.mat[i] = Mat.creature
                b.oid[i] = 100
                b.depth[i] = 5
                b.lum[i] = (c + r) % 2 == 0 ? 0.2 : 0.8
            }
        }
        return b
    }
    let one = checkerBuffer(), two = checkerBuffer()
    var s1 = [Float](repeating: 0, count: 12 * 8), s2 = [Float](repeating: 0, count: 12 * 8)
    WildScene.smoothLights(one, scratch: &s1, factor: { _ in 1 })
    WildScene.smoothLights(two, scratch: &s2, factor: { _ in 2.5 })
    let clampOK = one.lum == two.lum

    // the scene's override: 0, negative and NaN all turn it off; 2 is the same as 1
    func probeGlyphs(_ override: Float?) -> [UInt8] {
        let s = WildScene(place: testPlace, grid: smallGrid, seed: 123, options: probeOptions(count: 2, spread: 0.2))
        s.smoothingOverride = override
        for _ in 0..<30 { s.advance(1.0 / 60.0) }
        s.render()
        return s.glyphs
    }
    let offGlyphs = probeGlyphs(0)
    let nanGlyphs = probeGlyphs(.nan)
    let negGlyphs = probeGlyphs(-1)
    let oneGlyphs = probeGlyphs(1)
    let twoGlyphs = probeGlyphs(2)
    let defaultGlyphs = probeGlyphs(nil)
    let overrideOK = offGlyphs == nanGlyphs && offGlyphs == negGlyphs && oneGlyphs == twoGlyphs
        && oneGlyphs == defaultGlyphs && oneGlyphs != offGlyphs
    expect(emptyOK && clampOK && overrideOK, "smoothing edges",
           "empty buffer = \(emptyOK), factor 2.5 same as 1 = \(clampOK), override 0/NaN/-1 alike = \(offGlyphs == nanGlyphs && offGlyphs == negGlyphs), override 1/2/nil alike = \(oneGlyphs == twoGlyphs && oneGlyphs == defaultGlyphs), 1 differs from 0 = \(oneGlyphs != offGlyphs)")
}

// MARK: (p) ground shadows: a probe's shadow on the far side, none on the near side, empty landscape unchanged

do {
    let g = Grid(cols: 160, rows: 50, cellAspect: 2)
    let withProbe = WildScene(place: testPlace, grid: g, seed: 31, options: probeOptions(count: 1, spread: 0))
    let noAnimals = WildScene(place: testPlace, grid: g, seed: 31, options: probeOptions(on: false))
    guard let probe = withProbe.troupe(probeKey)?.animals.first else {
        expect(false, "shadow side", "no probe")
        exit(1)
    }
    // a clear patch of ground, away from the pool and the trunks
    let px: Float = -0.4, pz: Float = 0.2
    let room = withProbe.room
    let gy = room.ground(px, pz)
    probe.pos = V3(px, gy + probe.radius, pz)
    withProbe.render()
    noAnimals.render()
    let whoA = withProbe.cellSpecies()
    let whoB = noAnimals.cellSpecies()
    // where the shadow of the light falls across the ground: the horizontal direction away from the light
    let L = withProbe.place.light
    let dir = norm(V3(-L.x, 0, -L.z), V3(1, 0, 0))
    let foot = V3(px, gy, pz)
    let cam = withProbe.cam
    // the world point a ground cell shows: the ray through the middle of the cell, marched down to the ground
    func groundPoint(_ c: Int, _ r: Int) -> V3 {
        let along = cam.fwd + cam.right * ((Float(c) + 0.5 - cam.cx) / (cam.focal * cam.aspect))
            + cam.up * ((cam.cy - (Float(r) + 0.5)) / cam.focal)
        guard along.y < -0.01 else { return V3(cam.pos.x, gy, cam.pos.z) }
        let mid = foot - cam.pos
        var z = max(simd_dot(mid, cam.fwd), 0.5)
        for _ in 0..<6 {
            let p = cam.pos + along * z
            z += (p.y - room.ground(p.x, p.z)) / -along.y
        }
        return cam.pos + along * z
    }

    @inline(__always) func luma(_ c: V3) -> Float { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }
    // the oval the probe's body stands over, on the ground
    let fh = norm(V3(probe.facing.x, 0, probe.facing.z), V3(1, 0, 0))
    let sh = V3(-fh.z, 0, fh.x)
    let halfLen = max(0.5 * probe.size, 1e-4), halfWid = max(probe.radius, 1e-4)
    func underBody(_ p: V3) -> Bool {
        let d = V3(p.x - px, 0, p.z - pz)
        let a = simd_dot(d, fh) / halfLen, b = simd_dot(d, sh) / halfWid
        return a * a + b * b <= 1
    }

    var changed = 0, darker = 0, inRange = 0
    var farCast = 0, farUnderCast = 0, farBeyondCast = 0, farMinRatio: Float = 1
    var nearFarCells = 0, nearFarChanged = 0
    var leastRatio: Float = 2
    for r in 0..<g.rows {
        for c in 0..<g.cols {
            let i = r * g.cols + c
            let b = noAnimals.colors[i]
            let a = withProbe.colors[i]
            // ground of the TestPlace: a green grain, sparse, and the same cell on both frames
            guard noAnimals.glyphs[i] != 0, withProbe.glyphs[i] != 0 else { continue }
            guard whoB[i] == "", whoA[i] == "" else { continue }
            guard b.y > 0, b.z / b.y < 0.8, b.x / b.y > 0.8, b.x / b.y < 1.05 else { continue }
            let p = groundPoint(c, r)
            let side = simd_dot(p - foot, dir)
            // well out on the near side, toward the light: nothing of the shadow reaches there
            if side < -0.7 {
                nearFarCells += 1
                if a != b || withProbe.glyphs[i] != noAnimals.glyphs[i] { nearFarChanged += 1 }
                continue
            }
            guard a != b else { continue }
            changed += 1
            let ratio = b.x > 0 ? a.x / b.x : 1
            let dark = 1 - ratio
            leastRatio = min(leastRatio, ratio)
            if luma(a) < luma(b) { darker += 1 }
            if ratio >= 0.25 - 1e-4 && ratio < 1 { inRange += 1 }
            // the cast shadow: darker than 2%; the faint wide sky shadow sits under the body on every side
            if side > 0 && dark > 0.02 {
                farCast += 1
                farMinRatio = min(farMinRatio, ratio)
                if underBody(p) { farUnderCast += 1 } else { farBeyondCast += 1 }
            }
        }
    }
    let okSide = farUnderCast > 0 && farCast > 0 && nearFarCells > 0 && nearFarChanged == 0
        && changed > 0 && darker == changed && inRange == changed
    expect(okSide, "shadow side",
           "probe standing at (\(String(format: "%.2f", px)), \(pz)) on the TestPlace ground: \(changed) ground cells changed, all \(darker) darker, factor down to \(String(format: "%.3f", leastRatio)) in [0.25, 1) = \(inRange == changed); on the light's far side \(farCast) cells are in cast shadow (> 2% darker, factor down to \(String(format: "%.3f", farMinRatio))): \(farUnderCast) under the body, \(farBeyondCast) beyond it; on the near side beyond 0.7 m toward the light \(nearFarCells) ground cells, \(nearFarChanged) changed (must be 0)")

    // (b) with no animals the ground is unchanged bit for bit
    let emptyOn = WildScene(place: testPlace, grid: g, seed: 31, options: probeOptions(on: false))
    let emptyOff = WildScene(place: testPlace, grid: g, seed: 31, options: probeOptions(on: false))
    emptyOff.shadowsOn = false
    emptyOn.render()
    emptyOff.render()
    let sameGlyphs = emptyOn.glyphs == emptyOff.glyphs
    let sameColors = emptyOn.colors == emptyOff.colors
    let sameInk = emptyOn.ink == emptyOff.ink
    let reachOne = emptyOn.shadows.reaches(V3(px, gy, pz)) == 1
    let factorOne: Float = 0.25 + (1 - 0.25) * 1
    let badPoint = emptyOn.shadows.reaches(V3(.nan, .nan, .nan))
    let nanOK = badPoint == 1
    let okEmpty = sameGlyphs && sameColors && sameInk && reachOne && factorOne == 1 && nanOK
    expect(okEmpty, "shadow empty ground",
           "no animals: glyphs identical = \(sameGlyphs), colours identical = \(sameColors), ink identical = \(sameInk); empty map reaches its ground with 1 = \(reachOne), 0.25 + 0.75 x 1 == 1 = \(factorOne == 1), NaN point reaches 1 = \(nanOK)")

    // drawing the animals for the shadow pass changes nothing: the same steps, the same frame
    let drawn = WildScene(place: testPlace, grid: smallGrid, seed: 41, options: probeOptions(count: 2, spread: 0.2))
    let plain = WildScene(place: testPlace, grid: smallGrid, seed: 41, options: probeOptions(count: 2, spread: 0.2))
    drawn.render()
    for _ in 0..<60 {
        drawn.advance(1.0 / 60.0)
        drawn.render()
        plain.advance(1.0 / 60.0)
    }
    let posA = drawn.troupe(probeKey)?.animals.map { $0.pos } ?? []
    let posB = plain.troupe(probeKey)?.animals.map { $0.pos } ?? []
    let sameSteps = !posA.isEmpty && posA == posB
    let g0 = drawn.glyphs, c0 = drawn.colors
    drawn.castShadows()
    drawn.render()
    let sameFrame = drawn.glyphs == g0 && drawn.colors == c0
    expect(sameSteps && sameFrame, "shadow draw",
           "60 steps with a frame and its shadow pass drawn vs steps alone: 2 probes same positions = \(sameSteps); a frame drawn again after a shadow pass is the same glyphs and colours = \(sameFrame)")
}

// MARK: (q) shadow cost: the pass in the Jungle at 230x75 with three tigers

do {
    if let jungle = Places.all.first(where: { $0.place.key == "jungle" }) {
        var opts = SceneOptions()
        for type in Creatures.all {
            let key = type.species.key
            if key == "tiger" {
                opts.species[key] = SpeciesOptions(on: true, count: 3, spread: 0.35)
            } else {
                opts.species[key] = SpeciesOptions(on: false)
            }
        }
        let big = Grid(cols: 230, rows: 75, cellAspect: 2)
        let scene = WildScene(place: jungle, grid: big, seed: 0x5EED_0001, options: opts)
        for _ in 0..<1200 { scene.advance(1.0 / 60.0) }
        for _ in 0..<8 { scene.render() }
        let tigers = scene.troupe("tiger")?.animals.count ?? 0
        let cells = scene.drawnCells(of: "tiger")
        func cpuNanos() -> UInt64 {
            var ts = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts)
            return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
        }
        // warm the pass, then time it on its own
        scene.castShadows()
        var times: [Double] = []
        times.reserveCapacity(80)
        for _ in 0..<80 {
            let t0 = cpuNanos()
            scene.castShadows()
            let t1 = cpuNanos()
            times.append(Double(t1 - t0) / 1_000_000.0)
        }
        times.sort()
        let median = times[times.count / 2]
        let mean = times.reduce(0, +) / Double(times.count)
        let under = median < 0.6
        expect(under, "shadow cost",
               "Jungle 230x75, \(tigers) tigers (\(cells) cells) at 20 s: shadow pass median \(String(format: "%.3f", median)) ms, mean \(String(format: "%.3f", mean)) ms, max \(String(format: "%.3f", times.last ?? 0)) ms (80 runs of the pass, CPU time); must be under 0.6 ms = \(under)")
    } else {
        expect(false, "shadow cost", "no jungle place in Places.all")
    }
}

// MARK: (p) glTF import

runImportChecks()

// MARK: (q) imported model creatures

runModelChecks()

// MARK: (r) ModelPlace and TestLayoutPlace

runPlaceChecks()

// MARK: (s) imported-animal foot slide

runFootChecks()
runLegChecks()
runLangurChecks()
runFlycatcherChecks()
runStandoffChecks()
runGazeChecks()
runFramingChecks()
runWalkChecks()
runBlockedWalkChecks()
runPoseJumpChecks()

// MARK: (t) root-motion clips

runRootMotionChecks()

// MARK: (u) water mirror reflection coordinates

runWaterMirrorChecks()
runHotLoopChecks()
runCountsInLineCheck()

// MARK: (v) scenery cache

runCacheChecks()

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
print("all checks passed")
