import Foundation
import simd
import AsciiCore

// Hot loops identical: the optimised rasteriser (`CellBuffer`) and skinning (`ModelCreature`) must produce exactly
// the same cells as master b3c92b2, bit for bit.
//
// The expected 64-bit hashes below were computed on commit b3c92b2, before the hot-loop change, by running this
// same check on that commit with the expected constants set to 0 and copying the three printed values. The hash is
// FNV-1a 64-bit (offset basis 0xcbf29ce484222325, prime 0x100000001b3) over the little-endian bytes fed in
// `hlHashScene` and `hlHashDirect`.
//
// A scene sample starts a fresh scene from the seed, advances 60 fixed steps (1/60 s) per second of `t` and renders
// once. `hlHashScene` feeds, per cell in row order: the packed glyph, the packed colour (3 floats), ink weight and
// glow (3 floats), all as raw bit patterns. `CellBuffer` depth and object ids are not reachable from a `WildScene`
// (its buffer is internal), so `hlHashDirect` checks those on a synthetic `CellBuffer`: every cell's depth, mat,
// object id, lum, par, glyph and colour, and the `rim` result of every cell, after a fixed set of triangles,
// threads, dots, strokes and a clear.

private struct HLHash {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func byte(_ b: UInt8) {
        h ^= UInt64(b)
        h = h &* 0x0000_0100_0000_01b3
    }

    mutating func u16(_ v: UInt16) {
        byte(UInt8(truncatingIfNeeded: v))
        byte(UInt8(truncatingIfNeeded: v >> 8))
    }

    mutating func f32(_ v: Float) {
        let b = v.bitPattern
        byte(UInt8(truncatingIfNeeded: b))
        byte(UInt8(truncatingIfNeeded: b >> 8))
        byte(UInt8(truncatingIfNeeded: b >> 16))
        byte(UInt8(truncatingIfNeeded: b >> 24))
    }

    mutating func v3(_ v: V3) {
        f32(v.x)
        f32(v.y)
        f32(v.z)
    }
}

/// Every species off, or only `only` on (count 1): so a hash does not move when an animal's behaviour is changed on
/// purpose. The Jungle hash checks the place's raster alone; the test dog (a test fixture with the base
/// `ModelCreature` behaviour) checks the skinning loops.
private func hlOptions(only: String?) -> SceneOptions {
    var o = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        o.species[k] = k == only ? SpeciesOptions(on: true, count: 1, spread: 0) : SpeciesOptions(on: false)
    }
    return o
}

private func hlHashScene(placeKey: String, seed: UInt64, time: Double,
                         options: SceneOptions = SceneOptions()) -> (hash: UInt64, cells: Int, glyphs: Int)? {
    guard let place = Places.all.first(where: { $0.place.key == placeKey }) else { return nil }
    let scene = WildScene(place: place, grid: Grid(cols: 230, rows: 75, cellAspect: 2), seed: seed, options: options)
    let steps = Int((time * 60.0).rounded())
    for _ in 0..<steps { scene.advance(1.0 / 60.0) }
    scene.render()
    var hash = HLHash()
    var nonEmpty = 0
    for i in 0..<(scene.cols * scene.rows) {
        hash.byte(scene.glyphs[i])
        hash.v3(scene.colors[i])
        hash.f32(scene.ink[i])
        hash.v3(scene.glows[i])
        if scene.glyphs[i] != 0 { nonEmpty += 1 }
    }
    return (hash.h, scene.cols * scene.rows, nonEmpty)
}

private func hlHashDirect() -> UInt64 {
    let buf = CellBuffer(cols: 24, rows: 12)
    buf.clear()
    let a = Vtx(s: V3(1.3, 1.2, 4.0), lum: 0.8, p: V3(0.1, 0.2, 0.3))
    let b = Vtx(s: V3(21.7, 2.4, 5.5), lum: 0.4, p: V3(0.3, 0.1, 0.6))
    let c = Vtx(s: V3(9.2, 10.6, 3.0), lum: 0.9, p: V3(0.2, 0.5, 0.1))
    buf.tri(a, b, c, mat: Mat.creature, oid: 7)
    buf.tri(a, Vtx(s: V3(12.5, 6.5, 2.0), lum: 0.6, p: V3(0.2, 0.2, 0.2)), b, mat: Mat.ground, oid: 3)
    buf.thread(V3(2.0, 2.0, 2.5), V3(22.0, 9.0, 4.5), mat: Mat.creature, oid: 9, lumA: 0.2, lumB: 0.9, par: V3(0.1, 0.7, 0.0))
    buf.dot(V3(5.5, 5.5, 2.2), mat: Mat.creature, oid: 11, lum: 0.75, par: V3(0.4, 0.6, 2.0))
    buf.stroke(V3(0.4, 11.4, 3.0), V3(23.5, 0.4, 3.0), rgb(0.3, 0.5, 0.7))
    var hash = HLHash()
    for i in 0..<buf.count {
        hash.f32(buf.depth[i])
        hash.byte(buf.mat[i])
        hash.u16(buf.oid[i])
        hash.f32(buf.lum[i])
        hash.v3(buf.par[i])
        hash.byte(buf.glyph[i])
        hash.v3(buf.color[i])
    }
    for r in 0..<buf.rows {
        for c in 0..<buf.cols {
            let e = buf.rim(c, r)
            hash.byte(e.edge ? 1 : 0)
            hash.f32(e.gx)
            hash.f32(e.gy)
        }
    }
    // clear and hash the cleared buffer too
    buf.clear()
    for i in 0..<buf.count {
        hash.f32(buf.depth[i])
        hash.byte(buf.mat[i])
        hash.u16(buf.oid[i])
        hash.byte(buf.glyph[i])
        hash.v3(buf.color[i])
    }

    // edge cases: degenerate, off-grid, NaN and infinite inputs; a depth-only map; an undersides map
    let nan = Float.nan, inf = Float.infinity
    buf.tri(Vtx(s: V3(2.5, 2.5, 1), lum: 0.5, p: .zero), Vtx(s: V3(2.5, 2.5, 1), lum: 0.5, p: .zero),
            Vtx(s: V3(2.5, 2.5, 1), lum: 0.5, p: .zero), mat: Mat.rock, oid: 5) // zero area
    buf.tri(Vtx(s: V3(nan, 2, 1), lum: 0.5, p: .zero), Vtx(s: V3(3, 2, 1), lum: 0.5, p: .zero),
            Vtx(s: V3(4, 5, 1), lum: 0.5, p: .zero), mat: Mat.rock, oid: 5) // NaN vertex
    buf.tri(Vtx(s: V3(-40, -40, 1), lum: 0.5, p: .zero), Vtx(s: V3(-20, -30, 1), lum: 0.5, p: .zero),
            Vtx(s: V3(-30, -10, 1), lum: 0.5, p: .zero), mat: Mat.rock, oid: 5) // entirely off grid
    buf.tri(Vtx(s: V3(0, 0, 1), lum: 0.5, p: .zero), Vtx(s: V3(24, 0, 1), lum: 0.5, p: .zero),
            Vtx(s: V3(24, 12, 1), lum: 0.5, p: .zero), mat: Mat.sky, oid: 1) // fills the whole grid
    buf.thread(V3(inf, 0, 1), V3(2, 2, 1), mat: Mat.creature, oid: 2, lumA: 0.5, lumB: 0.5, par: .zero) // infinity
    buf.stroke(V3(0, 0, 1), V3(5000, 0, 1), rgb(0.1, 0.2, 0.3)) // span past the 4000 guard
    buf.dot(V3(nan, 3, 1), mat: Mat.creature, oid: 3, lum: 0.5, par: .zero) // NaN point
    buf.dot(V3(-1, -1, 1), mat: Mat.creature, oid: 3, lum: 0.5, par: .zero) // off grid
    buf.stroke(V3(0.5, 0.5, 1), V3(0.5, 0.5, 1), rgb(0.4, 0.4, 0.4)) // one point
    for i in 0..<buf.count {
        hash.f32(buf.depth[i])
        hash.byte(buf.mat[i])
        hash.u16(buf.oid[i])
        hash.f32(buf.lum[i])
        hash.v3(buf.par[i])
        hash.byte(buf.glyph[i])
        hash.v3(buf.color[i])
    }

    let dm = CellBuffer(depths: 16, rows: 8)
    dm.tri(a, b, c, mat: Mat.creature, oid: 4)
    dm.thread(V3(1, 1, 2), V3(15, 7, 3), mat: Mat.creature, oid: 4, lumA: 0.1, lumB: 0.9, par: .zero)
    dm.dot(V3(8.5, 4.5, 1.5), mat: Mat.creature, oid: 4, lum: 0.3, par: .zero)
    dm.stroke(V3(0.5, 7.5, 2.5), V3(15.5, 0.5, 2.5), rgb(0.2, 0.7, 0.1))
    dm.tri(Vtx(s: V3(nan, 1, 1), lum: 0.5, p: .zero), Vtx(s: V3(2, 1, 1), lum: 0.5, p: .zero),
           Vtx(s: V3(3, 3, 1), lum: 0.5, p: .zero), mat: Mat.rock, oid: 1)
    for i in 0..<dm.count { hash.f32(dm.depth[i]) }

    let um = CellBuffer(cols: 16, rows: 8)
    um.clear()
    um.undersides = true
    um.tri(a, b, c, mat: Mat.creature, oid: 4)
    um.thread(V3(1, 1, 2), V3(15, 7, 3), mat: Mat.creature, oid: 4, lumA: 0.1, lumB: 0.9, par: .zero)
    um.dot(V3(8.5, 4.5, 1.5), mat: Mat.creature, oid: 4, lum: 0.3, par: .zero)
    um.stroke(V3(0.5, 7.5, 2.5), V3(15.5, 0.5, 2.5), rgb(0.2, 0.7, 0.1))
    um.undersides = false
    um.clear()
    for i in 0..<um.count {
        hash.f32(um.depth[i])
        hash.byte(um.mat[i])
        hash.u16(um.oid[i])
        hash.byte(um.glyph[i])
        hash.v3(um.color[i])
    }

    // an empty grid: nothing to draw into, no crash
    let empty = CellBuffer(cols: 0, rows: 0)
    empty.clear()
    empty.tri(a, b, c, mat: Mat.creature, oid: 1)
    empty.thread(V3(0, 0, 1), V3(1, 1, 1), mat: Mat.creature, oid: 1, lumA: 0, lumB: 1, par: .zero)
    empty.dot(V3(0, 0, 1), mat: Mat.creature, oid: 1, lum: 0, par: .zero)
    empty.stroke(V3(0, 0, 1), V3(1, 1, 1), rgb(0.1, 0.1, 0.1))
    hash.u16(UInt16(empty.count))
    return hash.h
}

func runHotLoopChecks() {
    // The Jungle (place only) and skinned-dog values were taken on 2e2f5be, after the hot-loop change was proven
    // bit-identical to b3c92b2 (the jungle-with-animals and test-place hashes at the time, and the synthetic raster
    // check). They hold animals' behaviour out of the hash, so re-take them only when the place's art, its assets,
    // the test dog fixture or the scenery cache's tolerance changes the frames on purpose.
    // Re-sampled the place alone for the First Light bank, canopy and pool.
    // Re-sampled t = 5 of both dogs, where the dog looks at the eye, for the head turn of `Pose.turnHead`.
    let expectedJungle: [(Double, UInt64)] = [
        (0, 0x5211_54a4_b9b0_f9b9),
        (5, 0x162c_2c25_598f_84d3),
        (20, 0xde34_4a8b_c781_fab3),
        (60, 0x86df_f4fe_16d1_a532),
    ]
    let expectedDog: [(Double, UInt64)] = [
        (0, 0xd8a6_6930_16b5_ebfe),
        (5, 0x29fa_eaed_ae4d_e420),
        (20, 0xf0d7_ae2a_11dc_fbfe),
        (60, 0x8fc5_e897_d6d4_195a),
    ]
    let expectedTest: [(Double, UInt64)] = [
        (0, 0x7d9b_c860_d8e7_b3b6),
        (5, 0x187e_5733_a471_32d1),
        (20, 0x900c_96b9_a35c_3c2d),
        (60, 0x8fc5_e897_d6d4_195a),
    ]
    let expectedDirect: UInt64 = 0xb623_52e6_e935_5b76

    do {
        var allOK = true
        var parts: [String] = []
        for (t, want) in expectedJungle {
            guard let got = hlHashScene(placeKey: "jungle", seed: 12_345, time: t, options: hlOptions(only: nil)) else {
                allOK = false
                parts.append("t=\(Int(t)) no jungle place")
                continue
            }
            let ok = got.hash == want && got.glyphs > 0
            if !ok { allOK = false }
            parts.append("t=\(Int(t)) \(String(got.hash, radix: 16)) (\(got.glyphs) glyphs) \(ok ? "ok" : "want \(String(want, radix: 16))")")
        }
        expect(allOK, "hot loops identical jungle", "230x75 seed 12345, place only (no animals): " + parts.joined(separator: ", "))
    }

    do {
        var allOK = true
        var parts: [String] = []
        for (t, want) in expectedDog {
            guard let got = hlHashScene(placeKey: "test", seed: 12_345, time: t, options: hlOptions(only: "testdog")) else {
                allOK = false
                parts.append("t=\(Int(t)) no test place")
                continue
            }
            let ok = got.hash == want && got.glyphs > 0
            if !ok { allOK = false }
            parts.append("t=\(Int(t)) \(String(got.hash, radix: 16)) (\(got.glyphs) glyphs) \(ok ? "ok" : "want \(String(want, radix: 16))")")
        }
        expect(allOK, "hot loops identical skinned dog", "230x75 seed 12345, one test dog: " + parts.joined(separator: ", "))
    }

    do {
        var allOK = true
        var parts: [String] = []
        for (t, want) in expectedTest {
            guard let got = hlHashScene(placeKey: "test", seed: 12_345, time: t) else {
                allOK = false
                parts.append("t=\(Int(t)) no test place")
                continue
            }
            let ok = got.hash == want && got.glyphs > 0
            if !ok { allOK = false }
            parts.append("t=\(Int(t)) \(String(got.hash, radix: 16)) (\(got.glyphs) glyphs) \(ok ? "ok" : "want \(String(want, radix: 16))")")
        }
        expect(allOK, "hot loops identical test place", "230x75 seed 12345: " + parts.joined(separator: ", "))
    }

    do {
        let got = hlHashDirect()
        let ok = got == expectedDirect
        let wantText = String(expectedDirect, radix: 16)
        expect(ok, "hot loops identical raster",
               "synthetic CellBuffer 24x12 (tri, thread, dot, stroke, rim, clear), all arrays: \(String(got, radix: 16)), \(ok ? "ok" : "want \(wantText)")")
    }
}

/// A `weak` reference to the place, anywhere, moves its reference counts out of line for good. The renderer retains the
/// place at every cell, so each frame of the Jungle was 1 ms slower for one. Bit 63 of the word after the type of a
/// Swift object is set when that has happened.
func runCountsInLineCheck() {
    let label = "the place's counts are in line"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    let scene = WildScene(place: jungle, grid: Grid(cols: 336, rows: 130, cellAspect: 10 / 6 as Float), seed: 1,
                          options: SceneOptions())
    // long enough for the tiger to plan with what the room hides
    for _ in 0..<60 * 60 { scene.advance(1 / 60) }
    scene.render()
    func outOfLine(_ object: AnyObject) -> Bool {
        Unmanaged.passUnretained(object).toOpaque().load(fromByteOffset: 8, as: UInt64.self) >> 63 == 1
    }
    let before = outOfLine(scene.place)
    weak var watcher: AnyObject? = scene.place
    let after = outOfLine(scene.place)
    expect(!before && after && watcher != nil, label,
           "after 60 s in the Jungle: a weak reference to the place = \(before) (must be false); the check sees one that is made = \(after)")
}
