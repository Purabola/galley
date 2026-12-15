import Foundation
import simd
import Darwin
import AsciiCore

/// The checks of ModelPlace and TestLayoutPlace: the layout import, room, camera, light, resolve defaults and cost.

private func placeTerrainHeight(_ mesh: ModelMesh, _ x: Float, _ z: Float) -> Float? {
    let pos = mesh.positions
    let idx = mesh.indices
    var best: Float? = nil
    var t = 0
    while t + 2 < idx.count {
        let ia = Int(idx[t]), ib = Int(idx[t + 1]), ic = Int(idx[t + 2])
        t += 3
        guard ia >= 0, ib >= 0, ic >= 0, ia < pos.count, ib < pos.count, ic < pos.count else { continue }
        let a = pos[ia], b = pos[ib], c = pos[ic]
        let area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
        guard abs(area) > 1e-9 else { continue }
        let inv = 1 / area
        let w0 = ((b.x - x) * (c.z - z) - (c.x - x) * (b.z - z)) * inv
        let w1 = ((c.x - x) * (a.z - z) - (a.x - x) * (c.z - z)) * inv
        let w2 = 1 - w0 - w1
        let eps: Float = -1e-4
        guard w0 >= eps, w1 >= eps, w2 >= eps else { continue }
        let y = w0 * a.y + w1 * b.y + w2 * c.y
        if best == nil || y > best! { best = y }
    }
    return best
}

private func placeCpuNanos() -> UInt64 {
    var ts = timespec()
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts)
    return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
}

/// A subclass that overrides the defaults: light, base colour and backdrop.
private final class TunedLayoutPlace: ModelPlace {
    override class var place: Place {
        Place(key: "testlayout_tuned", title: "Tuned layout", about: "A tuned test layout.", listed: false)
    }
    override class var layoutFile: String { "testplace.glb" }
    override func light(for clock: Clock) -> V3 { V3(0, 1, 0) }
    override func baseColor(for material: UInt8) -> V3 { rgb(255, 0, 255) }
    override var backdrop: Backdrop { Backdrop(top: Ink(0x010203), bottom: Ink(0x040506), vignette: 0) }
}

/// A subclass whose layout file does not exist: the placeholder layout takes its place.
private final class MissingLayoutPlace: ModelPlace {
    override class var place: Place {
        Place(key: "definitely_missing_place_layout_9f3a", title: "Missing layout", about: "No such file.", listed: false)
    }
}

func runPlaceChecks() {
    guard let layoutType = Places.all.first(where: { $0.place.key == "testlayout" }) else {
        expect(false, "model place setup", "no place with key testlayout in Places.all")
        return
    }
    let grid = Grid(cols: 230, rows: 75, cellAspect: 2)
    let scene = WildScene(place: layoutType, grid: grid, seed: 0x5EED_0001)
    guard let place = scene.place as? ModelPlace else {
        expect(false, "model place setup", "TestLayoutPlace is not a ModelPlace")
        return
    }
    let layout = place.layout
    let pl = layoutType.place

    // MARK: setup, file lookup and layout contents

    do {
        let fixture = ModelPlace.assetURL(key: "testplace")
        let fixtureOK = fixture.map { FileManager.default.fileExists(atPath: $0.path) && $0.lastPathComponent == "testplace.glb" } ?? false
        let terr = layout.terrain
        let terrTris = terr.map { $0.indices.count / 3 } ?? 0
        let ok = pl.key == "testlayout" && !pl.listed && layout.key == "testplace" && terr != nil
            && terrTris == 200 && layout.scenery.count == 5 && fixtureOK
        expect(ok, "model place setup",
               "key '\(pl.key)', listed \(pl.listed), layout '\(layout.key)', terrain \(terr?.name ?? "none") \(terrTris) tris, scenery \(layout.scenery.map { $0.mesh.name }), fixture found via #filePath = \(fixtureOK)")
    }

    // MARK: room ground matches the terrain mesh at 10 points within 2 cm

    do {
        var worst: Float = 0
        var checked = 0
        var valid = true
        let points: [(Float, Float)] = [
            (-7, -8), (-4, -3), (0, -6), (2, -2.5), (4, -9),
            (-6, 2), (1, 0), (3, 4), (-2, 5), (5, -4),
        ]
        var detail: [String] = []
        if let terr = layout.terrain {
            for (x, z) in points {
                guard let meshH = placeTerrainHeight(terr, x, z) else {
                    valid = false
                    detail.append("(\(x),\(z)): no triangle")
                    continue
                }
                let roomH = scene.room.ground(x, z)
                guard roomH.isFinite else { valid = false; continue }
                let err = abs(roomH - meshH)
                worst = max(worst, err)
                checked += 1
                detail.append("(\(x),\(z)): \(String(format: "%.4f", meshH)) vs \(String(format: "%.4f", roomH))")
            }
        } else {
            valid = false
        }
        expect(valid && checked == 10 && worst <= 0.02, "model place ground",
               "\(checked) terrain points, worst |room.ground - mesh height| = \(String(format: "%.5f", worst)) m (must be <= 0.02); " + detail.joined(separator: ", "))
    }

    // MARK: landmarks present (and a start for every realm)

    do {
        let room = scene.room
        let starts = [Realm.ground, .trees, .air].map { room.landmarks(.start($0)).count }
        let waters = room.landmarks(.water)
        let trunks = room.landmarks(.trunk)
        let perches = room.landmarks(.perch)
        let lookouts = room.landmarks(.lookout)
        let waterOK = waters.count == 1 && waters[0].across.x > 0 && waters[0].across.y > 0
            && abs(waters[0].at.x + 5.5) < 0.01 && abs(waters[0].across.x - 2) < 0.01 && abs(waters[0].across.y - 1.5) < 0.01
        let trunk = trunks.first
        let trunkOK = trunks.count == 1 && trunk.map {
            simd_distance($0.a, V3(2.5, 0.05, -1.5)) < 0.01 && simd_distance($0.b, V3(2.5, 2.05, -1.5)) < 0.01 && $0.radius > 0
        } ?? false
        let perch = perches.first
        let perchOK = perches.count == 1 && perch.map {
            simd_distance($0.a, V3(-1, 1.8, -1)) < 0.01 && simd_distance($0.b, V3(0, 2.1, -1.2)) < 0.01 && $0.radius > 0
        } ?? false
        let lookoutOK = lookouts.count == 1 && simd_distance(lookouts[0].at, V3(5, 3.1, -4)) < 0.01
        let ok = starts.allSatisfy { $0 > 0 } && waterOK && trunkOK && perchOK && lookoutOK
        expect(ok, "model place landmarks",
               "starts ground/trees/air = \(starts), water \(waters.count) at \(waters.first.map { "\($0.at)" } ?? "none") across \(waters.first?.across ?? .zero) = \(waterOK), trunk \(trunks.count) \(trunk.map { "\($0.a) -> \($0.b) r \(String(format: "%.2f", $0.radius))" } ?? "none") = \(trunkOK), perch \(perches.count) = \(perchOK), lookout \(lookouts.count) = \(lookoutOK)")
    }

    // MARK: camera height, orientation, framing rule for any grid

    do {
        let fresh = layoutType.init(grid: grid, seed: 1)
        let cam = fresh.cam
        let heightOK = abs(cam.pos.y - 1.2) <= 1e-3
        let lookOK = abs(cam.fwd.z + 1) < 1e-3 && abs(cam.fwd.x) < 1e-3 && abs(cam.fwd.y) < 1e-3
            && abs(cam.right.x - 1) < 1e-3 && abs(cam.up.y - 1) < 1e-3
        let yfov = layout.camera?.yfov ?? 0.69395518
        let expectedFocal = Float(grid.rows) / (2 * tan(yfov * 0.5))
        let focalOK = abs(cam.focal - expectedFocal) < 0.01
        let small = layoutType.init(grid: Grid(cols: 230, rows: 40, cellAspect: 2), seed: 1)
        let big = layoutType.init(grid: Grid(cols: 230, rows: 80, cellAspect: 2), seed: 1)
        let ratio = small.cam.focal > 0 ? big.cam.focal / small.cam.focal : 0
        let framingOK = abs(ratio - 2) < 1e-3
        expect(heightOK && lookOK && focalOK && framingOK, "model place camera",
               "camera.hero pos y \(String(format: "%.4f", cam.pos.y)) (must be 1.2), forward (\(String(format: "%.3f", cam.fwd.x)), \(String(format: "%.3f", cam.fwd.y)), \(String(format: "%.3f", cam.fwd.z))) = \(lookOK), focal \(String(format: "%.3f", cam.focal)) vs rows/(2 tan(yfov/2)) \(String(format: "%.3f", expectedFocal)) = \(focalOK); rows 40 -> 80 focal ratio \(String(format: "%.4f", ratio)) (must be 2) = \(framingOK)")
    }

    // MARK: light from the sun and the clock, and override hooks

    do {
        let p = layoutType.init(grid: grid, seed: 1)
        guard let mp = p as? ModelPlace else {
            expect(false, "model place light", "not a ModelPlace")
            return
        }
        let sun = layout.sun.map { simd_normalize($0) } ?? V3(0, 1, 0)
        mp.setClock(Clock(hour: 12, day: 172))
        let noon = mp.light
        let noonOK = simd_distance(noon, sun) < 1e-4
        mp.setClock(Clock(hour: 8, day: 172))
        let morning = mp.light
        mp.setClock(Clock(hour: 16, day: 172))
        let evening = mp.light
        mp.setClock(Clock(hour: 0, day: 172))
        let midnight = mp.light
        let dayLights = [noon, morning, evening, midnight]
        let unitOK = dayLights.allSatisfy { abs(simd_length($0) - 1) < 1e-3 && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        let swingOK = simd_distance(morning, noon) > 0.05 && simd_distance(evening, morning) > 0.05
        let moonOK = midnight.y > 0.2 && simd_distance(midnight, noon) > 0.2
        mp.setClock(Clock(hour: 12, day: 172))
        let dayBright = mp.daylight(for: Clock(hour: 12, day: 172))
        let nightBright = mp.daylight(for: Clock(hour: 0, day: 172))
        let brightOK = abs(dayBright - 1) < 1e-4 && nightBright < 0.35 && nightBright > 0

        // the defaults are overridable: a subclass changes light, base colour and backdrop
        let tuned = TunedLayoutPlace(grid: grid, seed: 1)
        let tunedOK = simd_distance(tuned.light, V3(0, 1, 0)) < 1e-5
            && simd_distance(tuned.baseColor(for: Mat.rock), rgb(255, 0, 255)) < 1e-5
            && tuned.backdrop.vignette == 0
            && simd_distance(mp.baseColor(for: Mat.rock), rgb(255, 0, 255)) > 0.1

        expect(noonOK && unitOK && swingOK && moonOK && brightOK && tunedOK, "model place light",
               "hour 12 vs layout sun = \(String(format: "%.5f", simd_distance(noon, sun))) \(noonOK), morning (\(String(format: "%.2f", morning.x)), \(String(format: "%.2f", morning.y)), \(String(format: "%.2f", morning.z))), evening (\(String(format: "%.2f", evening.x)), \(String(format: "%.2f", evening.y)), \(String(format: "%.2f", evening.z))), midnight (\(String(format: "%.2f", midnight.x)), \(String(format: "%.2f", midnight.y)), \(String(format: "%.2f", midnight.z))): all unit \(unitOK), sun swings \(swingOK), moon up at night \(moonOK); daylight noon \(String(format: "%.3f", dayBright)), midnight \(String(format: "%.3f", nightBright)) = \(brightOK); subclass overrides light, base colour and backdrop = \(tunedOK)")
    }

    // MARK: edges: bad clocks, points outside the ground, a look time that is not a number

    do {
        guard let mp = layoutType.init(grid: grid, seed: 1) as? ModelPlace else {
            expect(false, "model place edges", "not a ModelPlace")
            return
        }
        mp.setClock(Clock(hour: .nan, day: 172))
        let lNaN = mp.light
        let dNaN = mp.daylight(for: mp.clock)
        mp.setClock(Clock(hour: -6, day: 172))
        let lNeg = mp.light
        mp.setClock(Clock(hour: 18, day: 172))
        let l18 = mp.light
        mp.setClock(Clock(hour: 25, day: 172))
        let l25 = mp.light
        mp.setClock(Clock(hour: 1, day: 172))
        let l1 = mp.light
        let lightEdges = lNaN.x.isFinite && lNaN.y.isFinite && lNaN.z.isFinite && abs(simd_length(lNaN) - 1) < 1e-3
            && dNaN.isFinite && dNaN >= 0 && dNaN <= 1
            && simd_distance(lNeg, l18) < 1e-4 && simd_distance(l25, l1) < 1e-4
        let room = mp.room
        let gNaN = room.ground(.nan, .nan)
        let gFar = room.ground(1e6, -1e6)
        let wNear = room.halfWidth(room.depth.upperBound)
        let cFar = room.ceiling(room.depth.lowerBound)
        let roomEdges = gNaN.isFinite && gFar.isFinite && wNear.isFinite && wNear >= 0 && cFar.isFinite
        mp.look(.nan)
        let camNaN = mp.cam.pos.x.isFinite && mp.cam.pos.y.isFinite && mp.cam.pos.z.isFinite
        mp.look(1e9)
        let camFar = mp.cam.pos.x.isFinite && mp.cam.pos.y.isFinite && mp.cam.pos.z.isFinite
        expect(lightEdges && roomEdges && camNaN && camFar, "model place edges",
               "NaN hour -> light (\(String(format: "%.2f", lNaN.x)), \(String(format: "%.2f", lNaN.y)), \(String(format: "%.2f", lNaN.z))) unit = \(abs(simd_length(lNaN) - 1) < 1e-3), daylight \(String(format: "%.2f", dNaN)); hour -6 == hour 18 = \(simd_distance(lNeg, l18) < 1e-4), hour 25 == hour 1 = \(simd_distance(l25, l1) < 1e-4); ground(NaN) = \(gNaN), ground(1e6,-1e6) = \(gFar), halfWidth at near edge = \(wNear), ceiling at far edge = \(cFar) = \(roomEdges); look(NaN) finite = \(camNaN), look(1e9) finite = \(camFar)")
    }

    // MARK: placeholder fallback for a missing layout file

    do {
        let placeholder = ModelPlace.loadLayout(key: "bogus_place_key", file: "no_such_layout_file.glb")
        let directOK = placeholder.key == "bogus_place_key" && placeholder.terrain != nil && placeholder.camera != nil && placeholder.sun != nil
        let missing = MissingLayoutPlace(grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: 3)
        let room = missing.room
        let g = room.ground(0.5, -1.0)
        let finiteRoom = g.isFinite && room.halfWidth(0) > 0 && room.ceiling(0).isFinite && room.ceiling(0) > g
        let startsOK = [Realm.ground, .trees, .air].allSatisfy { !room.landmarks(.start($0)).isEmpty }
        let msc = WildScene(place: MissingLayoutPlace.self, grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: 3)
        for _ in 0..<30 { msc.advance(1.0 / 60.0) }
        msc.render()
        let fill = msc.fill().filled
        let ok = directOK && finiteRoom && startsOK && fill > 0.05 && abs(missing.cam.pos.y - 1.2) < 0.05
        expect(ok, "model place placeholder",
               "missing file -> layout '\(placeholder.key)', terrain \(placeholder.terrain != nil), camera \(placeholder.camera != nil) = \(directOK); room ground \(String(format: "%.3f", g)) finite \(finiteRoom), starts for every realm \(startsOK); scene renders fill \(String(format: "%.1f", fill * 100))%")
    }

    // MARK: resolve defaults: ground grain, sparse water, rims and ramps, threads

    do {
        let small = Grid(cols: 120, rows: 40, cellAspect: 2)
        let sc = WildScene(place: layoutType, grid: small, seed: 1)
        guard let mp = sc.place as? ModelPlace else {
            expect(false, "model place resolve", "not a ModelPlace")
            return
        }
        let lit = sc.shadows

        // ground: grain in every other laid column (firstEye == cam, so laid column is the column)
        let gw = 64, gh = 10
        let gbuf = CellBuffer(cols: gw, rows: gh)
        for r in 0..<gh {
            for c in 0..<gw {
                let i = r * gw + c
                gbuf.mat[i] = Mat.ground
                gbuf.oid[i] = ModelPlace.terrainOid
                gbuf.depth[i] = 6
                gbuf.lum[i] = 0.6
                gbuf.par[i] = V3((Float(c) - 32) * 0.1, 0, -2 + Float(r) * 0.05)
            }
        }
        var gDrawn = 0, gOdd = 0, gWrongGlyph = 0
        for r in 0..<gh {
            for c in 0..<gw {
                _ = mp.resolve(gbuf, c, r, t: 0, lit: lit)
                let g = gbuf.glyph[r * gw + c]
                if g != 0 {
                    gDrawn += 1
                    if c % 2 == 1 { gOdd += 1 }
                    if g != ch(".") && g != ch(":") { gWrongGlyph += 1 }
                }
            }
        }
        let groundOK = gDrawn == (gw / 2) * gh && gOdd == 0 && gWrongGlyph == 0

        // water: sparse - and ~
        let ww = 60, wh = 20
        let wbuf = CellBuffer(cols: ww, rows: wh)
        for r in 0..<wh {
            for c in 0..<ww {
                let i = r * ww + c
                wbuf.mat[i] = Mat.water
                wbuf.oid[i] = 2
                wbuf.depth[i] = 6
                wbuf.lum[i] = 0.7
                wbuf.par[i] = V3(-1.5 + Float(c) * 0.05, 0, -0.5 + Float(r) * 0.05)
            }
        }
        var wDash = 0, wTilde = 0, wBlank = 0, wWrong = 0
        for r in 0..<wh {
            for c in 0..<ww {
                _ = mp.resolve(wbuf, c, r, t: 2, lit: lit)
                let g = wbuf.glyph[r * ww + c]
                switch g {
                case ch("-"): wDash += 1
                case ch("~"): wTilde += 1
                case 0: wBlank += 1
                default: wWrong += 1
                }
            }
        }
        let wTotal = ww * wh
        let waterOK = wWrong == 0 && wDash + wTilde > 0 && wBlank > 0 && (wDash + wTilde) < wTotal * 3 / 4

        // solid: rim on the dark side plus the material's short ramp (a 24 x 10 block with a blank margin around it)
        let bc = 28, br = 14
        let rbuf = CellBuffer(cols: bc, rows: br)
        for r in 2..<12 {
            for c in 2..<26 {
                let i = r * bc + c
                rbuf.mat[i] = Mat.rock
                rbuf.oid[i] = 77
                rbuf.depth[i] = 6
                rbuf.lum[i] = 0.3
                rbuf.par[i] = V3(Float(c) * 0.1, 0.5, -2 + Float(r) * 0.1)
            }
        }
        var rimCells = 0, fillCells = 0, rockWrong = 0
        let rimSet = Set("()-_/\\|".utf8)
        let rampSet = Set(".:;+*#".utf8)
        for r in 2..<12 {
            for c in 2..<26 {
                _ = mp.resolve(rbuf, c, r, t: 0, lit: lit)
                let g = rbuf.glyph[r * bc + c]
                if rimSet.contains(g) { rimCells += 1 } else if rampSet.contains(g) { fillCells += 1 } else { rockWrong += 1 }
            }
        }
        let rockOK = rimCells > 0 && fillCells > 0 && rockWrong == 0

        // threads: the glyph follows the line's direction
        let tw = 4, th = 1
        let tbuf = CellBuffer(cols: tw, rows: th)
        let dirs: [V3] = [V3(5, 0, 0), V3(0, 5, 0), V3(5, 5, 0), V3(5, -5, 0)]
        let wants: [UInt8] = [ch("-"), ch("|"), ch("\\"), ch("/")]
        var threadOK = true
        for c in 0..<tw {
            tbuf.mat[c] = Mat.grass
            tbuf.oid[c] = 90
            tbuf.depth[c] = 6
            tbuf.lum[c] = 0.5
            tbuf.par[c] = dirs[c]
        }
        for c in 0..<tw {
            _ = mp.resolveThread(tbuf, c, 0, t: 0, lit: lit)
            if tbuf.glyph[c] != wants[c] { threadOK = false }
        }
        expect(groundOK && waterOK && rockOK && threadOK, "model place resolve",
               "ground grain: \(gDrawn) of \(gw * gh) cells drawn (\(gw / 2 * gh) even columns expected), odd columns drawn \(gOdd), wrong glyphs \(gWrongGlyph); water \(wTotal) cells: \(wDash) '-', \(wTilde) '~', \(wBlank) blank (sparse), wrong \(wWrong); rock 24x10: \(rimCells) rim glyphs, \(fillCells) ramp glyphs, wrong \(rockWrong); thread glyphs for - | \\ / = \(threadOK)")
    }

    // MARK: frame fill between 10% and 45% (230 x 75, 6 s, default options, as the acceptance render)

    do {
        let sc = WildScene(place: layoutType, grid: grid, seed: 0x5EED_0001)
        for _ in 0..<360 { sc.advance(1.0 / 60.0) }
        sc.render()
        let f = sc.fill()
        let pct = f.filled * 100
        let by = f.byMaterial
        let matsOK = (by[Mat.ground] ?? 0) > 0 && (by[Mat.water] ?? 0) > 0
            && (by[Mat.trunk] ?? 0) > 0 && (by[Mat.rock] ?? 0) > 0 && (by[Mat.grass] ?? 0) > 0
        let ok = f.filled >= 0.10 && f.filled <= 0.45
        expect(ok && matsOK, "model place fill",
               String(format: "230x75, 6 s, default options: fill %.1f%% (must be 10%%..45%%), chars %d; ground %d, water %d, trunk %d, rock %d, grass %d, all materials drawn = %@",
                      pct, sc.charCount, by[Mat.ground] ?? 0, by[Mat.water] ?? 0, by[Mat.trunk] ?? 0,
                      by[Mat.rock] ?? 0, by[Mat.grass] ?? 0, matsOK ? "true" : "false"))
    }

    // MARK: every species draws there, stays in the room, and nothing is a non-number

    do {
        var opts = SceneOptions()
        for type in Creatures.all {
            opts.species[type.species.key] = SpeciesOptions(on: true, count: 3, spread: 0.5)
        }
        let sc = WildScene(place: layoutType, grid: Grid(cols: 160, rows: 50, cellAspect: 2), seed: 99, options: opts)
        for _ in 0..<300 { sc.advance(1.0 / 60.0) }
        sc.render()
        var ok = true
        var detail: [String] = []
        let room = sc.room
        var cellsFinite = true
        for c in sc.colors where !(c.x.isFinite && c.y.isFinite && c.z.isFinite) { cellsFinite = false }
        for type in Creatures.all {
            let key = type.species.key
            let want = min(max(type.species.most, 1), 3)
            guard let t = sc.troupe(key) else {
                ok = false; detail.append("\(key): no troupe"); continue
            }
            if t.animals.count != want { ok = false; detail.append("\(key): \(t.animals.count) animals, want \(want)") }
            var inside = true
            for a in t.animals {
                let p = a.pos
                if !(p.x.isFinite && p.y.isFinite && p.z.isFinite) { ok = false; inside = false; continue }
                if simd_distance(room.contain(p, radius: a.radius), p) > 0.01 { inside = false; ok = false }
            }
            let drawn = sc.drawnCells(of: key)
            if drawn < 1 { ok = false }
            detail.append("\(key): \(t.animals.count) animals, in room = \(inside), \(drawn) cells")
        }
        expect(ok && cellsFinite, "model place species",
               "160x50, 3 of each, 300 steps: cells finite = \(cellsFinite); " + detail.joined(separator: ", "))
    }

    // MARK: shadows darken the place (resolve times the shadow map)

    do {
        var opts = SceneOptions()
        for type in Creatures.all {
            opts.species[type.species.key] = SpeciesOptions(on: true, count: 1, spread: 0)
        }
        let a = WildScene(place: layoutType, grid: Grid(cols: 160, rows: 50, cellAspect: 2), seed: 31, options: opts)
        let b = WildScene(place: layoutType, grid: Grid(cols: 160, rows: 50, cellAspect: 2), seed: 31, options: opts)
        b.shadowsOn = false
        for _ in 0..<30 {
            a.advance(1.0 / 60.0)
            b.advance(1.0 / 60.0)
        }
        a.render()
        b.render()
        var changed = 0, darker = 0, groundChanged = 0
        for i in 0..<(160 * 50) {
            guard a.glyphs[i] != 0, b.glyphs[i] != 0, a.glyphs[i] == b.glyphs[i] else { continue }
            if a.colors[i] != b.colors[i] {
                changed += 1
                let la = 0.3 * a.colors[i].x + 0.59 * a.colors[i].y + 0.11 * a.colors[i].z
                let lb = 0.3 * b.colors[i].x + 0.59 * b.colors[i].y + 0.11 * b.colors[i].z
                if la < lb { darker += 1 }
                if a.glyphs[i] == ch(".") || a.glyphs[i] == ch(":") { groundChanged += 1 }
            }
        }
        expect(groundChanged > 0 && darker == changed, "model place shadow",
               "one of each species, shadows on vs off: \(changed) cells changed, all \(darker) darker, \(groundChanged) on ground grain")
    }

    // MARK: cost of one frame under 4 ms at 230x75

    do {
        let sc = WildScene(place: layoutType, grid: grid, seed: 0x5EED_0001)
        for _ in 0..<360 { sc.advance(1.0 / 60.0) }
        for _ in 0..<8 { sc.render() }
        var times: [Double] = []
        times.reserveCapacity(80)
        for _ in 0..<80 {
            let t0 = placeCpuNanos()
            sc.render()
            let t1 = placeCpuNanos()
            times.append(Double(t1 - t0) / 1_000_000.0)
        }
        times.sort()
        let median = times[times.count / 2]
        let mean = times.reduce(0, +) / Double(times.count)
        let ok = median < 4.0
        expect(ok, "model place cost",
               String(format: "230x75, 6 s: render median %.3f ms, mean %.3f ms, max %.3f ms over 80 frames of CPU time (must be under 4 ms) = %@",
                      median, mean, times.last ?? 0, ok ? "true" : "false"))
    }
}
