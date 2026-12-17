import Foundation
import simd
import AsciiCore

/// The checks of WaterMirror: projection of mirrored creature cells onto visible water, depth occlusion, and reset
/// across resizing, empty frames and invalid input. Synthetic buffers and cameras only.

private func wmCam(cols: Int, rows: Int, pos: V3, target: V3, focal: Float, aspect: Float = 2) -> Camera {
    var c = Camera()
    c.pos = pos
    c.fwd = norm(target - pos, V3(0, 0, -1))
    c.right = norm(simd_cross(c.fwd, V3(0, 1, 0)), V3(1, 0, 0))
    c.up = simd_cross(c.right, c.fwd)
    c.focal = focal
    c.aspect = aspect
    c.cx = Float(cols) / 2 + 0.5
    c.cy = Float(rows) / 2 + 0.5
    return c
}

/// The world point a cell centre shows at view depth `z`: `Camera.project` read backwards.
private func wmUnproject(_ cam: Camera, _ c: Int, _ r: Int, depth z: Float) -> V3 {
    let px = Float(c) + 0.5, py = Float(r) + 0.5
    let k = z / cam.focal
    return cam.pos + cam.fwd * z
        + cam.right * ((px - cam.cx) / cam.aspect * k)
        + cam.up * ((cam.cy - py) * k)
}

/// The view depth at which the ray through a cell centre meets the horizontal plane `y = height`, or nil when it
/// does not meet it in front of the eye.
private func wmPlaneDepth(_ cam: Camera, _ c: Int, _ r: Int, height: Float) -> Float? {
    let px = Float(c) + 0.5, py = Float(r) + 0.5
    let dir = cam.fwd + cam.right * ((px - cam.cx) / (cam.focal * cam.aspect))
        + cam.up * ((cam.cy - py) / cam.focal)
    guard dir.y < -1e-5 else { return nil }
    let z = (height - cam.pos.y) / dir.y
    return z.isFinite && z > 0.05 && z < 1e6 ? z : nil
}

/// Fills every cell whose ray meets the plane with a visible water cell at that depth.
@discardableResult
private func wmFillWater(_ buf: CellBuffer, _ cam: Camera, height: Float) -> Int {
    var n = 0
    for r in 0..<buf.rows {
        for c in 0..<buf.cols {
            let i = r * buf.cols + c
            if let z = wmPlaneDepth(cam, c, r, height: height) {
                buf.mat[i] = Mat.water
                buf.depth[i] = z
                buf.glyph[i] = ch("~")
                buf.color[i] = rgb(86, 130, 164)
                n += 1
            }
        }
    }
    return n
}

@discardableResult
private func wmPlaceCreature(_ buf: CellBuffer, _ c: Int, _ r: Int, depth z: Float) -> Int {
    let i = r * buf.cols + c
    buf.mat[i] = Mat.creature
    buf.depth[i] = z
    buf.glyph[i] = ch("#")
    buf.color[i] = V3(0.8, 0.4, 0.1)
    return i
}

/// Where the mirror of the cell centre at `(c, r)` depth `z` projects, using the spec's formula (unproject the
/// cell centre, reflect y about `height`, project). Nil when it is below the plane, behind the eye or off the grid.
private func wmExpected(_ cam: Camera, cols: Int, rows: Int, _ c: Int, _ r: Int, depth z: Float,
                        height: Float) -> (col: Int, row: Int, z: Float)? {
    let p = wmUnproject(cam, c, r, depth: z)
    guard p.y >= height else { return nil }
    let q = V3(p.x, 2 * height - p.y, p.z)
    let view = simd_dot(q - cam.pos, cam.fwd)
    guard view.isFinite, view > 0.05 else { return nil }
    let s = cam.project(q)
    guard s.x.isFinite, s.y.isFinite, s.z.isFinite else { return nil }
    guard s.x >= 0, s.y >= 0, s.x < Float(cols), s.y < Float(rows) else { return nil }
    return (Int(s.x), Int(s.y), s.z)
}

func runWaterMirrorChecks() {
    // MARK: projection: a level camera, hand-checkable straight down the view axis

    do {
        let cols = 100, rows = 300
        let cam = wmCam(cols: cols, rows: rows, pos: V3(0, 2, 10), target: V3(0, 2, 0), focal: 100)
        let buf = CellBuffer(cols: cols, rows: rows)
        let water = wmFillWater(buf, cam, height: 0)
        let src = wmPlaceCreature(buf, 50, 120, depth: 8)
        let glyphs0 = buf.glyph, colors0 = buf.color, depths0 = buf.depth, mats0 = buf.mat
        let mirror = WaterMirror()
        mirror.update(buf, cam: cam, height: 0)

        // cell (50, 120) at depth 8 is the world point (0, 4.4, 2); its mirror is (0, -4.4, 2), view depth 8;
        // at focal 100 with cy 150.5 that projects to y = 150.5 - (-6.4) * 12.5 = 230.5, row 230, column 50
        let p = wmUnproject(cam, 50, 120, depth: 8)
        let mirrorY = 2 * 0 - p.y
        let sy = cam.cy - (mirrorY - cam.pos.y) * cam.focal / 8
        let expRow = Int(sy.rounded(.down))
        let expCol = 50
        let dest = expRow * cols + expCol
        let handOK = abs(sy - 230.5) < 1e-4 && expRow == 230
        let projOK = mirror.source(at: dest) == src
            && mirror.source(at: (expRow + 1) * cols + expCol) == nil
            && mirror.source(at: expRow * cols + expCol - 1) == nil
            && mirror.source(at: expRow * cols + expCol + 1) == nil
            && mirror.source(at: (expRow - 1) * cols + expCol) == nil

        var hits = 0
        for i in 0..<(cols * rows) where mirror.source(at: i) != nil { hits += 1 }
        let oneHitOK = hits == 1

        // an off-axis source and a different depth, expected from the projection formula
        let buf2 = CellBuffer(cols: cols, rows: rows)
        _ = wmFillWater(buf2, cam, height: 0)
        let src2 = wmPlaceCreature(buf2, 62, 128, depth: 9)
        mirror.update(buf2, cam: cam, height: 0)
        let ex2 = wmExpected(cam, cols: cols, rows: rows, 62, 128, depth: 9, height: 0)
        let offOK: Bool
        if let e = ex2 {
            let d2 = e.row * cols + e.col
            offOK = mirror.source(at: d2) == src2 && e.col == 62
        } else {
            offOK = false
        }

        // the plane height moves the mirrored image: height 0.5 puts the same source at y = 218.5
        let bufH = CellBuffer(cols: cols, rows: rows)
        _ = wmFillWater(bufH, cam, height: 0.5)
        let srcH = wmPlaceCreature(bufH, 50, 120, depth: 8)
        mirror.update(bufH, cam: cam, height: 0.5)
        let pY = p.y
        let syH = cam.cy - (2 * 0.5 - pY - cam.pos.y) * cam.focal / 8
        let rowH = Int(syH.rounded(.down))
        let highOnlyOK = mirror.source(at: rowH * cols + 50) == srcH
            && mirror.source(at: 230 * cols + 50) == nil
        let highOK = abs(syH - 218.0) < 1e-4 && highOnlyOK

        // glyphs and colours are untouched
        let unchanged = buf.glyph == glyphs0 && buf.color == colors0 && buf.depth == depths0 && buf.mat == mats0

        // a pitched camera: the expected cell comes from the formula, found by searching a valid source
        let tcols = 120, trows = 120
        let tcam = wmCam(cols: tcols, rows: trows, pos: V3(1.2, 2.2, 9), target: V3(-0.4, 0.1, 0), focal: 85)
        let tbuf = CellBuffer(cols: tcols, rows: trows)
        let tWater = wmFillWater(tbuf, tcam, height: 0)
        var tiltedOK = false
        var tiltedDetail = "no candidate"
        search: for r in 0..<trows {
            for c in 0..<tcols {
                guard let e = wmExpected(tcam, cols: tcols, rows: trows, c, r, depth: 6, height: 0) else { continue }
                let dj = e.row * tcols + e.col
                let si = r * tcols + c
                guard dj != si, tbuf.mat[dj] == Mat.water, tbuf.depth[dj] <= e.z else { continue }
                let placed = wmPlaceCreature(tbuf, c, r, depth: 6)
                mirror.update(tbuf, cam: tcam, height: 0)
                let got = mirror.source(at: dj)
                var total = 0
                for i in 0..<(tcols * trows) where mirror.source(at: i) != nil { total += 1 }
                tiltedOK = got == placed && total == 1
                tiltedDetail = "source (\(c),\(r)) -> dest (\(e.col),\(e.row)) z \(String(format: "%.3f", e.z)), water depth \(String(format: "%.3f", tbuf.depth[dj])), got \(got.map { String($0) } ?? "nil"), \(total) hit(s)"
                break search
            }
        }

        expect(water > 0 && handOK && projOK && oneHitOK && offOK && highOK && highOnlyOK && unchanged && tiltedOK,
               "water mirror projection",
               "100x300 level cam, \(water) water cells: source (50,120) depth 8 -> expected row \(expRow) (sy \(String(format: "%.1f", sy))), dest (\(expCol),\(expRow)) source \(mirror.source(at: dest) == src ? src : -1) = \(projOK), neighbours clear = \(projOK), hits \(hits) must be 1 = \(oneHitOK); off-axis (62,128) depth 9 -> col \(ex2?.col ?? -1), row \(ex2?.row ?? -1) = \(offOK); plane height 0.5 -> row \(rowH) (sy \(String(format: "%.1f", syH))), old row 230 clear = \(highOnlyOK); pitched cam 120x120: \(tiltedDetail) = \(tiltedOK); glyphs/colours/depths/mats unchanged = \(unchanged)")
    }

    // MARK: occlusion: nearest mirrored view depth wins; water in front of the mirror; sources below the plane

    do {
        let cols = 100, rows = 300
        let cam = wmCam(cols: cols, rows: rows, pos: V3(0, 2, 10), target: V3(0, 2, 0), focal: 100)
        let mirror = WaterMirror()
        let dest = 230 * cols + 50

        func buffer(_ sources: [(Int, Int, Float)], height: Float = 0) -> CellBuffer {
            let b = CellBuffer(cols: cols, rows: rows)
            _ = wmFillWater(b, cam, height: height)
            for s in sources { wmPlaceCreature(b, s.0, s.1, depth: s.2) }
            return b
        }
        // A (50,120,z8), B (50,123,z7.5) and C (50,110,z10) all mirror into cell (50,230)
        let bufA = buffer([(50, 120, 8)]), srcA = 120 * cols + 50
        let bufB = buffer([(50, 123, 7.5)]), srcB = 123 * cols + 50
        let bufC = buffer([(50, 110, 10)]), srcC = 110 * cols + 50
        let expA = wmExpected(cam, cols: cols, rows: rows, 50, 120, depth: 8, height: 0)
        let expB = wmExpected(cam, cols: cols, rows: rows, 50, 123, depth: 7.5, height: 0)
        let expC = wmExpected(cam, cols: cols, rows: rows, 50, 110, depth: 10, height: 0)
        let allSame = expA?.col == 50 && expA?.row == 230 && expB?.col == 50 && expB?.row == 230
            && expC?.col == 50 && expC?.row == 230

        mirror.update(bufA, cam: cam, height: 0)
        let aloneA = mirror.source(at: dest) == srcA
        mirror.update(bufB, cam: cam, height: 0)
        let aloneB = mirror.source(at: dest) == srcB
        mirror.update(bufC, cam: cam, height: 0)
        let aloneC = mirror.source(at: dest) == srcC

        let bufAB = buffer([(50, 120, 8), (50, 123, 7.5)])
        mirror.update(bufAB, cam: cam, height: 0)
        let nearestB = mirror.source(at: dest) == srcB
        let bufAC = buffer([(50, 120, 8), (50, 110, 10)])
        mirror.update(bufAC, cam: cam, height: 0)
        let nearestA = mirror.source(at: dest) == srcA

        // water must be no farther than the mirrored point for the point to fall behind it
        let bGate = buffer([(50, 120, 8)])
        let wd = bGate.depth[dest]
        bGate.depth[dest] = 8 // equal to the mirrored view depth: still behind the water
        mirror.update(bGate, cam: cam, height: 0)
        let equalOK = mirror.source(at: dest) == srcA
        bGate.depth[dest] = 8.01 // water farther than the mirrored point: rejected
        mirror.update(bGate, cam: cam, height: 0)
        let behindOK = mirror.source(at: dest) == nil
        bGate.depth[dest] = 7.99 // water in front: kept
        mirror.update(bGate, cam: cam, height: 0)
        let frontOK = mirror.source(at: dest) == srcA

        // a destination that is not a visible water cell gets nothing
        let bGround = buffer([(50, 120, 8)])
        bGround.mat[dest] = Mat.ground
        mirror.update(bGround, cam: cam, height: 0)
        let groundOK = mirror.source(at: dest) == nil
        let bEmpty = buffer([(50, 120, 8)])
        bEmpty.mat[dest] = Mat.empty
        mirror.update(bEmpty, cam: cam, height: 0)
        let emptyOK = mirror.source(at: dest) == nil
        let bCreature = buffer([(50, 120, 8)])
        bCreature.mat[dest] = Mat.creature
        bCreature.depth[dest] = 5
        mirror.update(bCreature, cam: cam, height: 0)
        let creatureDestOK = mirror.source(at: dest) == nil

        // sources below the plane are skipped: row 176 at depth 8 is world y = -0.08; row 174 is y = 0.08
        let below = buffer([(50, 176, 8)])
        mirror.update(below, cam: cam, height: 0)
        var belowHits = 0
        for i in 0..<(cols * rows) where mirror.source(at: i) != nil { belowHits += 1 }
        let belowOK = belowHits == 0
        let above = buffer([(50, 174, 8)])
        let srcAbove = 174 * cols + 50
        let expAbove = wmExpected(cam, cols: cols, rows: rows, 50, 174, depth: 8, height: 0)
        mirror.update(above, cam: cam, height: 0)
        let aboveOK: Bool
        if let e = expAbove {
            aboveOK = mirror.source(at: e.row * cols + e.col) == srcAbove && e.row == 176
        } else {
            aboveOK = false
        }
        // exactly on the plane (row 175, world y = 0): mirrors onto itself, which is a creature cell, never water
        let onPlane = buffer([(50, 175, 8)])
        mirror.update(onPlane, cam: cam, height: 0)
        var onHits = 0
        for i in 0..<(cols * rows) where mirror.source(at: i) != nil { onHits += 1 }
        let onPlaneOK = onHits == 0

        expect(allSame && aloneA && aloneB && aloneC && nearestB && nearestA && equalOK && behindOK && frontOK
                && groundOK && emptyOK && creatureDestOK && belowOK && aboveOK && onPlaneOK,
               "water mirror occlusion",
               "same dest (50,230) for A z8, B z7.5, C z10 = \(allSame); alone A/B/C = \(aloneA)/\(aloneB)/\(aloneC); A+B -> B nearest = \(nearestB), A+C -> A nearest = \(nearestA); water depth at dest (plane \(String(format: "%.2f", wd))): == mirror depth accepted = \(equalOK), > mirror depth rejected = \(behindOK), < mirror depth accepted = \(frontOK); dest mat ground/empty/creature rejected = \(groundOK)/\(emptyOK)/\(creatureDestOK); source below plane (row 176, y -0.08) gives \(belowHits) hits = \(belowOK); source above plane (row 174, y 0.08) -> row \(expAbove?.row ?? -1) = \(aboveOK); source on plane (row 175, y 0) gives \(onHits) hits = \(onPlaneOK)")
    }

    // MARK: reset: resizing, empty frames, malformed buffers, invalid heights and cameras, invalid depths

    do {
        let cols = 100, rows = 300
        let cam = wmCam(cols: cols, rows: rows, pos: V3(0, 2, 10), target: V3(0, 2, 0), focal: 100)
        let mirror = WaterMirror()
        let buf = CellBuffer(cols: cols, rows: rows)
        _ = wmFillWater(buf, cam, height: 0)
        let src = wmPlaceCreature(buf, 50, 120, depth: 8)
        let dest = 230 * cols + 50

        mirror.update(buf, cam: cam, height: 0)
        let firstOK = mirror.source(at: dest) == src

        // same-size frame with no creature: the old destination is cleared
        let gone = CellBuffer(cols: cols, rows: rows)
        _ = wmFillWater(gone, cam, height: 0)
        mirror.update(gone, cam: cam, height: 0)
        let clearedOK = mirror.source(at: dest) == nil

        // repeated updates give the same answer (scratch reused cleanly)
        mirror.update(buf, cam: cam, height: 0)
        let againOK = mirror.source(at: dest) == src
        mirror.update(buf, cam: cam, height: 0)
        let repeatOK = againOK && mirror.source(at: dest) == src

        // resize down: old index out of range and in-range cells both nil
        let smallCam = wmCam(cols: 40, rows: 30, pos: V3(0, 2, 10), target: V3(0, 2, 0), focal: 100)
        let small = CellBuffer(cols: 40, rows: 30)
        _ = wmFillWater(small, smallCam, height: 0)
        mirror.update(small, cam: smallCam, height: 0)
        let resizeOK = mirror.source(at: dest) == nil && mirror.source(at: 0) == nil
            && mirror.source(at: 40 * 30 - 1) == nil
        // resizing back to the big frame works again
        mirror.update(buf, cam: cam, height: 0)
        let backOK = mirror.source(at: dest) == src

        // empty buffers reset whatever was stored; out-of-range queries are nil
        let zero = CellBuffer(cols: 0, rows: 0)
        mirror.update(zero, cam: cam, height: 0)
        let zeroOK = mirror.source(at: dest) == nil && mirror.source(at: 0) == nil
        mirror.update(buf, cam: cam, height: 0)
        let zeroCols = CellBuffer(cols: 0, rows: 5)
        mirror.update(zeroCols, cam: cam, height: 0)
        let zeroColsOK = mirror.source(at: dest) == nil
        mirror.update(buf, cam: cam, height: 0)
        let depthOnly = CellBuffer(depths: 12, rows: 12)
        let tinyCam = wmCam(cols: 12, rows: 12, pos: V3(0, 2, 10), target: V3(0, 2, 0), focal: 100)
        mirror.update(depthOnly, cam: tinyCam, height: 0)
        let malformedOK = mirror.source(at: dest) == nil
        mirror.update(buf, cam: cam, height: 0)
        let boundsOK = mirror.source(at: -1) == nil && mirror.source(at: cols * rows) == nil
            && mirror.source(at: Int.max) == nil && mirror.source(at: Int.min) == nil

        func invalidClears(_ h: Float, _ c: Camera) -> Bool {
            mirror.update(buf, cam: cam, height: 0)
            guard mirror.source(at: dest) == src else { return false }
            mirror.update(buf, cam: c, height: h)
            return mirror.source(at: dest) == nil
        }
        var badFocalZero = cam; badFocalZero.focal = 0
        var badFocalNeg = cam; badFocalNeg.focal = -50
        var badFocalNaN = cam; badFocalNaN.focal = .nan
        var badAspect = cam; badAspect.aspect = 0
        var badAspectNaN = cam; badAspectNaN.aspect = .nan
        var badPos = cam; badPos.pos = V3(.nan, 2, 10)
        var badFwd = cam; badFwd.fwd = V3(.nan, 0, -1)
        var badRightZero = cam; badRightZero.right = .zero
        var badCx = cam; badCx.cx = .infinity
        var badCy = cam; badCy.cy = .nan
        var badUp = cam; badUp.up = V3(0, .nan, 0)
        let badHeightOK = invalidClears(.nan, cam) && invalidClears(.infinity, cam) && invalidClears(-.infinity, cam)
        let badCameraOK = invalidClears(0, badFocalZero) && invalidClears(0, badFocalNeg)
            && invalidClears(0, badFocalNaN) && invalidClears(0, badAspect) && invalidClears(0, badAspectNaN)
            && invalidClears(0, badPos) && invalidClears(0, badFwd) && invalidClears(0, badRightZero)
            && invalidClears(0, badCx) && invalidClears(0, badCy) && invalidClears(0, badUp)

        // invalid source depths never produce a reflection and never crash
        var badDepthHits = 0
        var recovered = true
        for bad in [Float.nan, .infinity, -.infinity, -1, 0] {
            let b = CellBuffer(cols: cols, rows: rows)
            _ = wmFillWater(b, cam, height: 0)
            wmPlaceCreature(b, 50, 120, depth: bad)
            mirror.update(b, cam: cam, height: 0)
            var hits = 0
            for i in 0..<(cols * rows) where mirror.source(at: i) != nil { hits += 1 }
            badDepthHits += hits
            mirror.update(buf, cam: cam, height: 0)
            if mirror.source(at: dest) != src { recovered = false }
        }
        let badDepthOK = badDepthHits == 0 && recovered

        expect(firstOK && clearedOK && repeatOK && resizeOK && backOK && zeroOK && zeroColsOK && malformedOK
                && boundsOK && badHeightOK && badCameraOK && badDepthOK,
               "water mirror reset",
               "first source = \(firstOK), empty creature frame cleared = \(clearedOK), repeated updates = \(repeatOK); resize 100x300 -> 40x30 clears old and in-range cells = \(resizeOK), back to 100x300 = \(backOK); empty buffer 0x0 = \(zeroOK), 0 cols = \(zeroColsOK), depth-only buffer = \(malformedOK); out-of-range queries nil = \(boundsOK); NaN/±inf height clears = \(badHeightOK); bad focal/aspect/pos/fwd/right/cx/cy/up all clear = \(badCameraOK); NaN/±inf/negative/zero source depths give \(badDepthHits) hits and the next valid frame recovers = \(recovered) = \(badDepthOK)")
    }
}
