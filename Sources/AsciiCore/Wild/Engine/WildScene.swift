// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// Which view of the last frame a tool asks for.
public enum DebugView {
    /// the finished characters and colours
    case final
    /// every non-empty cell as `#`, coloured by a fixed hue per object id (owner and part) times its light
    case mesh
    /// a grey ramp with depth: near is bright, far is dark
    case depth
}

/// Whoever is on the ground, in the trees and in the air, the place they are in, and the pass that turns it all into
/// characters.
public final class WildScene {
    public let kind: SceneKind
    public private(set) var seed: UInt64
    private let hostSeed: UInt64
    private let placeType: Habitat.Type
    public private(set) var grid: Grid
    public private(set) var cols: Int
    public private(set) var rows: Int
    var buf: CellBuffer
    public private(set) var place: Habitat
    public var cam: Camera { place.cam }
    public private(set) var time: Float = 0
    public private(set) var stepCount: Int = 0
    /// the hour and day outside, passed to the place each frame
    public var clock = Clock() { didSet { place.setClock(clock) } }
    public var drift: Float = 0 { didSet { place.flight.chars = max(drift, 0) } }
    public private(set) var charCount = 0
    /// per cell: the ASCII code of its character, 0 where there is none
    public private(set) var glyphs: [UInt8]
    /// per cell: its colour, 0...1
    public private(set) var colors: [V3]
    /// per cell: how much ink its glyph has, for the glow
    public private(set) var ink: [Float]
    public private(set) var options: SceneOptions
    /// the species in the scene, in the order of Creatures.all
    public private(set) var troupes: [Troupe] = []
    /// where the animals may be
    public var room: Room { place.room }

    private var acc: Float = 0
    /// who of the troupes is out now
    private var guests: [Creature] = []
    private var guestTags: [(key: String, id: Int, heft: Float, onGround: Bool, k: Int)] = []
    private var trunks: [(facing: V3, radius: Float, reach: Float, heft: Float, walks: Bool, leash: Room.Leash)] = []
    private var spots: [V3] = []
    /// who draws with each object id: an index into `owners`, -1 for nobody
    private var ownerAt: [Int32] = []
    private var owners: [Creature] = []
    private var idsOf: [Pen.Ids] = []
    private var ownerSpecies: [String] = []
    private var kept: [Kept] = []
    /// where in `owners` each troupe's animals begin
    private var ownerFrom: [Int] = []
    private let cues = CueLog()
    private var lit: [V3]
    private var cellsBySpecies: [String: Int] = [:]

    /// `scattered` animals begin anywhere the place allows; the first of each kind starts at the place's start landmark.
    public init(place type: Habitat.Type, grid: Grid, seed: UInt64, options: SceneOptions = SceneOptions()) {
        let effSeed = options.seed ?? seed
        let g = grid
        let p = type.init(grid: g, seed: effSeed)
        self.placeType = type
        self.hostSeed = seed
        self.seed = effSeed
        self.grid = g
        self.cols = g.cols
        self.rows = g.rows
        self.place = p
        self.kind = p.kind
        self.options = options
        self.buf = CellBuffer(cols: g.cols, rows: g.rows)
        let n = g.cols * g.rows
        self.glyphs = [UInt8](repeating: 0, count: n)
        self.colors = [V3](repeating: .zero, count: n)
        self.ink = [Float](repeating: 0, count: n)
        self.lit = [V3](repeating: .zero, count: n)
        let d = WildScene.normalizeDrift(options.drift)
        self.drift = d
        var fl = Flight(seed: effSeed)
        fl.chars = d
        p.flight = fl
        p.setClock(clock)
        updateTroupes(options, initial: true)
    }

    /// OLED drift as the options mean it: 0 off, or 0.5...10.
    public static func normalizeDrift(_ d: Float) -> Float {
        guard d.isFinite, d > 0 else { return 0 }
        return clampf(d, SceneOptions.drifts.lowerBound, SceneOptions.drifts.upperBound)
    }

    /// The troupe of a species, by its key.
    public func troupe(_ key: String) -> Troupe? { troupes.first { $0.species.key == key } }

    // MARK: options

    /// Applies the options of the scene: a changed seed starts it over; a troupe is made again only where its count
    /// or whether it is on has changed; size and knobs change live; drift sets how far the eye flies.
    public func apply(_ options: SceneOptions) {
        let effSeed = options.seed ?? hostSeed
        let newDrift = WildScene.normalizeDrift(options.drift)
        if effSeed != seed {
            seed = effSeed
            let p = placeType.init(grid: grid, seed: effSeed)
            p.setClock(clock)
            var fl = Flight(seed: effSeed)
            fl.chars = newDrift
            p.flight = fl
            place = p
            self.options = options
            drift = newDrift
            time = 0
            stepCount = 0
            acc = 0
            charCount = 0
            for i in 0..<glyphs.count {
                glyphs[i] = 0
                colors[i] = .zero
                ink[i] = 0
            }
            troupes = []
            guests.removeAll(keepingCapacity: true)
            guestTags.removeAll(keepingCapacity: true)
            rebuildOwners()
            updateTroupes(options, initial: true)
            return
        }
        self.options = options
        drift = newDrift
        place.flight.chars = max(newDrift, 0)
        updateTroupes(options, initial: false)
    }

    private func updateTroupes(_ options: SceneOptions, initial: Bool) {
        var result: [Troupe] = []
        for (idx, type) in Creatures.all.enumerated() {
            let s = type.species
            let sp = options.species[s.key] ?? SpeciesOptions()
            let r = Troupe.resolve(s, sp, in: kind)
            if !r.on { continue }
            if let existing = troupes.first(where: { $0.species.key == s.key }), existing.count == r.count {
                existing.apply(options: sp, in: kind)
                result.append(existing)
            } else {
                let t = Troupe(type, seed: seed, slot: idx, kind: kind, options: sp) { [unowned self] in self.makeWorld() }
                if !initial { t.wake() }
                result.append(t)
            }
        }
        troupes = result
        rebuildOwners()
    }

    private func rebuildOwners() {
        var table = [Int32](repeating: -1, count: 0)
        var who: [Creature] = []
        var ids: [Pen.Ids] = []
        var keep: [Kept] = []
        var from: [Int] = []
        var keys: [String] = []
        for t in troupes {
            from.append(who.count)
            for (i, a) in t.animals.enumerated() {
                let run = t.oids[i]
                if table.count < run.upperBound {
                    table += [Int32](repeating: -1, count: run.upperBound - table.count)
                }
                for k in run { table[k] = Int32(who.count) }
                who.append(a)
                ids.append(Pen.Ids(run))
                keep.append(Kept(a, room: room))
                keys.append(t.species.key)
            }
        }
        ownerAt = table
        owners = who
        idsOf = ids
        kept = keep
        ownerFrom = from
        ownerSpecies = keys
    }

    /// Keeps the animals while the grid changes: the place is made again for the new grid.
    public func resize(_ grid: Grid) {
        let g = grid
        guard g.cols != cols || g.rows != rows || g.cellAspect != self.grid.cellAspect || g.density != self.grid.density else { return }
        let oldFlight = place.flight
        let p = placeType.init(grid: g, seed: seed)
        p.setClock(clock)
        var fl = oldFlight
        fl.chars = max(drift, 0)
        p.flight = fl
        place = p
        self.grid = g
        cols = g.cols
        rows = g.rows
        buf = CellBuffer(cols: cols, rows: rows)
        let n = cols * rows
        glyphs = [UInt8](repeating: 0, count: n)
        colors = [V3](repeating: .zero, count: n)
        ink = [Float](repeating: 0, count: n)
        lit = [V3](repeating: .zero, count: n)
        charCount = 0
        cellsBySpecies.removeAll(keepingCapacity: true)
    }

    // MARK: simulation

    /// Steps the scene in fixed steps of 1/60 s, as many as `dt` covers, at most a tenth of a second at a time.
    public func advance(_ dt: Float) {
        let d = dt.isFinite ? clampf(dt, 0, 0.1) : 0
        acc += d
        let h: Float = 1 / 60
        // a hair of tolerance, so that a tenth of a second is its six steps and not five
        while acc + 1e-5 >= h {
            acc -= h
            simTick(h)
        }
        if acc < 0 { acc = 0 }
    }

    private func simTick(_ h: Float) {
        time += h
        stepCount += 1
        cast()
        for t in troupes { step(t, h) }
        if !guests.isEmpty { keepGuestsApart() }
        cues.hear { _, _, _ in }
        place.step(dt: h, t: time)
    }

    /// Who is out now, for this tick or this frame.
    private func cast() {
        guests.removeAll(keepingCapacity: true)
        guestTags.removeAll(keepingCapacity: true)
        for (n, t) in troupes.enumerated() where n < ownerFrom.count {
            let base = ownerFrom[n]
            for (i, a) in t.active.enumerated() {
                guests.append(a)
                guestTags.append((key: t.species.key, id: t.firstId + i, heft: t.species.heft,
                                  onGround: t.species.realms.contains(.ground), k: base + i))
            }
        }
    }

    /// What every animal is told on a step: every active animal, each where it is now.
    private func makeWorld() -> World {
        var bodies: [Body] = []
        bodies.reserveCapacity(guests.count)
        for (g, tag) in zip(guests, guestTags) {
            let k = kept[tag.k]
            bodies.append(Body(species: tag.key, id: tag.id, pos: k.pos, vel: k.vel, facing: Kept.unit(g.facing),
                               size: Kept.measure(g.size), radius: Kept.measure(g.radius), reach: Kept.measure(g.reach),
                               heft: tag.heft, onGround: tag.onGround, alarm: clamp01(g.alarm), mood: g.mood))
        }
        return World(time: time, clock: clock, scene: kind, room: room, bodies: bodies, light: place.light, cues: cues)
    }

    /// A species' turn, told afresh where everyone is now.
    private func step(_ t: Troupe, _ h: Float) {
        let active = t.active
        guard !active.isEmpty else { return }
        let world = makeWorld()
        for a in active { a.step(dt: h, world: world) }
        for tag in guestTags { kept[tag.k].check() }
    }

    /// No animal can be where another is. Each is a rod from its front to its back with some thickness, of two that
    /// walk a ring on the ground; where two go into each other both are pushed out along the line between them, the
    /// lighter the further, and what one does not move, because it will not or the room holds it, the other does. Pairs
    /// in a fixed order, a few times over while anyone is still pushed.
    private func keepGuestsApart() {
        trunks.removeAll(keepingCapacity: true)
        spots.removeAll(keepingCapacity: true)
        for (g, tag) in zip(guests, guestTags) {
            let radius = Kept.measure(g.radius), at = kept[tag.k].pos
            let facing = Kept.unit(g.facing), reach = Kept.measure(g.reach)
            let leash = tag.onGround ? Room.Leash(floor: 0, ceiling: 0, side: 0, back: 0, front: 0)
                : room.leash(at, radius: radius, drop: reach * abs(facing.y))
            trunks.append((facing: facing, radius: radius, reach: reach, heft: tag.heft, walks: tag.onGround, leash: leash))
            spots.append(at)
        }
        for i in guests.indices { putBack(i) }
        for _ in 0..<12 {
            var pushed = false
            for i in guests.indices {
                for j in (i + 1)..<guests.count where part(i, j, leashed: true) { pushed = true }
            }
            if !pushed { break }
        }
        for tag in guestTags { kept[tag.k].check() }
    }

    /// `leashed` false: within what nothing may pass only.
    private func putBack(_ i: Int, leashed: Bool = true) {
        let at = spots[i], t = trunks[i]
        func hold(_ p: V3) -> V3 {
            t.walks ? room.fit(p, radius: t.radius) : room.contain(leashed ? room.keep(p, t.leash) : p, radius: 0)
        }
        let to = hold(at)
        guard to != at else { return }
        guests[i].shove(to - at)
        spots[i] = kept[guestTags[i].k].pos
    }

    /// Pushes two apart if they are more than a hair in one another; true if they were.
    private func part(_ i: Int, _ j: Int, leashed: Bool) -> Bool {
        let pa = spots[i], pb = spots[j], a = trunks[i], b = trunks[j]
        let walkers = a.walks && b.walks
        var apart = pb - pa
        if walkers { apart.y = 0 }
        let room = a.radius + b.radius
        let far = room + a.reach + b.reach
        guard simd_length_squared(apart) < far * far else { return false }
        let (ca, cb) = closest(pa + a.facing * a.reach, pa - a.facing * a.reach, pb + b.facing * b.reach, pb - b.facing * b.reach)
        var d = cb - ca
        if walkers { d.y = 0 }
        let dist = simd_length(d)
        guard dist < room - WildScene.skin else { return false }
        let away = dist > 1e-4 ? d / dist : (walkers ? V3(1, 0, 0) : V3(0, 1, 0))
        // pushed to the skin, not past it: a resting touch is held still, not shaken
        let all = away * (room - WildScene.skin - dist)
        let both = a.heft + b.heft
        let share = both > 0 ? b.heft / both : 0.5
        let left = shove(i, all * -share, leashed: leashed)
        let back = shove(j, all * (1 - share) - left, leashed: leashed)
        if simd_length_squared(back) > 1e-12 { _ = shove(i, -back, leashed: leashed) }
        return true
    }

    /// how far two may be in one another and stay as they are
    private static let skin: Float = 0.002

    /// Moves one by this much as far as it lets itself be moved and the room lets it go; what it did not move.
    private func shove(_ i: Int, _ by: V3, leashed: Bool) -> V3 {
        let was = spots[i]
        guests[i].shove(by)
        spots[i] = kept[guestTags[i].k].pos
        putBack(i, leashed: leashed)
        return by - (spots[i] - was)
    }

    // MARK: drawing

    /// Draws the place and every active animal, resolves each cell and packs the frame.
    public func render() {
        cast()
        place.setClock(clock)
        place.look(time)
        let seen = guests.isEmpty ? nil : makeWorld()
        buf.clear()
        place.draw(buf, t: time, cast: { into, cam in
            guard let world = seen else { return }
            for (g, tag) in zip(guests, guestTags) {
                g.draw(Pen(into, cam, ids: idsOf[tag.k]), world: world)
            }
        })
        resolve()
        for i in lit.indices { lit[i] = .zero }
        place.finish(buf, backdrop: &lit, t: time)
        pack()
    }

    private func resolve() {
        var last = (oid: -1, owner: Creature?.none, ids: Pen.Ids(0..<1), key: "")
        var patch = Patch.Cursor(buf)
        cellsBySpecies.removeAll(keepingCapacity: true)
        for r in 0..<rows {
            for c in 0..<cols {
                let i = r * cols + c
                switch buf.mat[i] {
                case Mat.direct:
                    // a colour that is not a number would spread over its row and column in the glow
                    let col = buf.color[i]
                    guard col.x.isFinite && col.y.isFinite && col.z.isFinite else {
                        buf.glyph[i] = 0
                        buf.color[i] = .zero
                        continue
                    }

                case Mat.empty:
                    _ = place.resolve(buf, c, r, t: time)

                case Mat.creature:
                    saneLight(i)
                    if animalCell(i, c, r, &last, &patch) {
                        cellsBySpecies[last.key, default: 0] += 1
                    }

                default:
                    saneLight(i)
                    _ = place.resolve(buf, c, r, t: time)
                }
            }
        }
    }

    /// The character of a cell of an animal, as its owner says; false where nobody owns it or it says nothing.
    @inline(never) private func animalCell(_ i: Int, _ c: Int, _ r: Int,
                                           _ last: inout (oid: Int, owner: Creature?, ids: Pen.Ids, key: String),
                                           _ patch: inout Patch.Cursor) -> Bool {
        let k = Int(buf.oid[i])
        if k != last.oid {
            last.oid = k
            last.owner = nil
            last.key = ""
            if k < ownerAt.count && ownerAt[k] >= 0 {
                let owner = Int(ownerAt[k])
                last.owner = owners[owner]
                last.ids = idsOf[owner]
                last.key = ownerSpecies[owner]
            }
        }
        guard let who = last.owner else { return false }
        let (g, col) = patch.cell(who, c, r, i, ids: last.ids)
        // a colour that is not a number would spread through the glow of the whole frame
        guard g != 0 && col.x.isFinite && col.y.isFinite && col.z.isFinite else { return false }
        buf.glyph[i] = g
        buf.color[i] = col
        return true
    }

    /// A light that is not a number, below nothing or out of all measure is none: a ramp would stop at it.
    @inline(__always) private func saneLight(_ i: Int) {
        if !(buf.lum[i] >= 0 && buf.lum[i] < 1e6) { buf.lum[i] = 0 }
    }

    /// The ink weight of a glyph for the glow: 0 for space, 0.3 for `.,'` and 0.6 for the light punctuation, else 1.
    public static func inkWeight(_ g: UInt8) -> Float {
        switch g {
        case 0, 32: return 0
        case 46, 44, 39, 96: return 0.3            // . , ' `
        case 45, 95, 58, 59, 47, 92, 124, 40, 41, 43, 61, 42: return 0.6
        default: return 1
        }
    }

    private func pack() {
        let n = cols * rows
        var filled = 0
        for i in 0..<n {
            let g = buf.glyph[i]
            if g > 32 && g < 127 {
                glyphs[i] = g
                let c = buf.color[i]
                colors[i] = V3(clamp01(c.x), clamp01(c.y), clamp01(c.z))
                ink[i] = WildScene.inkWeight(g)
                filled += 1
            } else {
                glyphs[i] = 0
                colors[i] = .zero
                ink[i] = 0
            }
        }
        charCount = filled
    }

    // MARK: diagnostics for the tools and the checks

    /// How many cells hold a character, and how many of each material.
    public func fill() -> (filled: Float, byMaterial: [UInt8: Int]) {
        var by: [UInt8: Int] = [:]
        var n = 0
        let total = cols * rows
        for i in 0..<total where glyphs[i] != 0 {
            n += 1
            by[buf.mat[i], default: 0] += 1
        }
        return (Float(n) / Float(max(total, 1)), by)
    }

    /// How many cells the last frame drew of a species, by its key.
    public func drawnCells(of key: String) -> Int { cellsBySpecies[key] ?? 0 }

    /// The last frame as one view or another of it, one entry per cell in row order.
    public func debugCells(_ view: DebugView) -> [(glyph: UInt8, color: V3)] {
        let n = cols * rows
        var out = [(glyph: UInt8, color: V3)](repeating: (0, .zero), count: n)
        switch view {
        case .final:
            for i in 0..<n where glyphs[i] != 0 {
                out[i] = (glyphs[i], colors[i])
            }
        case .mesh:
            for i in 0..<n where glyphs[i] != 0 {
                let raw = buf.lum[i]
                let l: Float = buf.mat[i] == Mat.direct ? 1 : (raw.isFinite ? clamp01(raw) : 0)
                let hue = WildScene.meshHue(buf.oid[i])
                out[i] = (ch("#"), V3(clamp01(hue.x * l), clamp01(hue.y * l), clamp01(hue.z * l)))
            }
        case .depth:
            for i in 0..<n where glyphs[i] != 0 {
                let d = buf.depth[i]
                let t = d.isFinite ? clamp01(1 - (d - 0.5) / 12) : 0
                let idx = min(Int(t * Float(WildScene.greyRamp.count)), WildScene.greyRamp.count - 1)
                let g = clamp01(0.25 + 0.75 * t)
                out[i] = (WildScene.greyRamp[idx], V3(g, g, g))
            }
        }
        return out
    }

    private static let greyRamp: [UInt8] = Array(".:-=+*#%@".utf8)

    /// A fixed colour for an object id, its hue turning round the wheel.
    static func meshHue(_ oid: UInt16) -> V3 {
        let h = (Float(oid) * 0.618_033_9).truncatingRemainder(dividingBy: 1)
        let s: Float = 0.72
        let k = h * 6
        let f = k - k.rounded(.down)
        let p: Float = 1 - s, q = 1 - s * f, t = 1 - s * (1 - f)
        switch Int(k.rounded(.down)) % 6 {
        case 0: return V3(1, t, p)
        case 1: return V3(q, 1, p)
        case 2: return V3(p, 1, t)
        case 3: return V3(p, q, 1)
        case 4: return V3(t, p, 1)
        default: return V3(1, p, q)
        }
    }
}

/// An animal as the scene keeps an eye on it: the last place it was that was a place at all, and how the others and
/// the place see it move: never a number that is not one, or out of all measure.
private final class Kept {
    let animal: Creature
    private var last: V3

    init(_ animal: Creature, room: Room) {
        self.animal = animal
        let p = animal.pos
        last = Kept.placed(p) ? p : room.fit(room.eye, radius: 0)
    }

    /// in or near the room: no animal is a hundred units from it
    static func placed(_ p: V3) -> Bool {
        p.x.isFinite && p.y.isFinite && p.z.isFinite && abs(p.x) < 100 && abs(p.y) < 100 && abs(p.z) < 100
    }
    static func measure(_ x: Float) -> Float { x >= 0 && x < 100 ? x : 0 }
    static func unit(_ f: V3) -> V3 {
        let l2 = simd_length_squared(f)
        if l2 > 0.25 && l2 < 4 { return f }
        return l2 > 1e-12 && l2 < .infinity ? f / l2.squareRoot() : V3(1, 0, 0)
    }

    var pos: V3 {
        let p = animal.pos
        return Kept.placed(p) ? p : last
    }

    var vel: V3 {
        let v = animal.vel
        return v.x.isFinite && v.y.isFinite && v.z.isFinite && simd_length_squared(v) < 1e4 ? v : .zero
    }

    /// Once it has moved: where it is now if that is a place, or back where it last was.
    func check() {
        let p = animal.pos
        if Kept.placed(p) { last = p } else { animal.pos = last }
    }
}
