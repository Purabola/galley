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
    /// per cell: extra glow light behind its glyph (an animal's eyeshine), zero for almost every cell
    public private(set) var glows: [V3]
    /// the extra glow the animals ask for while the frame resolves, moved into `glows` by `pack`
    private var emit: [V3]
    private var emitting = false
    public private(set) var options: SceneOptions
    /// the species in the scene, in the order of Creatures.all
    public private(set) var troupes: [Troupe] = []
    /// For tools and checks: the smoothing factor every species uses when set (0 off, 1 the full pass); nil uses each
    /// species' own `Species.smoothing`. Out of range is clamped and a value that is not a number turns it off.
    public var smoothingOverride: Float? = nil
    /// For tools and checks: whether the animals cast shadows on the ground. False leaves the ground in full light.
    public var shadowsOn = true
    /// Whether the static scenery of the place is rasterised into a snapshot and restored each frame instead of
    /// drawn every frame. False draws the whole place every frame.
    public var sceneryCacheEnabled = true
    /// How far the camera (sway and drift together) may move, in projected screen cells over the nearest scenery,
    /// before the static scenery snapshot is rebuilt. 0 rebuilds on any camera change; a negative or non-finite
    /// value is treated as 0. The default keeps the silhouette, grain and marks visually in place while saving a
    /// quarter of the frame time.
    public static let defaultSceneryCacheTolerance: Float = 0.04
    public var sceneryCacheTolerance: Float = WildScene.defaultSceneryCacheTolerance
    /// The snapshot of the place's static scenery; rebuilt when grid, place, drift, light or the camera change.
    private let sceneryCache = SceneryCache()
    /// For checks and tools: how many times the static scenery snapshot has been rebuilt, and how many frames
    /// restored it instead.
    public var sceneryCacheRebuilds: Int { sceneryCache.rebuilds }
    public var sceneryCacheHits: Int { sceneryCache.hits }
    /// For checks and tools: resets the scenery cache's rebuild and hit counters.
    public func resetSceneryCacheStats() { sceneryCache.resetStats() }
    /// what the light of the place reaches in this frame
    public private(set) var shadows: ShadowMap
    /// where the animals may be
    public var room: Room { place.room }

    private var acc: Float = 0
    /// who of the troupes is out now
    private var guests: [Creature] = []
    private var guestTags: [(key: String, id: Int, heft: Float, onGround: Bool, k: Int)] = []
    private var trunks: [(facing: V3, radius: Float, reach: Float, heft: Float, walks: Bool, leash: Room.Leash)] = []
    private var spots: [V3] = []
    /// where they were before anyone pushed them on this tick
    private var stood: [V3] = []
    /// who draws with each object id: an index into `owners`, -1 for nobody
    private var ownerAt: [Int32] = []
    private var owners: [Creature] = []
    private var idsOf: [Pen.Ids] = []
    private var ownerSpecies: [String] = []
    /// how much light smoothing each owner's species asks for, 0...1
    private var ownerSmooth: [Float] = []
    /// scratch for the smoothing pass, one light per cell; never read before it is written each frame
    private var smoothScratch: [Float] = []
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
        self.glows = [V3](repeating: .zero, count: n)
        self.emit = [V3](repeating: .zero, count: n)
        self.lit = [V3](repeating: .zero, count: n)
        self.shadows = ShadowMap(p.light)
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
            settled = false
            settleBy = 30
            acc = 0
            charCount = 0
            for i in 0..<glyphs.count {
                glyphs[i] = 0
                colors[i] = .zero
                ink[i] = 0
                glows[i] = .zero
                emit[i] = .zero
            }
            emitting = false
            sceneryCache.invalidate()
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
                if !initial {
                    t.wake()
                    // the new ones may stand in the others
                    settled = false
                    settleBy = stepCount + 30
                }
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
        var smooth: [Float] = []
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
                smooth.append(t.species.smoothing)
            }
        }
        ownerAt = table
        owners = who
        idsOf = ids
        kept = keep
        ownerFrom = from
        ownerSpecies = keys
        ownerSmooth = smooth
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
        glows = [V3](repeating: .zero, count: n)
        emit = [V3](repeating: .zero, count: n)
        emitting = false
        lit = [V3](repeating: .zero, count: n)
        charCount = 0
        cellsBySpecies.removeAll(keepingCapacity: true)
        sceneryCache.invalidate()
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
        stood = spots
        for n in 0..<12 {
            var pushed = false
            for i in guests.indices {
                for j in (i + 1)..<guests.count where part(i, j, leashed: true) { pushed = true }
            }
            if !pushed {
                if n == 0 { settled = true }
                break
            }
        }
        if stepCount >= settleBy { settled = true }
        for tag in guestTags { kept[tag.k].check() }
    }

    /// `leashed` false: within what nothing may pass only.
    private func putBack(_ i: Int, leashed: Bool = true) {
        let at = spots[i], t = trunks[i]
        let rawSink = guests[i].sink
        let sink = rawSink.isFinite && rawSink > 0 ? rawSink : 0
        func hold(_ p: V3) -> V3 {
            t.walks ? room.fit(p, radius: t.radius, sink: sink)
                : room.contain(leashed ? room.keep(p, t.leash) : p, radius: 0, sink: sink)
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
        let room = a.radius + b.radius
        if walkers {
            // Ground-capable animals can also be on a branch. Only separate their
            // footprints when the vertical extents of the two bodies overlap.
            let height = room + abs(a.facing.y) * a.reach + abs(b.facing.y) * b.reach
            guard abs(apart.y) < height else { return false }
            apart.y = 0
        }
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
        // a small flier gives way by itself, or sits where it sits: it does not push a heavy animal off its feet
        if a.walks != b.walks && min(a.heft, b.heft) < 0.5 * max(a.heft, b.heft) && a.walks == (a.heft > b.heft) {
            let rest = a.walks ? shove(j, all, leashed: leashed) - all : shove(i, -all, leashed: leashed) + all
            return simd_length_squared(rest) > 1e-12
        }
        let left = shove(i, all * -share, leashed: leashed)
        let back = shove(j, all * (1 - share) - left, leashed: leashed)
        if simd_length_squared(back) > 1e-12 { _ = shove(i, -back, leashed: leashed) }
        return true
    }

    /// how far two may be in one another and stay as they are
    private static let skin: Float = 0.002
    /// The furthest one is pushed on a tick: a bird that lands at a tiger's back moves it aside, it does not throw it.
    /// Only at the start, where they may be put down in one another, are they taken all the way apart.
    private static let nudge: Float = 0.03
    /// they have all been clear of one another since the start, or had half a second for it
    private var settled = false
    /// the step that half second is over at
    private var settleBy = 30

    /// Moves one by this much as far as it lets itself be moved and the room lets it go; what it did not move.
    private func shove(_ i: Int, _ by: V3, leashed: Bool) -> V3 {
        let was = spots[i]
        var go = by
        if settled {
            // one that walks is not lifted off its feet
            if trunks[i].walks { go.y = min(go.y, WildScene.skin) }
            var off = was + go - stood[i]
            if trunks[i].walks { off.y = 0 }
            let far = simd_length(off)
            if far > WildScene.nudge { go -= off * (1 - WildScene.nudge / far) }
        }
        guests[i].shove(go)
        spots[i] = kept[guestTags[i].k].pos
        putBack(i, leashed: leashed)
        return by - (spots[i] - was)
    }

    // MARK: drawing

    /// Draws the place and every active animal, resolves each cell and packs the frame. `eye`: this frame as that eye
    /// sees it, in place of the place's own, as a turnaround looks around one animal; the place keeps its own eye.
    /// `animalsOnly`: a debug view of the animals alone. The place's scenery is not drawn and every cell that is not
    /// an animal's is left empty; shadows are not cast. The sky gradient and the glow are the plate's, as usual.
    public func render(eye: Camera? = nil, animalsOnly: Bool = false) {
        cast()
        place.setClock(clock)
        place.look(time)
        let own = place.cam
        if let eye = eye { place.cam = eye }
        defer { place.cam = own }
        let seen = guests.isEmpty ? nil : makeWorld()
        shadows.updateLight(place.light)
        if animalsOnly || !shadowsOn { shadows.clear() } else { castShadows(seen) }
        let castAnimals: (CellBuffer, Camera) -> Void = { [self] into, cam in
            guard let world = seen else { return }
            for (g, tag) in zip(guests, guestTags) {
                g.draw(Pen(into, cam, ids: idsOf[tag.k]), world: world)
            }
        }
        if animalsOnly {
            buf.clear()
            // No scenery pass: the animals are drawn straight into the buffer as the place's own cast step draws them.
            if let world = seen {
                let cam = place.cam
                for (g, tag) in zip(guests, guestTags) {
                    g.draw(Pen(buf, cam, ids: idsOf[tag.k]), world: world)
                }
            }
        } else if sceneryCacheEnabled, eye == nil, let cached = place as? SceneryCaching {
            renderStatic(cached, cast: castAnimals)
        } else {
            buf.clear()
            place.draw(buf, t: time, cast: castAnimals)
        }
        resolve(animalsOnly: animalsOnly)
        for i in lit.indices { lit[i] = .zero }
        place.finish(buf, backdrop: &lit, t: time)
        pack()
    }

    /// Restores the static scenery snapshot when it is still valid for this frame's camera, light, place and grid,
    /// or rasterises the static part once into it, then draws the dynamic part and the animals on top.
    private func renderStatic(_ cached: SceneryCaching, cast: (CellBuffer, Camera) -> Void) {
        let cam = place.cam
        let light = place.light
        let tolerance = sceneryCacheTolerance.isFinite && sceneryCacheTolerance > 0 ? sceneryCacheTolerance : 0
        let placeID = ObjectIdentifier(place)
        let flightChars = place.flight.chars
        if !sceneryCache.restore(into: buf, cam: cam, light: light, placeID: placeID,
                                 flightChars: flightChars, tolerance: tolerance) {
            buf.clear()
            cached.drawStatic(buf)
            let refs = SceneryCache.referencePoints(place: place, cam: cam, cols: cols, rows: rows)
            sceneryCache.capture(buf, cam: cam, light: light, placeID: placeID, flightChars: flightChars, refs: refs)
        }
        cached.drawDynamic(buf, t: time, cast: cast)
    }

    /// Runs the shadow pass on the current animals, as `render` does before it draws: for tools and checks that
    /// measure or inspect it.
    public func castShadows() {
        cast()
        shadows.updateLight(place.light)
        guard shadowsOn else { return shadows.clear() }
        castShadows(guests.isEmpty ? nil : makeWorld())
    }

    /// Everyone low enough over the ground for their shadow to be seen, drawn once more as the light sees them.
    private func castShadows(_ world: World?) {
        guard let world = world else { return shadows.clear() }
        let r = room
        let floor = r.ground
        var casters: [(at: V3, extent: Float)] = []
        var who: [(animal: Creature, ids: Pen.Ids)] = []
        let reach = shadows.light.farthest
        for (g, tag) in zip(guests, guestTags) {
            let at = kept[tag.k].pos
            let radius = Kept.measure(g.radius), along = Kept.measure(g.reach)
            // as low as its body goes, the line through its middle tilted as it is
            let low = at.y - radius - along * abs(Kept.unit(g.facing).y)
            guard low - floor(at.x, at.z) < reach else { continue }
            // what sticks out of its trunk, legs and tail, reaches about half its size further
            casters.append((at, radius + max(along, 0.5 * Kept.measure(g.size))))
            who.append((g, idsOf[tag.k]))
        }
        shadows.make(casters, floor: floor) { map, eye in
            for w in who { w.animal.draw(Pen(map, eye, ids: w.ids), world: world) }
        }
    }

    private func resolve(animalsOnly: Bool = false) {
        smoothCreatures()
        var last = (oid: -1, owner: Creature?.none, ids: Pen.Ids(0..<1), key: "")
        var patch = Patch.Cursor(buf)
        cellsBySpecies.removeAll(keepingCapacity: true)
        for r in 0..<rows {
            for c in 0..<cols {
                let i = r * cols + c
                if animalsOnly && buf.mat[i] != Mat.creature {
                    // the animal-alone view: everything that is not an animal's is left empty
                    buf.glyph[i] = 0
                    buf.color[i] = .zero
                    continue
                }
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
                    _ = place.resolve(buf, c, r, t: time, lit: shadows)

                case Mat.creature:
                    saneLight(i)
                    if animalCell(i, c, r, &last, &patch) {
                        cellsBySpecies[last.key, default: 0] += 1
                    }

                default:
                    saneLight(i)
                    _ = place.resolve(buf, c, r, t: time, lit: shadows)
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
        if who.glows {
            let e = who.glow(glyph: g, color: col)
            if e.x.isFinite && e.y.isFinite && e.z.isFinite && (e.x > 0 || e.y > 0 || e.z > 0) {
                emit[i] = V3(max(e.x, 0), max(e.y, 0), max(e.z, 0))
                emitting = true
            }
        }
        return true
    }

    /// A light that is not a number, below nothing or out of all measure is none: a ramp would stop at it.
    @inline(__always) private func saneLight(_ i: Int) {
        if !(buf.lum[i] >= 0 && buf.lum[i] < 1e6) { buf.lum[i] = 0 }
    }

    /// Smooths the light of every animal's cells before any of them is asked for its character, so that a ramp gives
    /// long even runs of one glyph. Each species' own `smoothing` says how much of the pass it gets; `smoothingOverride`
    /// replaces it for every species when set. Nothing is done when no animal asks for any.
    private func smoothCreatures() {
        let override = smoothingOverride
        if let o = override {
            guard o.isFinite && o > 0 else { return }
        } else {
            guard ownerSmooth.contains(where: { $0 > 0 }) else { return }
        }
        let n = cols * rows
        if smoothScratch.count != n { smoothScratch = [Float](repeating: 0, count: n) }
        let at = ownerAt, smooth = ownerSmooth
        WildScene.smoothLights(buf, scratch: &smoothScratch) { oid in
            if let o = override { return o }
            let k = Int(oid)
            guard k < at.count, at[k] >= 0 else { return 0 }
            let index = Int(at[k])
            return index < smooth.count ? smooth[index] : 0
        }
    }

    /// The light smoothing pass itself, so that tools and checks can run it on a buffer of their own: every cell of
    /// `Mat.creature` takes the weighted average of itself and its neighbours of the same object id (same animal, same
    /// part), weights [1, 2, 1] across columns and [1, 2, 1] across rows. A cell on the rim of its part keeps its own
    /// value blended 50/50 with that average, so silhouettes and part outlines keep their edge. The values are read
    /// from `buf` and written to `scratch` first, then copied back: no cell weighs a value already overwritten.
    /// `factor` is the share of the pass each object id gets, 0...1; 0 leaves its cells as they are, 1 is the full
    /// pass. A light that is not a number is taken as 0.
    public static func smoothLights(_ buf: CellBuffer, scratch: inout [Float], factor: (UInt16) -> Float) {
        let cols = buf.cols, rows = buf.rows
        let n = cols * rows
        guard n > 0, cols > 0, rows > 0 else { return }
        if scratch.count != n { scratch = [Float](repeating: 0, count: n) }
        // the pass runs on raw pointers to the buffer's arrays, released before the copy back
        buf.mat.withUnsafeBufferPointer { mp in
            buf.oid.withUnsafeBufferPointer { op in
                buf.depth.withUnsafeBufferPointer { dp in
                    buf.lum.withUnsafeBufferPointer { lp in
                        scratch.withUnsafeMutableBufferPointer { sp in
                            // the same rim test as `CellBuffer.rim`, on the cells around (c, r)
                            @inline(__always) func inside(_ c: Int, _ r: Int, _ dc: Int, _ dr: Int, _ id: UInt16,
                                                          _ m: UInt8, _ z: Float) -> Int {
                                let cc = c + dc, rr = r + dr
                                if cc < 0 || rr < 0 || cc >= cols || rr >= rows { return 1 }
                                let j = rr * cols + cc
                                if op[j] == id && mp[j] == m { return 1 }
                                if mp[j] != Mat.empty && dp[j] < z - 0.02 { return 1 }
                                return 0
                            }
                            @inline(__always) func isEdge(_ c: Int, _ r: Int, _ id: UInt16, _ m: UInt8,
                                                          _ z: Float) -> Bool {
                                let l = inside(c, r, -1, 0, id, m, z), rt = inside(c, r, 1, 0, id, m, z)
                                var edge = l == 0 || rt == 0
                                if !edge {
                                    let u = inside(c, r, 0, -1, id, m, z), d = inside(c, r, 0, 1, id, m, z)
                                    if u == 0 && d == 0 { return false }
                                    if u == 0 {
                                        edge = inside(c, r, 0, 2, id, m, z) == 1 && inside(c, r, 0, 3, id, m, z) == 1
                                    }
                                    if d == 0 {
                                        edge = inside(c, r, 0, -2, id, m, z) == 1 && inside(c, r, 0, -3, id, m, z) == 1
                                    }
                                }
                                return edge
                            }
                            @inline(__always) func same(_ j: Int, _ id: UInt16) -> Bool {
                                mp[j] == Mat.creature && op[j] == id
                            }
                            @inline(__always) func val(_ j: Int) -> Float {
                                let v = lp[j]
                                return v.isFinite ? v : 0
                            }
                            for r in 0..<rows {
                                let rowBase = r * cols
                                for c in 0..<cols {
                                    let i = rowBase + c
                                    let m = mp[i]
                                    if m != Mat.creature { continue }
                                    let id = op[i]
                                    let raw = lp[i]
                                    let own: Float = raw.isFinite ? raw : 0
                                    let share = factor(id)
                                    if !(share.isFinite && share > 0) {
                                        sp[i] = own
                                        continue
                                    }
                                    var num: Float = 4 * own
                                    var den: Float = 4
                                    if c > 0 && same(i - 1, id) { num += 2 * val(i - 1); den += 2 }
                                    if c + 1 < cols && same(i + 1, id) { num += 2 * val(i + 1); den += 2 }
                                    if r > 0 && same(i - cols, id) { num += 2 * val(i - cols); den += 2 }
                                    if r + 1 < rows && same(i + cols, id) { num += 2 * val(i + cols); den += 2 }
                                    if r > 0 {
                                        let b = i - cols
                                        if c > 0 && same(b - 1, id) { num += val(b - 1); den += 1 }
                                        if c + 1 < cols && same(b + 1, id) { num += val(b + 1); den += 1 }
                                    }
                                    if r + 1 < rows {
                                        let b = i + cols
                                        if c > 0 && same(b - 1, id) { num += val(b - 1); den += 1 }
                                        if c + 1 < cols && same(b + 1, id) { num += val(b + 1); den += 1 }
                                    }
                                    let avg = num / den
                                    let target = isEdge(c, r, id, m, dp[i]) ? 0.5 * own + 0.5 * avg : avg
                                    sp[i] = own + (target - own) * (share < 1 ? share : 1)
                                }
                            }
                        }
                    }
                }
            }
        }
        for i in 0..<n where buf.mat[i] == Mat.creature {
            buf.lum[i] = scratch[i]
        }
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
        // the extra glow: copied out and cleared for the next frame; most frames have none and skip the loop
        if emitting || glows.count != n {
            if glows.count != n { glows = [V3](repeating: .zero, count: n) }
            for i in 0..<n {
                glows[i] = glyphs[i] != 0 ? emit[i] : .zero
                emit[i] = .zero
            }
            emitting = false
            hasGlow = true
        } else if hasGlow {
            for i in 0..<n { glows[i] = .zero }
            hasGlow = false
        }
    }
    /// whether `glows` holds any light from the last frame that had some
    private var hasGlow = false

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

    /// For checks and tools: whether cell `i` of the last frame holds an animal's surface.
    public func cellIsCreature(_ i: Int) -> Bool {
        i >= 0 && i < buf.count && buf.mat[i] == Mat.creature
    }

    /// For tools and checks: the species key of the animal drawn in each cell of the last frame, "" where the cell
    /// is not an animal's or holds no character. One entry per cell in row order.
    public func cellSpecies() -> [String] {
        let n = cols * rows
        var out = [String](repeating: "", count: n)
        for i in 0..<n where glyphs[i] != 0 {
            let k = Int(buf.oid[i])
            guard k < ownerAt.count, ownerAt[k] >= 0 else { continue }
            let owner = Int(ownerAt[k])
            guard owner < ownerSpecies.count else { continue }
            out[i] = ownerSpecies[owner]
        }
        return out
    }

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

    /// The middle of all the first active animal of a species draws now, the radius of a ball that holds all of it,
    /// and the way it faces: the animal draws once more from far off with a pen that logs its marks, and each mark's
    /// points are taken back to where they are in the world. Nil when the species has no active animal.
    public func bounds(of key: String) -> (centre: V3, radius: Float, facing: V3)? {
        cast()
        guard let troupe = troupes.first(where: { $0.species.key == key }),
              let animal = troupe.active.first,
              !troupe.oids.isEmpty else { return nil }
        let ids = Pen.Ids(troupe.oids[0])
        let world = makeWorld()
        let size = animal.size.isFinite && animal.size > 0 ? animal.size : 0.01
        let guess = 5 * size
        let d = 4 * guess
        var cam = Camera()
        cam.pos = animal.pos + V3(1, 0, 0) * d
        cam.fwd = V3(-1, 0, 0)
        cam.right = norm(simd_cross(cam.fwd, V3(0, 1, 0)), V3(1, 0, 0))
        cam.up = simd_cross(cam.right, cam.fwd)
        cam.aspect = 1
        cam.focal = 500 * d / (1.12 * guess)
        cam.cx = 500
        cam.cy = 500
        cam.hazeFrom = 1e9
        let log = Pen.Log()
        animal.draw(Pen(CellBuffer(depths: 1, rows: 1), cam, ids: ids, log: log), world: world)
        var points: [V3] = []
        func back(_ s: V3) {
            guard s.x.isFinite, s.y.isFinite, s.z.isFinite, s.z > 0.06 else { return }
            let k = cam.focal / s.z
            points.append(cam.pos + cam.fwd * s.z + cam.right * ((s.x - cam.cx) / k) + cam.up * ((cam.cy - s.y) / k))
        }
        for m in log.marks {
            switch m {
            case let .surface(a, b, c, _):
                back(a.s); back(b.s); back(c.s)
            case let .thread(a, b, _, _, _, _):
                back(a); back(b)
            case let .dot(p, _, _, _):
                back(p)
            }
        }
        guard var lo = points.first else { return (animal.pos, guess, animal.facing) }
        var hi = lo
        for p in points {
            lo = V3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = V3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        let centre = (lo + hi) * 0.5
        let radius = max(points.map { simd_length($0 - centre) }.max() ?? 0, 0.01)
        return (centre, radius, animal.facing)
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
