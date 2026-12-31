// Galley V2 art: the Indian paradise flycatcher, a side hero of the Jungle, drawn from the Blender model with its clips.
// Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The Indian paradise flycatcher (the adult male) exported from Blender (`assets/export/animals/flycatcher.glb`),
/// drawn by `ModelCreature` and moved by a behaviour of its own.
///
/// What it does: it perches on a thin twig (`perch.idle`, and `idle` when it is alert), shifts its stance (`turn.L`,
/// `turn.R`), spots an insect and sallies out to snap it, hovers, and loops back to the same twig (`sally`, carried
/// along the loop). It crosses between branches (`flight.short`, `flight.long`), and it flees to a perch far off when anything
/// much larger than itself comes near and moves. Its two ribbon tail feathers are skinned threads, drawn with the
/// stroke that follows them. At night it sleeps on its perch. Knob: plumage, white (the default) or rufous.
final class Flycatcher: ModelCreature {
    private static let flycatcherSpecies = Species(
        key: "flycatcher", name: "paradise flycatcher", names: "paradise flycatchers", title: "Paradise flycatcher",
        about: "The Indian paradise flycatcher: it perches on a bamboo twig, sallies out to snap an insect and loops "
            + "back, its ribbon tail trailing; it flies off when anything large comes near.",
        realms: [.air, .trees], home: [.jungle], size: 0.2,
        // side heroes are drawn at twice their real size in the scenes (docs/V2.md): at 0.2 m the bird is a dozen
        // columns on its twig 10 m from the eye, at 0.4 m its black head and white body read
        sizes: [.jungle: 0.4, .philmont: 0.4], most: 3, parts: 8, heft: 0.3,
        knobs: [Flycatcher.colourKnob(key: "plumage", title: "Plumage",
                                      about: "The male's plumage: white, or the rufous of the young and southern birds.")])

    override class var species: Species { flycatcherSpecies }
    override class var assetKey: String { "flycatcher" }

    // MARK: colours

    static let white = rgb(238, 240, 236)
    static let underWhite = rgb(250, 250, 246)
    static let rufous = rgb(214, 112, 52)
    /// the glossy blue-black of the hood and crest
    static let hood = rgb(48, 58, 112)
    static let hoodSheen = rgb(125, 145, 215)
    static let eyeRing = rgb(140, 200, 250)
    static let bill = rgb(120, 140, 175)
    static let insect = rgb(226, 214, 150)
    static let hoodRamp = Ramp("##@@")
    static let whiteRamp = Ramp("=+**#", gamma: 0.8)
    static let rimGlyphs: Set<UInt8> = [ch("("), ch(")"), ch("/"), ch("\\"), ch("_"), ch("-"), ch("|")]

    // MARK: state

    enum Leg: String { case perch, spot, sally, fly, sleep }

    private var dice: RNG
    private let myId: Int
    private var leg = Leg.perch
    private var origin = V3.zero
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var moved = V3.zero
    /// how far the others have pushed it off its path; it eases back onto it
    private var aside = V3.zero
    private var placed = false

    private var perches: [Landmark] = []
    private var kin: [Flycatcher] = []
    /// the perch it sits on or flies to, and where along it
    private var perchAt = -1
    private var perchT: Float = 0.5
    private var seatYaw: Float = 0
    /// its way of sitting: how far it turns from facing straight across the twig
    private var turnOff: Float = 0.7

    private var legTime: Float = 0
    private var holdLeft: Float = 0
    private var fidgetLeft: Float = 0
    private var stayLeft: Float = 0
    private var sallies = 0
    private var turning: Float = 0

    // a flight: a cubic curve from where it was to where it goes
    private var p0 = V3.zero, p1 = V3.zero, p2 = V3.zero, p3 = V3.zero
    private var lastPerch = -1
    private var launchYaw: Float = 0
    private var bank: Float = 0
    private var pivotLift: Float = 0
    private var underLimb = false
    private var featherLinks: [Int] = []
    private var trail: Float = 0
    private var flyDur: Float = 1
    /// no free perch: it flies a loop and looks again
    private var wandering = false

    // a sally
    private var bug = V3.zero
    private var bugSeen = false
    private var dir = V3(0, 0, 1)

    // what it flees
    private var fear: Body? = nil
    private var fearCool: Float = 0

    // the head
    private var gazeLeft: Float = 0
    private var gazeIn: Float = 20
    private var glanceLeft: Float = 0
    private var glanceAt: V3? = nil
    private var eyeAt = V3.zero
    private var night: Float = 0
    private var time: Float = 0

    /// the ribbons' colour in the current plumage
    private var ribbonColour = Flycatcher.white
    private var lineMeshes: [Int] = []
    /// scratch for skinning the ribbons when they are drawn as strokes
    private var linePos: [V3] = []
    private var lineNrm: [V3] = []

    override var vel: V3 { get { moved } set { moved = newValue } }
    override var facing: V3 {
        get { super.facing }
        set {
            super.facing = newValue
            let f = super.facing
            yaw = atan2(f.x, f.z)
        }
    }
    override var mood: String { leg.rawValue }
    override var radius: Float { 0.22 * bodySize }
    override var reach: Float { 0.3 * bodySize }

    private var bodySize: Float { size.isFinite && size > 0 ? size : Flycatcher.flycatcherSpecies.size }
    private var k: Float { modelScale }

    required init(_ birth: Birth) {
        dice = birth.dice
        myId = birth.id
        super.init(birth)
        var lk = ModelLook()
        lk.palette = ModelLookPalette(fill: Flycatcher.white, pale: Flycatcher.underWhite, stripe: Flycatcher.hood)
        lk.textureMix = 0.1
        lk.fill = Ramp(":=+x#%8")
        lk.lumAmbient = 0.36
        lk.lumSun = 0.42
        lk.lumFacing = 0.4
        lk.partGap = 0.05
        lk.eyeColor = Flycatcher.eyeRing
        look = lk
        aimLimit = 1.0
        // a bird's head moves in snaps
        lookReach = SIMD2(1.5, 1)
        lookPace = (12, 240)
        for (i, m) in compiled.asset.meshes.enumerated() where m.isLines { lineMeshes.append(i) }
        updateRibbonColour()
        if let rig = compiled.asset.skeleton {
            featherLinks = (2...7).flatMap { ["tail.\($0)", "ribbon.R.\($0)"] }.compactMap { rig.index(of: $0) }
        }

        for other in birth.kin {
            if let f = other as? Flycatcher {
                kin.append(f)
                f.kin.append(self)
            }
        }
        let world = birth.world
        eyeAt = world.room.eye
        perches = world.room.landmarks(.perch)
        gazeIn = dice.range(6, 24)
        if let s = pickSpot(world, awayFrom: nil, notHere: false) {
            sitDown(s.0, s.1)
        } else {
            let at = world.room.landmarks(.start(.air)).first?.at ?? world.room.fit(world.room.eye, radius: radius)
            origin = at
            wander(world)
        }
        place()
    }

    override func set(_ knob: String, to word: String) {
        super.set(knob, to: word)
        updateRibbonColour()
    }

    private func updateRibbonColour() {
        let a = compiled.asset
        guard let mi = lineMeshes.first, mi < a.meshes.count else { return }
        let mat = a.meshes[mi].material
        if let v = a.colourVariant(colourVariant), let c = v.threadColors[mat] {
            ribbonColour = c
        } else if let c = a.threadColors[mat] {
            ribbonColour = c
        } else {
            ribbonColour = colourVariant == "rufous" ? Flycatcher.rufous : Flycatcher.white
        }
    }

    // MARK: life

    override func wake(world: World) {
        perches = world.room.landmarks(.perch)
        if perchAt >= perches.count { perchAt = -1 }
        if !(origin.x.isFinite && origin.y.isFinite && origin.z.isFinite) || (leg == .perch && perchAt < 0) {
            origin = world.room.fit(world.room.eye, radius: radius)
            wander(world)
        }
        place()
    }

    override func shove(_ by: V3) {
        // on its twig it holds on; in the air it gives way
        guard placed, leg != .perch, leg != .spot, leg != .sleep else { return }
        let n = origin + by
        if n.x.isFinite && n.y.isFinite && n.z.isFinite {
            origin = n
            aside += by
            place()
        }
    }

    private func place() {
        pos = V3(origin.x, origin.y + radius, origin.z)
        facing = V3(sin(yaw), 0, cos(yaw))
        bodyPitch = pitch
    }

    override func step(dt: Float, world: World) {
        let h = dt.isFinite && dt > 0 ? min(dt, 0.1) : 0
        let room = world.room
        eyeAt = room.eye
        time = world.time
        night = clamp01(world.clock.night)
        placed = true
        if !(origin.x.isFinite && origin.y.isFinite && origin.z.isFinite && yaw.isFinite && pitch.isFinite) {
            origin = room.fit(room.eye, radius: radius)
            aside = .zero
            wander(world)
        }
        let was = origin
        origin -= aside
        legTime += h
        sense(world, h)
        switch leg {
        case .perch, .spot, .sleep: perched(h, world)
        case .sally: sallying(h, world)
        case .fly: flying(h, world)
        }
        aside *= simd_length_squared(aside) > 1e-6 ? exp(-h * 10) : 0
        origin += aside
        place()
        // the room holds it: what is out of it is brought back, so the scene never has to
        let fit = room.contain(room.fit(pos, radius: radius), radius: radius)
        if simd_distance(fit, pos) > 1e-4 {
            origin += fit - pos
            place()
        }
        moved = h > 0 ? (origin - was) / h : .zero
        advanceClips(h)
        aimHead(h, world)
        followLook(h)
    }

    // MARK: what is about

    /// Anything much larger than itself that moves near it, or is alarmed near it, or a climber coming onto its branch.
    private func sense(_ world: World, _ dt: Float) {
        fearCool = max(fearCool - dt, 0)
        let me = bodySize
        var best: Body? = nil
        var bestD = Float.greatestFiniteMagnitude
        for b in world.bodies where b.id != myId && (b.size > 2.5 * me || b.heft > 2 * Flycatcher.flycatcherSpecies.heft) {
            let moving = simd_length(b.vel) > 0.25 * me
            let d = simd_distance(b.pos, pos)
            // a monkey, not much larger as they are drawn: only when it comes onto its branch
            if b.size <= 2.5 * me && !(moving && d < 0.4 * k) { continue }
            // a large body that moves near it, or one that bounces and barks right beside it
            let near = moving ? d < 0.8 * k + 0.5 * b.size : (b.alarm > 0.5 && d < 0.5 * k + 0.4 * b.size)
            if near && d < bestD {
                bestD = d
                best = b
            }
        }
        fear = best
    }

    // MARK: on a perch

    private func perched(_ dt: Float, _ world: World) {
        guard perchAt >= 0, perchAt < perches.count else {
            wander(world)
            return
        }
        origin = seatPoint(perches[perchAt], perchT)
        pitch = 0
        if let f = fear, fearCool <= 0 {
            // off, to a perch far from it
            fearCool = 3
            if let s = pickSpot(world, awayFrom: f.pos, notHere: true) {
                flyTo(s.0, s.1, world)
            } else {
                wander(world)
            }
            return
        }
        // at night it sleeps where it is
        if night > 0.6 {
            if leg != .sleep {
                leg = .sleep
                play("perch.idle", fade: 0.8)
            }
            yaw = approachAngle(yaw, seatYaw, dt * 1.5)
            return
        }
        if leg == .sleep {
            leg = .perch
            stayLeft = dice.range(10, 30)
        }
        // a shift of stance: the turn clip, and the body comes round with it
        if turning != 0 {
            yaw = approachAngle(yaw, seatYaw, dt * 3.5)
            if clipDone("turn.L") || clipDone("turn.R") || !(currentClip.hasPrefix("turn")) {
                turning = 0
                play("perch.idle", fade: 0.3)
            }
            return
        }
        yaw = approachAngle(yaw, seatYaw, dt * 2)
        if leg == .spot {
            // it has seen an insect: a short stare, then off after it
            holdLeft -= dt
            if holdLeft <= 0 { startSally(world) }
            return
        }
        stayLeft -= dt
        fidgetLeft -= dt
        if stayLeft <= 0 {
            stayLeft = dice.range(9, 18)
            if let s = pickSpot(world, awayFrom: nil, notHere: true) {
                flyTo(s.0, s.1, world)
                return
            }
        }
        if fidgetLeft <= 0 {
            fidgetLeft = dice.range(2.5, 7)
            let r = dice.uni()
            if r < 0.34 && hasClip("sally") && sallies < 5 {
                spot(world)
                return
            } else if r < 0.62 && hasClip("turn.L") {
                // turn to sit the other way round on the twig, or a little more square
                let p = perches[perchAt]
                let flip: Float = dice.uni() < 0.5 ? -1 : 1
                let newOff = flip * dice.range(0.35, 0.95)
                let to = acrossYaw(p, at: origin) + newOff
                let clip = wrapAngle(to - seatYaw) > 0 ? "turn.L" : "turn.R"
                turnOff = newOff
                seatYaw = to
                turning = 1
                play(clip, fade: 0.15)
                return
            } else if r < 0.8 {
                play("idle", fade: 0.3)
            } else {
                play("perch.idle", fade: 0.5)
            }
        }
        if currentClip != "perch.idle" && currentClip != "idle" { play("perch.idle", fade: 0.3) }
    }

    private func sitDown(_ perch: Int, _ t: Float) {
        perchAt = perch
        perchT = t
        let p = perches[perch]
        origin = seatPoint(p, t)
        turnOff = (dice.uni() < 0.5 ? -1 : 1) * dice.range(0.45, 0.95)
        seatYaw = acrossYaw(p, at: origin) + turnOff
        yaw = seatYaw
        pitch = 0
        leg = .perch
        stayLeft = dice.range(8, 11)
        fidgetLeft = dice.range(1.5, 5)
        sallies = 0
        play("perch.idle", fade: 0)
    }

    private func seatPoint(_ p: Landmark, _ t: Float) -> V3 {
        p.a + (p.b - p.a) * clampf(t, 0, 1) + V3(0, p.radius, 0)
    }

    private func acrossYaw(_ p: Landmark, at: V3) -> Float {
        var d = p.b - p.a
        d.y = 0
        let dl = norm(d, V3(1, 0, 0))
        var n = V3(dl.z, 0, -dl.x)
        let toEye = eyeAt - at
        if n.x * toEye.x + n.z * toEye.z < 0 { n = -n }
        return atan2(n.x, n.z)
    }

    /// A free place on a perch: nothing else sits there, no other of its kind is going there, the room holds it.
    /// Thin twigs first; far from `awayFrom` when it flees; never where it sits now when `notHere`.
    private func pickSpot(_ world: World, awayFrom: V3?, notHere: Bool) -> (Int, Float)? {
        var best: (Int, Float)? = nil
        var bestScore = -Float.greatestFiniteMagnitude
        let me = bodySize
        for (i, p) in perches.enumerated() {
            let len = simd_distance(p.a, p.b)
            guard len > 0.05 else { continue }
            for t: Float in [0.22, 0.5, 0.78] {
                if notHere && i == perchAt { continue }
                if kin.contains(where: { $0.perchAt == i && abs($0.perchT - t) * len < 0.7 * me && $0.leg != .sally }) {
                    continue
                }
                let seat = seatPoint(p, t)
                let centre = seat + V3(0, radius, 0)
                var taken = false
                for b in world.bodies where b.id != myId {
                    if simd_distance(b.pos, centre) < 0.4 * me + b.radius + 0.15 * max(b.size, me) { taken = true }
                }
                if taken { continue }
                if simd_distance(world.room.fit(centre, radius: radius), centre) > 0.01 { continue }
                var score = dice.range(0, 0.8)
                // a thin twig is its own place
                if p.radius < 0.03 { score += 2.2 }
                // the middle of a twig, not its tip or its root
                score -= abs(t - 0.5) * 0.6
                if let away = awayFrom {
                    score += min(simd_distance(seat, away), 6) * 0.8
                } else if perchAt >= 0, perchAt < perches.count {
                    // Visit the other side of the glade before returning to the favourite twig.
                    if i == lastPerch { score -= 3 }
                    score -= simd_distance(seat, origin) * 0.09
                    // Keep clear of the stout limb used by the langur.
                    if p.radius > 0.06 { score -= 5 }
                    // Favour the exposed, right-hand length of each sal branch.
                    if p.radius > 0.03 { score += 1.65 * (seat.x - p.at.x) }
                }
                if score > bestScore {
                    bestScore = score
                    best = (i, t)
                }
            }
        }
        return best
    }

    // MARK: a sally

    /// It spots an insect in the air near its perch.
    private func spot(_ world: World) {
        let room = world.room
        var tries = 0
        while tries < 6 {
            tries += 1
            let a = seatYaw + dice.range(-1.1, 1.1)
            let d = dice.range(0.35, 0.7) * k
            // out and level or a little down from the twig: the eye's frame is low over the bed, and an insect
            // above the perch would take the bird out of the picture
            let lift = dice.range(-0.35, 0.08) * k
            var b = origin + V3(sin(a), 0, cos(a)) * d + V3(0, lift, 0)
            b = room.contain(room.fit(b, radius: 0.1), radius: 0.1)
            b.y = min(b.y, room.ceiling(b.z) - 0.4 * k)
            if simd_distance(b, origin) > 0.25 * k {
                bug = b
                dir = norm(V3(b.x - origin.x, 0, b.z - origin.z), V3(sin(a), 0, cos(a)))
                bugSeen = true
                leg = .spot
                holdLeft = dice.range(0.6, 1.6)
                play("idle", fade: 0.2)
                return
            }
        }
    }

    private func startSally(_ world: World) {
        leg = .sally
        legTime = 0
        sallies += 1
        p0 = origin
        let side = V3(dir.z, 0, -dir.x) * (dice.uni() < 0.5 ? -1 : 1)
        let d = simd_distance(bug, origin)
        // the way back: a loop out to one side and in to the twig from a little above
        p1 = bug + side * (0.55 * d) - V3(0, 0.05 * k, 0)
        p2 = origin + dir * (0.35 * d) - side * (0.2 * d) + V3(0, 0.06 * k, 0)
        p3 = origin
        launchYaw = yaw
        playback = 1
        play("sally", fade: 0.15)
    }

    /// Carried along the sally by the clip's own clock: off the twig, a hover to snap, a loop back, the landing.
    private func sallying(_ dt: Float, _ world: World) {
        guard currentClip == "sally", let clip = compiled.asset.clips["sally"] else {
            landed()
            return
        }
        let t = clipTime + dt
        let seat = p3
        var at = seat
        var face = seatYaw
        if t < 0.3 {
            at = seat
            face = launchYaw + wrapAngle(atan2(dir.x, dir.z) - launchYaw) * smooth(0, 0.3, t)
        } else if t < 0.64 {
            let u = smooth(0.3, 0.64, t)
            at = lerp(seat, bug, u) + V3(0, sin(.pi * u) * 0.06 * k, 0)
            face = atan2(dir.x, dir.z)
        } else if t < 1.2 {
            // the hover: it hangs in the air after the insect and snaps it
            let w = t - 0.64
            let hover = smooth(0, 0.12, w) * (1 - smooth(0.40, 0.56, w))
            at = bug + V3(sin(w * 19), sin(w * 25), cos(w * 15)) * (0.009 * k * hover)
            let heading = atan2(dir.x, dir.z)
            face = heading + wrapAngle(atan2(p1.x - bug.x, p1.z - bug.z) - heading) * smooth(1, 1.2, t)
        } else if t < 2.3 {
            let u = smooth(1.2, 2.3, t)
            at = bezier(bug, p1, p2, seat, u)
            let d = tangent(bug, p1, p2, seat, u)
            let heading = atan2(d.x, d.z)
            face = heading + wrapAngle(seatYaw - heading) * smooth(1.90, 2.30, t)
        } else {
            at = seat
            face = seatYaw
        }
        if t >= 0.95 { bugSeen = false }
        origin = at
        yaw = approachAngle(yaw, face, dt * 10)
        pitch = 0
        if t >= clip.duration - 0.05 { landed() }
    }

    private func landed() {
        bugSeen = false
        if perchAt >= 0, perchAt < perches.count {
            origin = seatPoint(perches[perchAt], perchT)
            leg = .perch
            fidgetLeft = dice.range(2, 6)
            play("perch.idle", fade: 0.3)
        } else {
            leg = .perch
            perchAt = -1
        }
    }

    // MARK: flight

    private func flyTo(_ perch: Int, _ t: Float, _ world: World) {
        let fromBranch = !wandering
        lastPerch = perchAt
        wandering = false
        turning = 0
        perchAt = perch
        perchT = t
        let p = perches[perch]
        let to = seatPoint(p, t)
        turnOff = (dice.uni() < 0.5 ? -1 : 1) * dice.range(0.45, 0.95)
        seatYaw = acrossYaw(p, at: to) + turnOff
        let distance = simd_distance(origin, to)
        let name = distance > 1.55 * k ? "flight.long" : "flight.short"
        guard fromBranch, hasClip(name) else {
            launch(to, world)
            return
        }
        leg = .fly
        bugSeen = false
        launchYaw = yaw
        p0 = origin
        p3 = to
        let chord = p3 - p0
        // Bow out into the clearing between the two ranks of trunks. On
        // longer crossings stay above the tiger until the final approach.
        let bow = V3(0, 0, min(0.56 * k, distance * 0.48))
        let rise = clampf(chord.y / k, -0.5, 0.5)
        p1 = p0 + chord * 0.29 + bow + V3(0, (0.26 + rise * 0.40) * k, 0)
        p2 = p3 - chord * 0.31 + bow + V3(0, (0.21 - rise * 0.32) * k, 0)
        // The sal on the right sits below the langur. Pass under its
        // overhanging limb, with the high part of the arc in the open gap.
        underLimb = false
        if let limb = perches.first(where: { $0.radius > 0.06 }) {
            if p3.x > limb.at.x && p3.y < limb.at.y {
                underLimb = name == "flight.long"
                p1.y = max(p0.y, p3.y) + 0.25 * k
                p2.y = p3.y - 0.04 * k
            } else if p0.x > limb.at.x && p0.y < limb.at.y {
                p1.y = p0.y + 0.02 * k
                p2.y = max(p0.y, p3.y) + 0.58 * k
                if rise > 0.2 { p2.y = p3.y + 0.19 * k }
            }
        }
        playback = 1
        play(name, fade: 0.13)
    }

    private func tangent(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ u: Float) -> V3 {
        let v = 1 - u
        return (b - a) * (v * v) + (c - b) * (2 * v * u) + (d - c) * (u * u)
    }

    private func branchFlight(_ dt: Float, _ duration: Float, _ world: World) {
        // Sample path and pose on the same frame. Both flight clips have
        // 21 frames of preparation and 39 frames of follow-through at 60 Hz.
        let t = clipTime + dt
        let contact = duration - 0.65
        let s = clamp01((t - 0.35) / (contact - 0.35))
        // A forceful departure and a slower braking approach.
        let u = s * s * (3.7 - 3.4 * s + 0.7 * s * s)
        origin = bezier(p0, p1, p2, p3, u)
        var d = tangent(p0, p1, p2, p3, u)
        if underLimb {
            // Dip under the limb, then pull out level before the brake.
            // The cubic tangent above omits a factor of three.
            func pullUp(_ v: Float) -> Float {
                let dip = smooth(0.48, 0.68, v) * (1 - smooth(0.68, 0.82, v))
                let flare = smooth(0.72, 0.87, v) * (1 - smooth(0.87, 1, v))
                return (0.069 * flare - 0.038 * dip) * k
            }
            origin.y += pullUp(u)
            d.y += (pullUp(u + 0.001) - pullUp(u - 0.001)) / 0.006
        }
        let heading = atan2(d.x, d.z)
        let turn = smooth(0.03, 0.23, t)
        let pivot = clamp01(abs(wrapAngle(heading - launchYaw)) - 0.35)
        pivotLift = 0.014 * pivot * 4 * turn * (1 - turn)
        let air = smooth(0.35, 0.51, t) * (1 - smooth(contact - 0.25, contact, t))
        let old = yaw
        yaw = wrapAngle(launchYaw + wrapAngle(heading - launchYaw) * turn)
        // Level off with the beak still pointing along the branch, before
        // the feet lock. This keeps both white streamers visible in profile.
        let brake = smooth(contact - 0.40, contact, t)
        let across = atan2(d.x, abs(d.z) * 0.18)
        yaw = wrapAngle(yaw + wrapAngle(across - yaw) * brake)
        let slope = atan2(d.y, max(0.01, hypot(d.x, d.z)))
        pitch = clampf(slope * 0.55, -0.37, 0.37) * air
        let spin = wrapAngle(yaw - old) / max(dt, 0.001)
        let lean = clampf(-spin * 0.29, -0.5, 0.5)
        bank += (lean * air - bank) * (1 - exp(-dt * 17))
        trail += (clampf(-spin * 0.19, -0.64, 0.64) - trail) * (1 - exp(-dt * 9))
        // Accumulated Float time can undershoot the contact frame by a few microseconds.
        if t >= contact - 0.0001 {
            bank = 0
            origin = p3
        }
        if t >= duration {
            trail = 0
            seatYaw = yaw
            if perchAt < 0 || perchAt >= perches.count { wander(world); return }
            leg = .perch
            stayLeft = dice.range(9, 18)
            fidgetLeft = dice.range(1.5, 4)
            sallies = 0
            play("perch.idle", fade: 0)
        }
    }

    override func posedForDraw() -> Pose {
        var pose = super.posedForDraw()
        guard let rig = compiled.asset.skeleton, let root = rig.index(of: "root"),
              bank != 0 || trail != 0 || pivotLift > 0 else { return pose }
        pose.joints[root].translation.y += pivotLift
        let roll = simd_quatf(angle: bank, axis: V3(0, 0, 1))
        pose.joints[root].rotation = roll * pose.joints[root].rotation
        // Give the outside of a turn a long, curved wake. Each link inherits
        // the preceding bend, with the greatest delay at the feather tips.
        let lag = simd_quatf(angle: trail / 6, axis: V3(0, 0, 1))
        for j in featherLinks { pose.joints[j].rotation *= lag }
        return pose
    }

    /// No free perch: a loop through the air, then it looks again.
    private func wander(_ world: World) {
        let room = world.room
        bank = 0
        trail = 0
        pivotLift = 0
        wandering = true
        perchAt = -1
        var to = origin
        for _ in 0..<6 {
            let z = clampf(origin.z + dice.range(-1.5, 1.5) * k, room.depth.lowerBound + 1, room.depth.upperBound - 1)
            let x = dice.range(-0.7, 0.7) * room.halfWidth(z)
            let y = room.ground(x, z) + dice.range(1.2, 2.2) * max(k, 0.5)
            to = room.contain(room.fit(V3(x, y, z), radius: radius + 0.05), radius: radius)
            if simd_distance(to, origin) > 0.8 * k { break }
        }
        seatYaw = atan2(to.x - origin.x, to.z - origin.z)
        launch(to, world)
    }

    private func launch(_ to: V3, _ world: World) {
        leg = .fly
        legTime = 0
        bugSeen = false
        p0 = origin
        p3 = to
        let d = simd_distance(p0, p3)
        let flat = norm(V3(p3.x - p0.x, 0, p3.z - p0.z), V3(sin(yaw), 0, cos(yaw)))
        let side = V3(flat.z, 0, -flat.x) * dice.range(-0.35, 0.35) * d
        // out and a little up from the perch, a dip on the way, and in to the landing from just above
        p1 = p0 + flat * (0.3 * d) + V3(0, 0.12 * k + 0.1 * d, 0) + side
        p2 = p3 - flat * (0.3 * d) + V3(0, 0.1 * k - 0.05 * d, 0) + side * 0.5
        var flyLen: Float = 0
        var last = p0
        for i in 1...12 {
            let q = bezier(p0, p1, p2, p3, Float(i) / 12)
            flyLen += simd_distance(q, last)
            last = q
        }
        let v = 1.5 * max(k, 0.4)
        flyDur = max(flyLen / v, 0.5)
        play("fly", fade: 0.15)
    }

    private func flying(_ dt: Float, _ world: World) {
        if currentClip.hasPrefix("flight."), let clip = compiled.asset.clips[currentClip] {
            branchFlight(dt, clip.duration, world)
            return
        }
        let s = clamp01(legTime / flyDur)
        // ease out of the perch and into the landing
        let u = smooth(0, 1, s) * 0.5 + s * 0.5
        let at = bezier(p0, p1, p2, p3, u)
        let ahead = bezier(p0, p1, p2, p3, min(u + 0.03, 1))
        let d = ahead - at
        let flat = (d.x * d.x + d.z * d.z).squareRoot()
        if flat > 1e-5 && s < 0.9 {
            yaw = approachAngle(yaw, atan2(d.x, d.z), dt * 9)
            pitch = approachAngle(pitch, clampf(atan2(d.y, flat) * 0.5, -0.5, 0.5), dt * 5)
        } else {
            yaw = approachAngle(yaw, seatYaw, dt * 6)
            pitch = approachAngle(pitch, 0, dt * 6)
        }
        origin = at
        if s >= 1 {
            pitch = 0
            if wandering {
                if let spot = pickSpot(world, awayFrom: fear?.pos, notHere: false) {
                    flyTo(spot.0, spot.1, world)
                } else {
                    wander(world)
                }
            } else if perchAt >= 0 && perchAt < perches.count {
                leg = .perch
                origin = seatPoint(perches[perchAt], perchT)
                stayLeft = dice.range(9, 18)
                fidgetLeft = dice.range(1.5, 4)
                sallies = 0
                play("perch.idle", fade: 0.25)
            } else {
                wander(world)
            }
        }
    }

    private func bezier(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ t: Float) -> V3 {
        let s = 1 - t
        return a * (s * s * s) + b * (3 * s * s * t) + c * (3 * s * t * t) + d * (t * t * t)
    }

    private func clipDone(_ name: String) -> Bool {
        guard let clip = compiled.asset.clips[name] else { return true }
        guard currentClip == name else { return false }
        return clipTime >= clip.duration - 0.04
    }

    override func clipRate(_ name: String) -> Float {
        // the wings beat at their own pace whatever the bird's speed
        if name == "fly" { return 1 }
        return super.clipRate(name)
    }

    // MARK: the head

    private func aimHead(_ dt: Float, _ world: World) {
        var target: V3? = nil
        var weight: Float = 0
        if leg == .spot || (leg == .sally && bugSeen && clipTime < 0.3) {
            target = bug
            weight = 1
        } else if leg == .perch {
            gazeIn -= dt
            if gazeLeft > 0 {
                gazeLeft -= dt
                target = eyeAt
                weight = 1
            } else if gazeIn <= 0 {
                gazeIn = dice.range(15, 40)
                gazeLeft = dice.range(1.5, 3.5)
            } else {
                glanceLeft -= dt
                if glanceLeft <= 0 {
                    glanceLeft = dice.range(0.6, 2.2)
                    let a = yaw + dice.range(-1.4, 1.4)
                    glanceAt = dice.uni() < 0.35 ? nil
                        : origin + V3(sin(a), dice.range(-0.4, 0.8), cos(a)) * (2 * k)
                }
                if let g = glanceAt {
                    target = g
                    weight = 0.9
                }
            }
        } else {
            gazeLeft = 0
        }
        if let t = target { lookTarget = t }
        lookWeight += ((target == nil ? 0 : weight) - lookWeight) * min(1, dt * 8)
        if target == nil && lookWeight < 0.02 {
            lookWeight = 0
            lookTarget = nil
        }
    }

    // MARK: drawing

    /// the parameter code of a ribbon stroke drawn over the engine's thread: par.x, par.y the way it runs on screen
    private static let ribbonCode: Float = -50
    /// the parameter code of the insect
    private static let bugCode: Float = -60

    /// The engine draws the ribbons as threads with the fill ramp; they are drawn again here, a hair nearer, carrying
    /// the way each piece runs on screen, so that `cell` gives them the stroke that follows them (look rule 3).
    override func draw(_ pen: Pen, world: World) {
        super.draw(pen, world: world)
        guard !pen.isShadowMap else { return }
        let cam = pen.cam
        if bugSeen {
            let p = cam.project(bug)
            pen.dot(p, lum: 0.8, par: V3(0, 0, Flycatcher.bugCode), part: 0)
        }
        guard let skel = compiled.asset.skeleton, !lineMeshes.isEmpty else { return }
        let mats = Skinning.matrices(pose: posedForDraw(), skeleton: skel)
        let s = modelScale
        let rot = simd_quatf(angle: yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: -pitch, axis: V3(1, 0, 0))
        let o = V3(pos.x, pos.y - radius, pos.z)
        let light = world.light
        for mi in lineMeshes {
            let mesh = compiled.asset.meshes[mi]
            Skinning.apply(mesh, matrices: mats, positions: &linePos, normals: &lineNrm)
            let n = min(linePos.count, mesh.positions.count)
            var k = 0
            while k + 1 < mesh.indices.count {
                let ia = Int(mesh.indices[k]), ib = Int(mesh.indices[k + 1])
                k += 2
                guard ia >= 0, ia < n, ib >= 0, ib < n else { continue }
                let wa = rot.act(linePos[ia] * s) + o, wb = rot.act(linePos[ib] * s) + o
                var a = cam.project(wa), b = cam.project(wb)
                let dx = b.x - a.x, dy = b.y - a.y
                guard dx.isFinite, dy.isFinite, a.z.isFinite, b.z.isFinite else { continue }
                a.z *= 0.9997
                b.z *= 0.9997
                // a ribbon catches the light on its flat sides: brighter turned to the sun
                let along = norm(wb - wa, V3(0, -1, 0))
                let lit = 0.55 + 0.35 * (1 - abs(simd_dot(along, light)))
                let la = lit * (0.45 + 0.55 * cam.fog(a.z)), lb = lit * (0.45 + 0.55 * cam.fog(b.z))
                pen.thread(a, b, lumA: la, lumB: lb, par: V3(dx, dy, Flycatcher.ribbonCode), part: mesh.part)
            }
        }
    }

    // MARK: characters

    override func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        let p = patch.par
        let l = patch.lum.isFinite ? clamp01(patch.lum) : 0
        let fade = 1 - 0.4 * night
        if p.z.isFinite && abs(p.z - Flycatcher.ribbonCode) < 0.5 {
            let g = strokeGlyph(p.x, p.y)
            return (g == 0 ? ch("|") : g, ribbonColour * ((0.75 + 0.45 * l) * fade))
        }
        if p.z.isFinite && abs(p.z - Flycatcher.bugCode) < 0.5 {
            return (ch("'"), Flycatcher.insect)
        }
        var out = super.cell(patch)
        if p.z >= 1.5 && p.z <= 3.5 {
            // the bill: a small blue-grey point
            out = (p.z < 2.5 ? ch(">") : ch("-"), Flycatcher.bill)
        } else if p.z >= 0.5 && p.z <= 1.5 {
            return out
        } else if abs(p.z) < 0.25, let mask = compiled.asset.mask {
            let m = maskTexel(mask, p.x, p.y)
            let rimmed = Flycatcher.rimGlyphs.contains(out.glyph)
            if m.x > 0.5 {
                // the glossy blue-black hood and crest: a solid dark-blue mass with a sheen where it faces the light,
                // never thin stripes and never only an outline (the head is two or three cells), so the black head
                // reads against the white body
                let c = lerp(Flycatcher.hood, Flycatcher.hoodSheen, l * l) * (0.8 + 0.5 * l)
                out = (Flycatcher.hoodRamp.glyph(l), c)
            } else if !rimmed {
                // white plumage: bright, and dense enough to read as a solid white bird
                out.glyph = Flycatcher.whiteRamp.glyph(l)
            }
        }
        // a side hero is small and sits in the trees, among the haze: it is lifted over the muted scenery
        if !(p.z >= 0.5 && p.z <= 1.5) {
            let c = out.color * 1.3
            out.color = V3(min(c.x, 1), min(c.y, 1), min(c.z, 1))
        }
        guard night > 0.01 else { return out }
        let c = out.color
        let lum = simd_dot(c, V3(0.3, 0.59, 0.11))
        let cool = V3(0.6, 0.7, 1.0) * lum
        return (out.glyph, lerp(c, cool, 0.45 * night) * (1 - 0.15 * night))
    }
}

/// The nearest angle to `a` that is at most `step` closer to `b`.
private func approachAngle(_ a: Float, _ b: Float, _ step: Float) -> Float {
    let d = wrapAngle(b - a)
    let s = max(step, 0)
    return wrapAngle(a + clampf(d, -s, s))
}

/// The red and green of the mask texel nearest to `(u, v)`, 0...1: the hard-edged mask needs no filtering, and a
/// cell reads it once more than the engine does, so it is kept cheap.
@inline(__always)
private func maskTexel(_ t: ModelTexture, _ u: Float, _ v: Float) -> SIMD2<Float> {
    let w = t.width, h = t.height
    guard w > 0, h > 0, t.pixels.count >= w * h * 4, u.isFinite, v.isFinite else { return .zero }
    let fu = u - u.rounded(.down), fv = v - v.rounded(.down)
    let x = min(Int(fu * Float(w)), w - 1), y = min(Int(fv * Float(h)), h - 1)
    let i = (y * w + x) * 4
    return SIMD2<Float>(Float(t.pixels[i]), Float(t.pixels[i + 1])) / 255
}
