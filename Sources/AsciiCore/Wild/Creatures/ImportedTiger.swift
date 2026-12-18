// Galley V2 art: the Bengal tiger, the Jungle's main hero, drawn from the Blender model with its clips.
// Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The Bengal tiger exported from Blender (`assets/export/animals/tiger.glb`), drawn by `ModelCreature` and moved by
/// a behaviour of its own, ported from the hand-coded `Tiger` (now `tigerhand`, kept for reference).
///
/// What it does: it patrols the stream bed with the `walk` clip at the pace it really goes, sniffs and scent-marks
/// the trunks by the bed (`sniff`), sits (`sit`, `sit.idle`, `stand`), lies down on the sand (`lie`, `lie.idle`,
/// `rise`), wades into the pool and soaks with head and shoulders out (`soak.in`, `soak.idle`, `soak.out`), yawns,
/// looks up at anything alarmed near it, and now and then comes up close to `room.lookoutHero`, stands three-quarter
/// on and turns its head to look at you. Ear and tail life come from the clips; the head is aimed by the engine.
final class ImportedTiger: ModelCreature {
    private static let tigerSpecies = Species(
        key: "tiger", name: "tiger", names: "tigers", title: "Tiger",
        about: "The Bengal tiger: it patrols the stream bed, sniffs the trunks, lies down in the pool to cool, "
            + "and now and then comes close and looks at you.",
        realms: [.ground], home: [.jungle], size: 1.9,
        // the stage is a patch of ground about 1.6 m across, where a tiger of 0.8 m fits whole
        sizes: [.stage: 0.8], most: 3, parts: 10, heft: 4)

    override class var species: Species { tigerSpecies }

    /// The asset file is `tiger.glb` (and `tiger_mask.png`).
    override class var assetKey: String { "tiger" }

    // MARK: state

    enum Leg: String { case walk, look, stand, sit, lie, sniff, soak }
    private enum Plan { case patrol, sniff, pool, out, near }
    /// a rest goes down with one clip, holds with a loop and comes up with another
    private enum Settle { case none, down, hold, up }

    private var dice: RNG
    private let myId: Int
    private var leg = Leg.walk
    private var plan = Plan.patrol
    private var settle = Settle.none
    private var goal = V3.zero
    private var waypoints: [V3] = []
    private var legTime: Float = 0
    private var holdLeft: Float = 0
    /// the pace it means to walk at, world metres a second
    private var pace: Float = 0.6
    private var speed: Float = 0
    private var yaw: Float = 0
    private var yawRate: Float = 0
    private var lastRest = Leg.walk
    private var sinceSniff = 1
    private var sincePool = 1
    /// picks since it last came up close to the eye
    private var sinceNear = 2
    /// the heading it stands at up close: three-quarter on to the eye
    private var nearYaw: Float = 0
    /// in the pool: the heading it lies at
    private var restYaw: Float = 0
    private var turned = false
    /// The clip that is carrying the body now (`turn.L90`, `walk.stop`, ...), nil when none: while it plays, the clip
    /// moves and turns the body itself (root motion), and the tiger's own steering waits.
    private var gaitMove: String? = nil
    /// rate the gait clip plays at, so a start or stop keeps the stride of the walk it joins
    private var gaitRate: Float = 1
    /// after `walk.stop`, it has arrived where it was going
    private var arriveAfterStop = false
    /// where in its stride the walk was last step, to start a stop at the stride's start
    private var lastWalkPhase: Float = 0
    /// how fast the body really went over the ground last step (after the room and the trunks had their say): the
    /// walk's stride follows this, not the pace it meant, so a body that is held still does not walk on the spot
    private var groundGo: Float = 0
    /// seconds it has meant to walk while hardly getting anywhere
    private var blockedFor: Float = 0
    /// side steps taken round something in the way on this leg of its walk; past a few it gives the goal up
    private var detours = 0
    /// the last curving stride it wanted did not fit in the room, so it turns the old way (the curve rule) for now
    private var arcBlocked = false
    /// the way the last turn on the spot went, and the seconds since it began
    private var lastTurnLeft = false
    private var sinceTurn: Float = 100

    // the head: where it looks, and for how long
    private var gazeLeft: Float = 0
    private var gazeIn: Float = 30
    private var glanceLeft: Float = 0
    private var glanceAt = V3.zero
    private var alarmLeft: Float = 0
    private var alarmAt = V3.zero
    private var sniffAt = V3.zero
    private var sniffAgain: Float = 0
    private var lastTrunk = V3(repeating: 1e6)
    /// walking past the pool, broadside to the eye: a few seconds' look at you, chin down, then away again
    private var passLeft: Float = 0
    private var passLen: Float = 1
    /// a pass look is ready; spent once per stretch beside the water, ready again once it has left it
    private var passArmed = true
    private var yawnIn: Float = 14
    private var yawning = false
    private var time: Float = 0
    private var night: Float = 0
    private var lid: Float = 0
    private var sideLight: Float = 0
    private var detail: Float = 0
    private var cellAspect: Float = 1.7
    private var gazeVelocity: Float = 0
    private var eyeAt = V3.zero

    /// Turned from outside (a tool, a check), it keeps that heading.
    override var facing: V3 {
        get { super.facing }
        set {
            super.facing = newValue
            let f = super.facing
            yaw = atan2(f.x, f.z)
        }
    }
    override var mood: String { leg.rawValue }

    private var k: Float { modelScale }

    /// the least turn, in radians, that it makes with a turn clip on the spot: past 45° a quarter turn brings it nearer
    static let spotTurnFrom: Float = 0.8
    /// with the 45° turn clips, the least turn made on the spot: past 22.5° a 45° turn brings it nearer
    static let spotTurnFromWithQuarter: Float = 0.4
    private var hasQuarterTurns: Bool { clipMove("turn.L45") != nil && clipMove("turn.R45") != nil }
    /// `rootMotionClip` samples the whole clip on every call; the tiger asks for the same few clips every step, so
    /// their totals are kept here (the size, and so the scale, of a tiger does not change once it is made)
    private var clipMoves: [String: (yaw: Float, travel: V3, duration: Float)?] = [:]
    private func clipMove(_ name: String) -> (yaw: Float, travel: V3, duration: Float)? {
        if let known = clipMoves[name] { return known }
        let m = rootMotionClip(name)
        clipMoves[name] = .some(m)
        return m
    }
    private var spotTurnFrom: Float { hasQuarterTurns ? ImportedTiger.spotTurnFromWithQuarter : ImportedTiger.spotTurnFrom }
    /// the change of heading, in radians, past which a walking stride curves with `walk.L` / `walk.R` (30° each)
    static let curveFrom: Float = 0.3
    /// how fast the straight walk may trim its heading between curving strides, radians a second
    static let walkTrimRate: Float = 0.06
    /// On: a walking tiger turns with `walk.L` / `walk.R` strides, but only when the stride's whole arc fits
    /// inside the room (`curveArcFitsRoom`); an arc the room would clamp mid-stride slides its planted paws,
    /// so those strides are walked the ordinary way instead.
    static let curveStrides = true
    /// the cross-fade into a turn on the spot
    static let turnFade: Float = 0
    /// the tightest curve it walks round, in metres at its own size
    static let turnRadius: Float = 1.1
    /// the pupil around the catchlight, near black with a touch of warmth
    static let pupil = rgb(14, 9, 6)
    /// the eye round the pupil: honey gold against a dark lid
    static let iris = rgb(255, 213, 78)
    /// the eyeshine at night: an amber halo behind the eye, given to the glow pass, not to the glyphs
    static let shine = rgb(255, 170, 50)
    /// how strong the halo is at full night
    static let shineGain: Float = 8

    required init(_ birth: Birth) {
        dice = RNG(UInt64(truncatingIfNeeded: birth.id) &* 0x9E37_79B9_7F4A_7C15
                   &+ UInt64(truncatingIfNeeded: birth.index) &* 0x2545_F491 ^ 0x71_6E5E)
        myId = birth.id
        super.init(birth)
        // The material thresholds and sun direction stay common to the imported creatures.
        var striped = ModelLook()
        striped.palette = ModelLookPalette(fill: Tiger.orange, pale: Tiger.white, stripe: Tiger.stripe)
        striped.stripeFillGain = 0.36
        striped.lumAmbient = 0.32
        striped.lumSun = 0.45
        striped.lumFacing = 0.4
        striped.partGap = 0.04
        // broad stripes read as painted bands, not as cracks of thin strokes
        striped.stripeAsFill = true
        // eyes as a multi-cell feature: gold cells over the mask's eye, a glint in the pupil at its
        // centre, the dark rim and the white fur round it from the mask
        striped.eyeCells = true
        striped.irisGlyph = ch("@")
        striped.eyeGlyph = ch("*")
        striped.irisColor = ImportedTiger.iris
        striped.irisShade = 0.9
        striped.eyeColor = ImportedTiger.pupil
        look = striped
        aimLimit = 0.88

        let room = birth.world.room
        let f = facing
        yaw = atan2(f.x, f.z)
        gazeIn = dice.range(12, 26)
        yawnIn = dice.range(8, 30)
        pace = dice.range(0.55, 0.7) * k
        eyeAt = room.eye
        goal = patrolPoint(room)
        leg = .walk
        plan = .patrol
    }

    // MARK: life

    override func step(dt: Float, world: World) {
        let h = dt.isFinite && dt > 0 ? min(dt, 0.1) : 0
        let room = world.room
        time = world.time
        night = clamp01(world.clock.night)
        eyeAt = room.eye
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite && yaw.isFinite && speed.isFinite) {
            let p = room.stand(room.eye)
            pos = V3(p.x, room.ground(p.x, p.z) + radius - sink, p.z)
            yaw = .pi / 2
            yawRate = 0
            speed = 0
        }
        react(world, h)
        if gaitMove == nil { think(h, world) }
        move(h, world)
        pickClip(h)
        advanceClips(h)
        if let g = gaitMove {
            // the clip moved and turned the body (and `facing` set `yaw`): keep the steering's state in step with it
            // The last tick can cover a fraction of a frame. Keep the exit
            // speed at a moving join so it doesn't register as a brief stop.
            if (g == "walk.start" || g == "walk.L" || g == "walk.R") && clipDone(g) {
                speed = gaitRate * walkSpeed
            } else {
                speed = (vel.x * vel.x + vel.z * vel.z).squareRoot()
            }
            yawRate = 0
        }
        aimHead(h, world)
        // Blink with a quicker downstroke. Separate the eyes from the gait
        // clock and the behaviour RNG so a blink never changes the patrol.
        let cycle = (time + Float(myId % 7) * 0.31).truncatingRemainder(dividingBy: 13.7)
        let beat = cycle < 8 ? cycle - 6.75 : cycle - 12.3
        lid = smooth(0, 0.075, beat) * (1 - smooth(0.105, 0.25, beat))
        // At night the iris dims a little. The glow pass adds the halo behind it.
        look.irisColor = ImportedTiger.iris * (1 - 0.25 * night)
        look.eyeColor = ImportedTiger.pupil
    }

    /// Anything alarmed near it: it stops and looks up at it.
    private func react(_ world: World, _ dt: Float) {
        alarmLeft = max(alarmLeft - dt, 0)
        if let b = world.nearest(to: pos, not: myId, where: { $0.alarm > 0.5 }), simd_distance(b.pos, pos) < 10 * k {
            if alarmLeft < 1 { alarmLeft = dice.range(2.5, 4.5) }
            alarmAt = b.pos
        }
    }

    private func think(_ dt: Float, _ world: World) {
        let room = world.room
        legTime += dt
        switch leg {
        case .walk:
            let to = goal - pos
            let d = (to.x * to.x + to.z * to.z).squareRoot()
            if d < 0.3 * k {
                reachGoal(world)
            } else if legTime > 30 {
                // it could not get there: give it up and do something else
                plan = .patrol
                pickNext(room)
            } else if world.scene != .stage {
                gazeIn -= dt
                if gazeIn <= 0 && speed > 0.3 * pace && alarmLeft <= 0 && plan == .patrol {
                    // it stops in its tracks and looks at you
                    leg = .look
                    holdLeft = dice.range(3.5, 6)
                    gazeLeft = holdLeft - dice.range(0.3, 1)
                    gazeIn = dice.range(30, 70)
                }
            }
        case .look:
            holdLeft -= dt
            if holdLeft <= 0 {
                if plan == .near {
                    // done looking at you from close by: off about its business
                    plan = .out
                    pickNext(room)
                } else {
                    leg = .walk
                    legTime = 0
                }
            }
        case .stand, .sniff:
            holdLeft -= dt
            if holdLeft <= 0 { pickNext(room) }
        case .sit, .lie, .soak:
            switch settle {
            case .none:
                // it turns to lie or sit three-quarter on to the eye before it goes down
                if turned {
                    settle = .down
                    play(downClip, fade: 0.35)
                }
            case .down:
                if clipDone(downClip) {
                    settle = .hold
                    play(holdClip, fade: 0.3)
                }
            case .hold:
                holdLeft -= dt
                if holdLeft <= 0 {
                    settle = .up
                    play(upClip, fade: 0.3)
                }
            case .up:
                if clipDone(upClip) {
                    settle = .none
                    pickNext(room)
                }
            }
        }
    }

    private var downClip: String { leg == .sit ? "sit" : leg == .lie ? "lie" : "soak.in" }
    private var holdClip: String { leg == .sit ? "sit.idle" : leg == .lie ? "lie.idle" : "soak.idle" }
    private var upClip: String { leg == .sit ? "stand" : leg == .lie ? "rise" : "soak.out" }

    /// Whether a one-shot clip is playing and has come to its end (or the asset lacks it).
    private func clipDone(_ name: String) -> Bool {
        guard let clip = compiled.asset.clips[name] else { return true }
        guard currentClip == name else { return false }
        // A walk join matches the last sample exactly. Cutting it short pulls
        // the weight-bearing paws back by the missing root travel.
        let tolerance: Float = name.hasPrefix("walk.") ? 0 : 0.03
        return fade >= 1 && clipTime >= clip.duration - tolerance
    }

    private func reachGoal(_ world: World) {
        if !waypoints.isEmpty {
            goal = waypoints.removeFirst()
            legTime = 0
            if waypoints.isEmpty { detours = 0 }
        } else {
            detours = 0
            arrive(world)
        }
    }

    private func arrive(_ world: World) {
        let room = world.room
        legTime = 0
        switch plan {
        case .patrol, .out:
            pickNext(room)
        case .sniff:
            leg = .sniff
            holdLeft = dice.range(4.5, 7.5)
            sniffAgain = 0
        case .near:
            // close to the eye, three-quarter on: it stops and looks at you
            leg = .look
            holdLeft = dice.range(9, 13)
            gazeLeft = -dice.range(0.8, 1.6)
        case .pool:
            leg = .soak
            settle = .none
            turned = false
            holdLeft = dice.range(18, 32)
            if dice.uni() < 0.8 { gazeLeft = -dice.range(5, 9) }
        }
    }

    /// The next thing it does, never quite the last one again.
    private func pickNext(_ room: Room) {
        legTime = 0
        settle = .none
        yawning = false
        let water = room.landmarks(.water).first
        let trunks = room.landmarks(.scratch)
        sinceSniff += 1
        sincePool += 1
        sinceNear += 1
        if sinceNear >= 4, let hero = room.lookoutHero, dice.uni() < 0.45 {
            goNear(hero, room)
            return
        }
        var tries = 0
        while tries < 6 {
            tries += 1
            let r = dice.uni()
            if r < 0.24, let w = water, sincePool >= 3 {
                goPool(w, room)
                return
            }
            if r < 0.46, sinceSniff >= 2, let t = pickTrunk(trunks) {
                goSniff(t, room)
                return
            }
            if r < 0.58 && lastRest != .sit {
                rest(.sit, dice.range(8, 15))
                return
            }
            if r < 0.68 && lastRest != .lie {
                rest(.lie, dice.range(10, 18))
                return
            }
            if r < 0.76 && lastRest != .stand {
                rest(.stand, dice.range(3, 7))
                return
            }
            if r >= 0.76 { break }
        }
        plan = .patrol
        leg = .walk
        waypoints = []
        goal = patrolPoint(room)
        pace = dice.range(0.55, 0.72) * k
    }

    private func rest(_ l: Leg, _ hold: Float) {
        plan = .patrol
        turned = false
        // side-on to the eye and turned a little towards it, facing the way it already more or less faces
        let side: Float = sin(yaw) >= 0 ? 1 : -1
        restYaw = atan2(side * 0.88, 0.48)
        leg = l
        lastRest = l
        holdLeft = hold
        settle = .none
        if dice.uni() < 0.5 { gazeLeft = -dice.range(1.5, 4) }
    }

    private func pickTrunk(_ trunks: [Landmark]) -> Landmark? {
        var best: Landmark?
        var bestD = Float.greatestFiniteMagnitude
        for t in trunks where simd_distance(t.at, lastTrunk) > 0.05 || trunks.count == 1 {
            let d = simd_distance(V3(t.at.x, 0, t.at.z), V3(pos.x, 0, pos.z)) + dice.range(0, 3)
            if d < bestD && d < 9 * k + 3 {
                bestD = d
                best = t
            }
        }
        return best
    }

    private func goSniff(_ t: Landmark, _ room: Room) {
        sinceSniff = 0
        lastTrunk = t.at
        let r = max(t.across.x, 0.1)
        let base = V3(t.at.x, room.ground(t.at.x, t.at.z), t.at.z)
        // stand side-on to the eye if it can: come at the trunk from the side nearer the middle of the bed, and a
        // little in front of it
        let across: Float = base.x > 0 ? -1 : 1
        let dir = norm(V3(across, 0, 0.35))
        goal = room.stand(base + dir * (r + 0.75 * k), radius: radius + 0.1)
        sniffAt = base + V3(0, 0.45 * k, 0) + dir * r
        plan = .sniff
        leg = .walk
        waypoints = []
        pace = dice.range(0.5, 0.62) * k
    }

    private func goPool(_ w: Landmark, _ room: Room) {
        sincePool = 0
        let hx = max(w.across.x, 0.3), hz = max(w.across.y, 0.2)
        let spot = V3(w.at.x + dice.range(-0.2, 0.2) * hx, 0, w.at.z + dice.range(-0.15, 0.1) * hz)
        // into the water along its length from the side it is on; it then turns three-quarter on to lie down
        let fromLeft: Float = pos.x < spot.x ? 1 : -1
        let entry = V3(spot.x - fromLeft * (hx + 0.5 * k), 0, w.at.z - hz * 0.2)
        goal = room.stand(entry, radius: radius + 0.1)
        waypoints = [room.stand(spot, radius: radius + 0.1)]
        restYaw = atan2(fromLeft * 0.88, 0.48)
        plan = .pool
        leg = .walk
        pace = dice.range(0.45, 0.55) * k
    }

    /// Up close to the eye at the hero's lookout, coming on three-quarter: the moment where it fills half the
    /// picture and looks at you.
    private func goNear(_ hero: Landmark, _ room: Room) {
        sinceNear = 0
        let side: Float = hero.at.x >= 0 ? 1 : -1
        // its heading at the spot, about 45 degrees off the line to the eye, turned in towards the middle
        let toEye = norm(V3(room.eye.x - hero.at.x, 0, room.eye.z - hero.at.z), V3(0, 0, 1))
        let across = V3(-side, 0, 0)
        let dir = norm(across * 0.72 + toEye * 0.62, across)
        // a little in from the lookout, so its rump and tail stay in the picture too
        let spot = room.stand(V3(hero.at.x - side * 0.3 * k, 0, hero.at.z), radius: radius)
        let entry = room.stand(spot - dir * (2.2 * k) - toEye * (0.6 * k), radius: radius + 0.15)
        goal = entry
        waypoints = [spot]
        plan = .near
        nearYaw = atan2(dir.x, dir.z)
        leg = .walk
        pace = dice.range(0.5, 0.6) * k
    }

    /// Somewhere along the bed ahead of the trees, in view, to the other side from where it is.
    private func patrolPoint(_ room: Room) -> V3 {
        let start = room.landmarks(.start(.ground)).first?.at ?? room.stand(room.eye)
        let floor = room.ground(start.x, start.z)
        let stage = room.depth.upperBound - room.depth.lowerBound < 5
        let water = room.landmarks(.water).first
        var best = start
        var bestScore = -Float.greatestFiniteMagnitude
        let other: Float = pos.x > start.x ? -1 : 1
        for _ in 0..<12 {
            var p: V3
            if stage {
                p = start + V3(other * dice.range(0.35, 0.8), 0, dice.range(-0.15, 0.15))
            } else {
                // along the bed; in a place with no hero's lookout (a test ground), a little further back, so that
                // smaller animals in front of it stay in sight
                let span: ClosedRange<Float> = room.lookoutHero == nil ? -1.8 ... -0.4 : -0.8 ... 0.35
                let z = clampf(start.z + dice.range(span.lowerBound, span.upperBound) * k, room.depth.lowerBound + 0.6,
                               room.depth.upperBound - 0.4)
                // the whole tiger in view: its centre at least a body and a head from the edge
                let w = max(room.halfWidth(z) - 1.35 * k, 0.3)
                p = V3(other * dice.range(0.2, 1) * w, 0, z)
            }
            p = room.stand(p, radius: radius + 0.1)
            // keep to the bed, out of the pool, and go a good way
            var score = -abs(room.ground(p.x, p.z) - floor) * 6
            if let w = water {
                let ex = (p.x - w.at.x) / (w.across.x + 0.6 * k), ez = (p.z - w.at.z) / (w.across.y + 0.5 * k)
                if ex * ex + ez * ez < 1 { score -= 4 }
            }
            let dx = abs(p.x - pos.x), dz = abs(p.z - pos.z)
            score += min(dx, 2.6 * k) - 0.8 * dz + dice.range(0, 0.6)
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    // MARK: moving

    private func move(_ dt: Float, _ world: World) {
        let room = world.room
        // Count time spent in walking clips too. Otherwise the previous
        // turn can still block a new one after an entire crossing.
        sinceTurn += dt
        // a clip that carries the body runs to its end; then the tiger carries on from where it put it
        if let g = gaitMove {
            if !clipDone(g) { return }
            gaitMove = nil
            switch g {
            case "walk.start", "walk.L", "walk.R":
                play("walk", fade: 0)
            case "walk.stop":
                speed = 0
                play("idle", fade: 0.25)
                if arriveAfterStop {
                    arriveAfterStop = false
                    if leg == .walk { reachGoal(world) }
                }
            default:
                speed = 0
                sinceTurn = 0
                play("idle", fade: 0.2)
            }
        }
        var want: Float = 0
        var wantYaw = yaw
        // the heading straight to the goal, before the trunks' push: a turn on the spot aims at this, since the push
        // depends on the point just ahead of it and would swing round with every turn it made
        var goalYaw = yaw
        // the goal lies inside the curve it can walk: it would circle it for ever, so it turns on the spot instead
        var goalInsideCurve = false
        let f = V3(sin(yaw), 0, cos(yaw))
        if leg == .walk && alarmLeft <= 0 {
            let to = goal - pos
            let d = (to.x * to.x + to.z * to.z).squareRoot()
            wantYaw = atan2(to.x, to.z)
            goalYaw = wantYaw
            // round the trunks, not through them, unless it is going to one
            var push = V3.zero
            let ahead = pos + f * (0.6 * k)
            for t in room.landmarks(.trunk) where plan != .sniff {
                let off = V3(ahead.x - t.a.x, 0, ahead.z - t.a.z)
                let r = simd_length(off)
                let clear = t.radius + 0.4 * k
                if r < clear + 0.5 * k && r > 1e-4 {
                    // round the trunk on the side of the goal, not straight away from it: a push that only points
                    // out from the trunk can cancel the pull of the goal and hold the tiger against the bark
                    let out = off / r
                    var round = V3(-out.z, 0, out.x)
                    if simd_dot(round, to) < 0 { round = -round }
                    push += (out * 0.6 + round) * (1 - max(r - clear, 0) / (0.5 * k)) * 2
                }
            }
            if simd_length_squared(push) > 1e-6 {
                let dir = norm(V3(sin(wantYaw), 0, cos(wantYaw)) + push)
                wantYaw = atan2(dir.x, dir.z)
            }
            let turn = abs(wrapAngle(wantYaw - yaw))
            // the centre of the curve it would walk toward the goal's side, and whether the goal lies within it
            let side: Float = wrapAngle(wantYaw - yaw) > 0 ? 1 : -1
            let rr = ImportedTiger.turnRadius * k
            let centre = pos + V3(f.z, 0, -f.x) * (side * rr)
            let toC = V3(goal.x - centre.x, 0, goal.z - centre.z)
            goalInsideCurve = turn > 0.3 && simd_length(toC) < rr * 0.98
            want = pace * smooth(0, 0.8 * k, d) * (1 - 0.7 * min(turn / 1.6, 1))
            // a tiger turns by walking round a curve, not by spinning on its feet: keep it walking through a turn,
            // unless the goal is inside that curve; then it slows and turns where it stands
            want = goalInsideCurve ? min(want, 0.15 * pace) : max(want, turn > 0.3 ? 0.35 * pace : 0)
        }
        // up close it settles three-quarter on to the eye; in the pool it turns before it lies down
        var settleTo: Float? = nil
        if leg == .look && plan == .near { settleTo = nearYaw }
        let resting = leg == .soak || leg == .sit || leg == .lie
        if resting && settle == .none { settleTo = restYaw }
        if let target = settleTo {
            let d = wrapAngle(target - yaw)
            // Once the paws have settled, keep this heading unless a
            // stepping turn would bring the tiger closer to the target.
            if abs(d) > spotTurnFrom {
                wantYaw = target
            } else if resting {
                turned = true
            }
        }
        let dyaw = wrapAngle(wantYaw - yaw)
        let spotDyaw = settleTo != nil ? dyaw : wrapAngle(goalYaw - yaw)
        if startGait(dyaw: dyaw, spotDyaw: spotDyaw, want: &want, settling: settleTo != nil, room: room) { return }
        let turning = (leg == .walk && alarmLeft <= 0) || settleTo != nil
        // walking, it turns no tighter than a curve of radius `turnRadius` at the speed it goes, so the planted paws
        // are not swept round under it; settling on the spot keeps the old rate until turn clips with root motion exist
        let walkingTurn = leg == .walk && settleTo == nil && !goalInsideCurve
        // With curving strides, a change of heading is made by `walk.L` / `walk.R` (their paws stay planted); the
        // straight walk in between only trims the heading, slowly enough that its paws hardly slip (0.06 rad/s,
        // about 4 cm/s at the paws). Where the last curving stride would not fit in the room, it falls back to the
        // curve rule.
        let trimOnly = ImportedTiger.curveStrides && !arcBlocked
        if abs(dyaw) < ImportedTiger.curveFrom { arcBlocked = false }
        let most: Float = walkingTurn
            ? (trimOnly ? ImportedTiger.walkTrimRate : clampf(speed / (ImportedTiger.turnRadius * k), 0.12, 0.8)) : 0.8
        let wantRate = turning ? clampf(dyaw * 1.8, -most, most) : 0
        yawRate += (wantRate - yawRate) * min(1, dt * 3)
        yaw = wrapAngle(yaw + yawRate * dt)
        speed += (want - speed) * min(1, dt * 1.6)
        if !(speed >= 0) { speed = 0 }
        let dir = V3(sin(yaw), 0, cos(yaw))
        let was = pos
        // lying in the pool it settles into the soft mud of the bottom, so only its head and shoulders stay out
        let sinkTo: Float = leg == .soak && (settle == .down || settle == .hold) ? 0.3 * k : 0
        var s = sink
        s += (sinkTo - s) * min(1, dt * (sinkTo > s ? 0.8 : 1.6))
        sink = max(s, 0)
        var next = pos + dir * (speed * dt)
        next = room.fit(next, radius: radius, sink: sink)
        let g = room.ground(next.x, next.z)
        next.y = (g.isFinite ? g : 0) + radius - sink
        pos = next
        facing = dir
        vel = dt > 0 ? V3(next.x - was.x, 0, next.z - was.z) / dt : .zero
        let go = (vel.x * vel.x + vel.z * vel.z).squareRoot()
        groundGo = go.isFinite ? go : 0
        unstick(want: want, dt: dt, room: room)
    }

    /// Something holds it where it is (a trunk, the room's edge) while it means to walk: after a moment it steps
    /// aside round it by a point off to the side, and after a few such tries it gives the goal up for another.
    private func unstick(want: Float, dt: Float, room: Room) {
        guard leg == .walk, gaitMove == nil, alarmLeft <= 0, want > 0.1 * pace else {
            blockedFor = max(blockedFor - dt, 0)
            return
        }
        if groundGo < 0.3 * want {
            blockedFor += dt
        } else {
            blockedFor = max(blockedFor - 2 * dt, 0)
        }
        guard blockedFor > 0.8 else { return }
        blockedFor = 0
        detours += 1
        if detours > 3 {
            detours = 0
            plan = .patrol
            pickNext(room)
            return
        }
        let to = goal - pos
        let d = max((to.x * to.x + to.z * to.z).squareRoot(), 1e-4)
        let g = V3(to.x / d, 0, to.z / d)
        let side = V3(g.z, 0, -g.x)
        // the side point that the room leaves where it is, and the further from the trunks
        var best: V3? = nil
        var bestScore = -Float.infinity
        for sgn: Float in [1, -1] {
            let p = pos + side * (sgn * 1.2 * k) + g * (0.4 * k)
            let f = room.fit(p, radius: radius, sink: 0)
            var score = -simd_length(V3(f.x - p.x, 0, f.z - p.z)) * 10
            for t in room.landmarks(.trunk) {
                score += min(simd_length(V3(p.x - t.a.x, 0, p.z - t.a.z)) - t.radius, 2)
            }
            if score > bestScore { bestScore = score; best = V3(f.x, p.y, f.z) }
        }
        if let b = best {
            waypoints.insert(goal, at: 0)
            goal = b
            legTime = 0
        }
    }

    /// Starts a clip that carries the body when one fits what the tiger is about to do, and says whether it did:
    /// a turn on the spot (`turn.L90` ... `turn.R180`) when it stands and must face well away; `walk.start` when it
    /// stands and means to walk ahead; `walk.stop` at the start of a stride when it means to stop, timed so that it
    /// comes to rest at its goal. Without those clips in the asset it does nothing and the old steering goes on.
    private func startGait(dyaw: Float, spotDyaw: Float, want: inout Float, settling: Bool, room: Room) -> Bool {
        let still = speed < 0.12 * pace
        let free = alarmLeft <= 0
        // the stride: where the walk is in its cycle, and whether it has just begun a new one
        var strideStart = false
        if currentClip == "walk", let wc = compiled.asset.clips["walk"], wc.duration > 0 {
            let phase = clipTime.truncatingRemainder(dividingBy: wc.duration)
            // A start or curve lands at phase zero. A short approach can
            // go straight into the stopping steps without an extra stride.
            strideStart = phase == 0 || phase < lastWalkPhase
            lastWalkPhase = phase
        } else {
            lastWalkPhase = 0
        }
        // turn on the spot, only when the clip's turn brings it nearer the heading it wants (a quarter turn for more
        // than 45°, a half turn past 135°), so it never turns back and forth; what is left it walks off in a curve
        // and not straight back the way it has just turned, unless the change is big
        let reversing = sinceTurn < 4 && (spotDyaw > 0) != (lastTurnLeft) && abs(spotDyaw) < 1.2
        if still && free && abs(spotDyaw) > spotTurnFrom && (settling || leg == .walk) && !reversing {
            let left = spotDyaw > 0
            let a = abs(spotDyaw)
            // the clip whose turn lands nearest the heading it wants: 45° up to 67.5°, 90° up to 135°, then 180°
            let name = a > 2.36 ? (left ? "turn.L180" : "turn.R180")
                : (a > 1.18 || !hasQuarterTurns) ? (left ? "turn.L90" : "turn.R90") : (left ? "turn.L45" : "turn.R45")
            if hasClip(name) && clipMove(name) != nil {
                beginGait(name, rate: 1, fade: ImportedTiger.turnFade)
                lastTurnLeft = left
                return true
            }
        }
        guard leg == .walk || leg == .look || alarmLeft > 0 else { return false }
        let w = walkSpeed
        let to = goal - pos
        let d = (to.x * to.x + to.z * to.z).squareRoot()
        // start walking
        if leg == .walk && still && free && (abs(spotDyaw) <= spotTurnFrom || reversing) && want > 0.25 * pace,
           let st = clipMove("walk.start"), d > st.travel.z + 0.4 * k, curveArcFitsRoom(st, room: room) {
            let stopping = clipMove("walk.stop")?.travel.z ?? 0
            let runout = d - st.travel.z - stopping
            let launch = pace * (0.72 + 0.28 * smooth(0, 1.2 * k, runout))
            beginGait("walk.start", rate: w > 1e-4 ? clampf(launch / w, 0.3, 2) : 1, fade: 0.15)
            return true
        }
        // stop at the start of a stride, so the stop begins where the walk is
        guard currentClip == "walk", fade >= 1, speed > 0.25 * pace,
              let sp = clipMove("walk.stop"), let wc = compiled.asset.clips["walk"] else { return false }
        let stride = w * wc.duration
        // A sharp waypoint (e.g. the turn into the pool) needs the same
        // braking distance as the final destination. Finish the stride, then
        // step round in place instead of swivelling on the planted feet.
        let corner = waypoints.first.map { next in
            let out = next - goal
            return abs(wrapAngle(atan2(out.x, out.z) - yaw)) > spotTurnFrom
        } ?? false
        let arriving = leg == .walk && free && (waypoints.isEmpty || corner) && d < sp.travel.z + 0.5 * stride
        // a big change of heading is not walked round: like a real cat it stops, turns with a turn clip, and walks
        // on (a plain walk spun round that far would sweep its planted paws sideways)
        // (it stops for a turn of more than 45°; smaller changes it walks off, and the 45° turn is for when it stands)
        let bigTurn = leg == .walk && free && abs(spotDyaw) > ImportedTiger.spotTurnFrom && !reversing
            && clipMove(spotDyaw > 0 ? "turn.L90" : "turn.R90") != nil
        let halting = leg != .walk || !free || bigTurn
        guard arriving || halting else {
            // walking on: a bigger change of heading is one stride of a curving walk, at the start of a stride
            if ImportedTiger.curveStrides && strideStart && leg == .walk && free && abs(dyaw) > ImportedTiger.curveFrom {
                let name = dyaw > 0 ? "walk.L" : "walk.R"
                // a curving stride is an arc it cannot steer out of: only begin it when the whole arc stays
                // inside the room. `applyRootMotion` (and the scene's keeping-apart) fits the body to the room
                // every step, so an arc that leaves it is clamped against the wall mid-stride while the pose
                // keeps walking its curve — the planted paws then slide at the clamped-away speed. When the
                // arc does not fit, the stride is walked the ordinary way (the curve rule in `move`) instead.
                if let totals = clipMove(name), curveArcFitsRoom(totals, room: room) {
                    arcBlocked = false
                    beginGait(name, rate: w > 1e-4 ? clampf(speed / w, 0.3, 2) : 1, fade: 0)
                    return true
                }
                arcBlocked = true
            }
            return false
        }
        if strideStart && curveArcFitsRoom(sp, room: room) {
            arriveAfterStop = arriving
            beginGait("walk.stop", rate: w > 1e-4 ? clampf(speed / w, 0.3, 2) : 1, fade: 0)
            return true
        }
        // until the stride begins, it keeps its pace, so the stop starts at the speed the walk is going
        want = speed
        return false
    }

    /// Whether the circular arc of a root-motion clip (its total travel and yaw, from here at the heading it
    /// has now) stays where `room.fit` leaves it at every point along the way: the fitted point is the point
    /// itself (in X/Z) at the start, along the arc and at the end.
    private func curveArcFitsRoom(_ totals: (yaw: Float, travel: V3, duration: Float), room: Room) -> Bool {
        let totalYaw = totals.yaw
        let chord = simd_length(V3(totals.travel.x, 0, totals.travel.z))
        let cy = cos(yaw), sy = sin(yaw)
        for i in 0...8 {
            let s = Float(i) / 8
            let local: V3
            if abs(totalYaw) > 1e-4, chord > 1e-6 {
                // signed radius of the arc that starts heading +Z at the origin and ends at the clip's travel
                let r = chord / (2 * sin(totalYaw / 2))
                let phi = totalYaw * s
                local = V3(r * (1 - cos(phi)), 0, r * sin(phi))
            } else {
                local = V3(totals.travel.x * s, 0, totals.travel.z * s)
            }
            // the body's yaw rotation, as `applyRootMotion` applies it: x' = x cos + z sin, z' = -x sin + z cos
            let p = V3(pos.x + local.x * cy + local.z * sy, pos.y,
                       pos.z - local.x * sy + local.z * cy)
            let fitted = room.fit(p, radius: radius, sink: sink)
            if abs(fitted.x - p.x) > 0.0005 || abs(fitted.z - p.z) > 0.0005 { return false }
        }
        return true
    }

    private func beginGait(_ name: String, rate: Float, fade f: Float) {
        gaitMove = name
        gaitRate = rate.isFinite && rate > 0 ? rate : 1
        yawRate = 0
        play(name, fade: f)
    }

    override func clipRate(_ name: String) -> Float {
        if name == gaitMove || (name == previousClip && name.hasPrefix("walk.")) {
            if name.hasPrefix("walk.") { return gaitRate }
        }
        if name == "walk" {
            let w = walkSpeed
            // turning on the spot it steps round as fast as its shoulders swing
            // and it steps as fast as the body really goes, not as fast as it means to: held against something, its
            // paws stand still rather than walk on the spot
            let going = max(min(speed, groundGo), abs(yawRate) * 0.55 * k)
            // slowing to a stop, the stride slows with the body down to a near standstill, so the paws do not keep
            // stepping while the body has stopped
            return w > 1e-4 ? clampf(going / w, 0.02, 2.0) : 1
        }
        return super.clipRate(name)
    }

    /// The clip for what it is doing now, when that is not a rest going down, holding or coming up.
    private func pickClip(_ dt: Float) {
        if settle != .none || gaitMove != nil { return }
        var want = "idle"
        switch leg {
        case .walk:
            want = speed > 0.06 * k || abs(yawRate) > 0.25 ? "walk" : "idle"
        case .look, .stand:
            if abs(yawRate) > 0.2 {
                want = "walk"
            } else if yawning {
                want = "yawn"
                if clipDone("yawn") { yawning = false; want = "idle" }
            } else {
                want = "idle"
            }
        case .sniff:
            sniffAgain -= dt
            if currentClip == "sniff" && !clipDone("sniff") {
                want = "sniff"
            } else if sniffAgain <= 0 {
                sniffAgain = dice.range(2.6, 4.2)
                want = "sniff"
                if currentClip == "sniff" { play("idle", fade: 0.25) }
            } else {
                want = "idle"
            }
        case .soak, .sit, .lie:
            want = abs(yawRate) > 0.2 ? "walk" : "idle"
        }
        if resolveClip(want) != currentClip {
            play(want, fade: want == "walk" || currentClip == "walk" ? 0.3 : 0.35)
        }
    }

    // MARK: the head

    /// Where it looks: at you, at what alarms it, at the trunk it sniffs, or a glance about; eased in and out.
    /// Targets are world points: `ModelCreature` converts them to the model's space when the head is aimed.
    private func aimHead(_ dt: Float, _ world: World) {
        // a yawn now and then, when it stands about
        yawnIn -= dt
        if yawnIn <= 0 {
            yawnIn = dice.range(14, 34)
            if (leg == .stand || leg == .look) && gazeLeft <= 0 && alarmLeft <= 0 && hasClip("yawn") { yawning = true }
        }
        var target: V3? = nil
        var weight: Float = 0
        // looking at you
        if gazeLeft < 0 {
            gazeLeft += dt
            if gazeLeft >= 0 { gazeLeft = leg == .look && plan == .near ? holdLeft - 0.8 : dice.range(3, 6) }
        } else if gazeLeft > 0 {
            gazeLeft = max(gazeLeft - dt, 0)
            let a = eyeAt - pos
            let side = atan2(a.x, a.z)
            // it does not look back over its shoulder
            if abs(wrapAngle(side - yaw)) > 2.0 {
                gazeLeft = 0
            } else {
                target = eyeAt + V3(0.04 * sin(time * 1.3), 0, 0)
                weight = 1
            }
        }
        if target == nil, let t = passLook(dt, world) {
            target = t
            // Let the nose lead the direction of travel by a few degrees.
            // Look past the viewer briefly before returning to the trail.
            let progress = 1 - passLeft / passLen
            weight = 0.76 + 0.115 * smooth(0.12, 0.46, progress)
                - 0.15 * smooth(0.65, 1, progress)
        }
        if target == nil && leg == .sniff {
            target = sniffAt + V3(0, 0.15 * k * sin(time * 0.9), 0)
            weight = 0.9
        }
        if alarmLeft > 0 {
            target = alarmAt
            weight = 1
        }
        if target == nil && !yawning && leg != .walk && leg != .sniff {
            glanceLeft -= dt
            if glanceLeft <= 0 {
                glanceLeft = dice.range(2, 5)
                let a = yaw + dice.range(-1.1, 1.1)
                glanceAt = pos + V3(sin(a), 0, cos(a)) * (4 * k) + V3(0, dice.range(-0.2, 0.8) * k, 0)
                if dice.uni() < 0.35 { glanceAt = .zero }
            }
            if glanceAt != .zero {
                target = glanceAt
                weight = 0.7
            }
        }
        if let t = target {
            if let old = lookTarget, lookWeight > 0.05 {
                lookTarget = old + (t - old) * min(1, dt * 3)
            } else {
                lookTarget = t
            }
        }
        // Critically damped turn. Carry angular velocity through changes
        // of attention, including the moment the tiger looks back ahead.
        let rate: Float = passLeft > 0 ? 7.2 : (gazeLeft > 0 ? 4.6 : 3.6)
        let goal: Float = target == nil ? 0 : weight
        let delta = lookWeight - goal
        let speed = gazeVelocity + rate * delta
        let decay = exp(-rate * dt)
        lookWeight = clamp01(goal + (delta + speed * dt) * decay)
        gazeVelocity = (gazeVelocity - rate * speed * dt) * decay
        if target == nil && lookWeight < 0.02 {
            lookWeight = 0
            gazeVelocity = 0
            lookTarget = nil
        }
    }

    /// Walking along beside the pool and across the picture, broadside to the eye: early in that stretch it turns its
    /// face nearly to you, chin down, and as it goes by the head comes up a little before the look eases away. An
    /// alarm, a stop or leaving the water ends it; the smooth gaze easing in `aimHead` does the turning.
    private func passLook(_ dt: Float, _ world: World) -> V3? {
        let room = world.room
        var beside = false
        var across = false
        if leg == .walk && plan != .near && alarmLeft <= 0, let w = room.landmarks(.water).first {
            let ex = (pos.x - w.at.x) / (max(w.across.x, 0.3) + 1.2 * k)
            let ez = (pos.z - w.at.z) / (max(w.across.y, 0.2) + 1.0 * k)
            beside = ex * ex + ez * ez < 1
            let toEye = norm(V3(eyeAt.x - pos.x, 0, eyeAt.z - pos.z), V3(0, 0, 1))
            let f = V3(sin(yaw), 0, cos(yaw))
            // broadside: the heading nearly square to the line to the eye, and going at a walk
            across = abs(simd_dot(f, toEye)) < 0.45 && speed > 0.3 * pace
        }
        if !beside || alarmLeft > 0 || leg != .walk {
            passLeft = 0
            if !beside { passArmed = true }
            return nil
        }
        if passLeft <= 0 {
            guard passArmed && across else { return nil }
            passArmed = false
            passLen = dice.range(3.2, 5)
            passLeft = passLen
        }
        passLeft = max(passLeft - dt, 0)
        guard across else { passLeft = 0; return nil }
        // the look starts low, chin tucked, and lifts a little as it goes by
        let s = 1 - passLeft / passLen
        let dist = simd_distance(V3(eyeAt.x, 0, eyeAt.z), V3(pos.x, 0, pos.z))
        let d = dist.isFinite ? dist : 0
        let drop = (0.19 - 0.12 * smooth(0.25, 0.8, s) + 0.055 * smooth(0.8, 1, s)) * d
        return V3(eyeAt.x, eyeAt.y - drop, eyeAt.z)
    }

    /// A walking cat stabilises its gaze while its shoulders roll. Swinging the
    /// pitched neck towards the eye also rolls the skull. Undo that twist about
    /// the new sight line without changing the aim or the jaw and ear poses.
    override func posedForDraw() -> Pose {
        var pose = super.posedForDraw()
        guard lookTarget != nil, lookWeight > 0.001, let skel = compiled.asset.skeleton,
              let head = skel.index(of: "head") else { return pose }
        let rest = Pose(rest: skel).worldMatrices(skel)
        // One ear swivels back toward the trail while the eyes stay on
        // the viewer. Time it to the glance, independently of the feet.
        if passLeft > 0, let ear = skel.index(of: "ear.R") {
            let t = passLen - passLeft
            let flick = smooth(1.03, 1.16, t) * (1 - smooth(1.18, 1.52, t))
            let local = simd_conjugate(Pose.rotation(of: rest[ear]))
            let axis = local.act(norm(V3(1, 0, 0.64), V3(1, 0, 0)))
            let turn = simd_quatf(angle: -0.48 * flick, axis: axis)
            pose.joints[ear].rotation = simd_normalize(pose.joints[ear].rotation * turn)
        }
        let world = pose.worldMatrices(skel)
        let bind = Pose.rotation(of: rest[head])
        let orientation = Pose.rotation(of: world[head]) * simd_conjugate(bind)
        let forward = orientation.act(V3(0, 0, 1))
        let right = orientation.act(V3(1, 0, 0))
        let horizon = simd_cross(V3(0, 1, 0), forward)
        guard simd_length_squared(horizon) > 0.08 else { return pose }
        let roll = atan2(simd_dot(forward, simd_cross(right, horizon)), simd_dot(right, horizon))
        let axis = simd_conjugate(bind).act(V3(0, 0, 1))
        let twist = simd_quatf(angle: roll * smooth(0, 0.85, lookWeight) * 0.94, axis: axis)
        pose.joints[head].rotation = simd_normalize(pose.joints[head].rotation * twist)
        return pose
    }

    override var featureRelief: Float { 0.055 }

    // The picture and the two depth passes use different cameras. Only
    // the picture determines the projected size of the fur strokes.
    override func draw(_ pen: Pen, light: V3) {
        if !pen.isShadowMap {
            let camera = pen.cam
            let view = norm(camera.pos - pos, V3(0, 0, 1))
            sideLight = view.x * cos(yaw) - view.z * sin(yaw)
            cellAspect = camera.aspect
            // A 2 cm tuft needs a full row before it can carry a glyph.
            let rowsPerMetre = camera.focal * modelScale / camera.project(pos).z
            detail = smooth(42, 68, rowsPerMetre)
        }
        super.draw(pen, light: light)
    }

    // MARK: characters

    // An ochre undercoat, orange guard hairs and a thin line of honey at the crown.
    private static let rust = rgb(112, 38, 10)
    private static let amber = rgb(255, 103, 3)
    private static let gold = rgb(255, 197, 38)
    private static let ivory = rgb(255, 242, 202)
    private static let fur = Ramp(":;oxX%#8XM")
    private static let down = Ramp(".:;coXO8#")
    private static let muzzle = Ramp(".:oxX%M8#")
    private static let guardHair = Ramp(".,:i+x#X%M")

    override var glows: Bool { night > 0.01 }

    /// The eyeshine: a soft amber halo behind the eye cells at night, for the glow pass to blur.
    override func glow(glyph: UInt8, color: V3) -> V3 {
        guard look.eyeCells && (glyph == look.irisGlyph || glyph == look.eyeGlyph) else { return .zero }
        return ImportedTiger.shine * (ImportedTiger.shineGain * night)
    }

    /// G carries two separate tonal scales on opposite sides of the pale threshold.
    /// This preserves the relief of the cheek and shoulder through a change of light.
    private func coat(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        let p = patch.par
        if p.z < -0.5 {
            // The stroke picker expects square cells. A row here is almost
            // twice the width of a column.
            return (strokeGlyph(p.x, p.y * cellAspect), ImportedTiger.ivory)
        }
        if p.z >= 1.5 {
            return p.z < 2.5 ? (ch("V"), rgb(245, 104, 60)) : (ch("w"), rgb(68, 28, 13))
        }
        if p.z >= 0.5 {
            // A profile eye can be smaller than a single cell. Keep a glint
            // in the pupil when the surrounding iris disappears.
            if lid > 0.45 { return (ch("-"), Tiger.stripe) }
            return (look.eyeGlyph, lerp(look.irisColor, ImportedTiger.ivory, detail))
        }

        let m = maskColor(at: SIMD2(p.x, p.y))
        let l = clamp01(patch.lum)
        if m.z >= look.eyeMin {
            // G runs from the shaded lid to the lower crescent of the iris.
            if lid > 0 && m.y < lid { return (ch("-"), Tiger.stripe) }
            let u = (m.x - 0.2) / 0.19
            let v = (m.y - 0.5) / 0.48
            let radial = u * u + (v + 0.23) * (v + 0.23) * 0.75
            let amber = lerp(look.eyeColor, look.irisColor, smooth(0.19, 0.41, radial))
            return (look.irisGlyph, amber * (0.34 + 0.66 * smooth(-0.61, 0.06, v)))
        }
        if (patch.part == 3 || patch.part == 4) && patch.rim().edge && m.x <= look.stripeThreshold {
            return (ch("o"), ImportedTiger.gold)
        }
        if m.x > look.stripeThreshold {
            let gain = look.stripeFillGain * (0.7 + 0.6 * l)
            return (look.fill.glyph(0.6 + 0.4 * l), Tiger.stripe * gain)
        }

        if m.z > 0.53 { return (ch("#"), rgb(241, 76, 35)) }
        let pale = m.y > look.paleThreshold
        let relief = clamp01((m.y - (pale ? 0.57 : 0.02)) / 0.41)
        let face = patch.part == 1 || patch.part == 2
        // Both scales travel with the mesh. Break the colour into short
        // strokes while the denser rows follow the smoothed light.
        let tuft = (clamp01(m.x / 0.30) - 0.5) * detail
        var key: Float = 0
        if patch.part >= 5 && patch.part <= 8 {
            key = (patch.part % 2 == 1 ? sideLight : -sideLight) * 0.14
        }
        let light = clamp01(0.78 * relief + 0.51 * l - 0.055 + 0.55 * tuft + key)
        let ink: V3
        let mark: UInt8
        if pale {
            let wash = face ? 0.12 + 0.91 * light : light
            ink = lerp(rgb(126, 74, 38), ImportedTiger.ivory, smooth(0.21, 0.84, wash))
            if face {
                let hairs = 0.10 + 0.85 * wash + 0.24 * tuft
                mark = ImportedTiger.muzzle.glyph(lerp(max(l, 0.7), hairs, detail))
            } else {
                mark = ImportedTiger.down.glyph(0.21 + 0.63 * l + 0.15 * relief + key * detail)
            }
        } else {
            let sun = smooth(0.56, 0.99, light)
            let copper = lerp(ImportedTiger.rust, ImportedTiger.amber, smooth(0.24, 0.68, light))
            ink = lerp(copper, ImportedTiger.gold, sun)
            if (face && detail > 0.5) || abs(tuft) > 0.407 {
                mark = ImportedTiger.guardHair.glyph(0.24 + 0.58 * light + 0.23 * tuft)
            } else {
                mark = ImportedTiger.fur.glyph(0.14 + 0.78 * l + 0.12 * relief + key * detail)
            }
        }
        if !pale && !face, let rim = modelRim(patch, lum: l, gap: look.partGap * size, below: look.rimBelow) {
            return (rim, ink)
        }
        return (mark, ink)
    }

    override func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        var out = coat(patch)
        guard night > 0.01 else { return out }
        // at night the fur cools and darkens; the eyes keep their shine
        if patch.par.z >= 0.5 && patch.par.z <= 1.5 { return out }
        if look.eyeCells && out.glyph == look.irisGlyph { return out }
        let c = out.color
        let lum = simd_dot(c, V3(0.3, 0.59, 0.11))
        let cool = V3(0.6, 0.7, 1.0) * lum
        return (out.glyph, lerp(c, cool, 0.4 * night) * (1 - 0.1 * night))
    }
}
