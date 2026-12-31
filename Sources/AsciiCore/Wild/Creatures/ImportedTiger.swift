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
    private enum Plan { case patrol, sniff, pool, out, near, rest }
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
    /// how often in a row it has found no place in the pool where the picture shows it, and how much of it the picture
    /// cuts off at the one it goes to for want of a better
    private var poolMisses = 0
    private var poolCut: Float = 0
    /// picks since it last came up close to the eye
    private var sinceNear = 2
    /// the heading it stands at up close: three-quarter on to the eye
    private var nearYaw: Float = 0
    /// the heading it turns to before it lies down, sits or sniffs
    private var restYaw: Float = 0
    private var turned = false
    /// the rest it is walking to a better place for, and how long it holds it there
    private var restNext: (leg: Leg, hold: Float) = (.sit, 0)
    /// how often in a row that place was still up the slope behind the bed
    private var farRests = 0
    /// it stopped on its way: from here its strides no longer end at its goal
    private var strayed = false
    /// how often it has stopped on its way to where it is going now
    private var strays = 0
    /// the last few places it stood at, the latest last: it looks for others before it goes back to them
    private var been: [V3] = []
    /// points of its skin in the poses it holds, for `cut`
    private var outlines: [String: Outline] = [:]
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
    /// where it was when the last step began: from there to here is the way it really made, after the scene has
    /// kept it apart from the others
    private var stepFrom: V3? = nil
    /// how much of the last step's pace along its heading was taken away from it, metres a second
    private var heldBack: Float = 0
    /// it slows to a stand without `walk.stop`, whose steps have no room here or are held, and only then goes on
    private var slowing = false
    /// the others that walk, where they were when this step began
    private var walkers: [Body] = []
    /// how fast its pace follows the one it means to have, shares a second
    static let paceRate: Float = 1.6
    /// side steps taken round something in the way on this leg of its walk; past a few it gives the goal up
    private var detours = 0
    /// the last curving stride it wanted did not fit in the room, so it turns the old way (the curve rule) for now
    private var arcBlocked = false
    /// the way the last turn on the spot went, and the seconds since it began
    private var lastTurnLeft = false
    private var sinceTurn: Float = 100
    private var motionElapsed: Float = 0

    // the head: where it looks, and for how long
    private var gazeLeft: Float = 0
    private var gazeIn: Float = 30
    private var glanceLeft: Float = 0
    private var glanceAt = V3.zero
    private var alarmLeft: Float = 0
    private var alarmAt = V3.zero
    private var alarmId = -1
    private var alarmFor: Float = 0
    private var reactedAt = V3.zero
    /// the callers it has got used to: seconds of quiet it still wants from each before that one stops it again
    private var used: [Int: Float] = [:]
    /// seconds before it lets anyone at all stop it again
    private var heedIn: Float = 0
    /// 0...1, how used to alarms it is by now: the more often it is called at, the shorter it looks
    private var habit: Float = 0
    /// seconds since it last walked
    private var restedFor: Float = 0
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
    /// the trunks it keeps clear of, none where the place does not say what its picture shows
    private var trunks: [Landmark] = []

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

    /// `modelScale`, without a copy of the species each time: its plans ask for it a million times a second
    private var k: Float { (size.isFinite && size > 0 ? size : ImportedTiger.usual) / ImportedTiger.usual }
    private static let usual = tigerSpecies.size

    /// the least turn, in radians, that it makes with a turn clip on the spot: past 45° a quarter turn brings it nearer
    static let spotTurnFrom: Float = 0.8
    /// with the 45° turn clips, the least turn made on the spot: past 22.5° a 45° turn brings it nearer
    static let spotTurnFromWithQuarter: Float = 0.4
    /// the angles it can turn by on the spot, in degrees, the least first
    private lazy var spotTurns = [45, 90, 135, 180].filter { hasClip("turn.L\($0)") && hasClip("turn.R\($0)") }
    /// `rootMotionClip` samples the whole clip on every call; the tiger asks for the same few clips every step, so
    /// their totals are kept here, for the size it has now
    private var clipMoves: [String: (yaw: Float, travel: V3, duration: Float)?] = [:]
    private var clipScale: Float = 0
    private func clipMove(_ name: String) -> (yaw: Float, travel: V3, duration: Float)? {
        if clipScale != modelScale {
            clipMoves = [:]
            clipScale = modelScale
        }
        if let known = clipMoves[name] { return known }
        let m = rootMotionClip(name)
        clipMoves[name] = .some(m)
        return m
    }
    private var spotTurnFrom: Float {
        spotTurns.first == 45 ? ImportedTiger.spotTurnFromWithQuarter : ImportedTiger.spotTurnFrom
    }
    /// It can come to a stand on every step, not only at the end of a whole stride.
    private var stopsOnEveryStep: Bool { hasClip("walk.stop.half") }
    /// just after a turn on the spot it does not turn back the other way by less than this
    static let turnBackFrom: Float = 1.2
    /// where its paws stand from its middle, to its left and forward
    static let paws = [SIMD2<Float>(0.155, 0.3), SIMD2(-0.155, 0.3), SIMD2(0.155, -0.79), SIMD2(-0.155, -0.79)]
    /// the change of heading, in radians, past which a walking stride curves with `walk.L` / `walk.R` (30° each)
    static let curveFrom: Float = 0.3
    /// how fast the straight walk may trim its heading between curving strides, radians a second
    static let walkTrimRate: Float = 0.06
    /// On: a walking tiger turns with `walk.L` / `walk.R` strides, but only when the stride's whole arc fits
    /// inside the room (`curveArcFitsRoom`); an arc the room would clamp mid-stride slides its planted paws,
    /// so those strides are walked the ordinary way instead.
    static let curveStrides = true
    /// the cross-fade into a turn on the spot, above the legs: as long as `TigerBalance` takes to bring the tail along
    static let turnFade: Float = 0.46
    /// the tightest curve it walks round, in metres at its own size
    static let turnRadius: Float = 1.1
    /// how far behind the start of the bed it still sits or lies down, in metres at its own size
    static let restBack: Float = 1.3
    /// how far the water takes it below the floor of the pool as it soaks, in metres at its own size
    static let soakSink: Float = 0.12
    /// the pupil around the catchlight, near black with a touch of warmth
    static let pupil = rgb(14, 9, 6)
    /// the eye round the pupil: honey gold against a dark lid
    static let iris = rgb(255, 213, 78)
    /// the eyeshine at night: an amber halo behind the eye, given to the glow pass, not to the glyphs
    static let shine = rgb(255, 170, 50)
    /// how strong the halo is at full night
    static let shineGain: Float = 8

    required init(_ birth: Birth) {
        // from its own dice at birth: an id is the same in every scene, and would open every scene alike
        var born = birth.dice
        dice = RNG(born.next() ^ 0x71_6E5E)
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
        // a big cat's head: heavy, and never over its back
        lookReach = SIMD2(1.25, 0.9)
        lookPace = (3, 15)

        let room = birth.world.room
        let f = facing
        yaw = atan2(f.x, f.z)
        gazeIn = dice.range(12, 26)
        yawnIn = dice.range(8, 30)
        pace = dice.range(0.55, 0.7) * k
        eyeAt = room.eye
        trunks = room.view == nil ? [] : room.landmarks(.trunk)
        goal = patrolPoint(room).goal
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
        trunks = room.view == nil ? [] : room.landmarks(.trunk)
        if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite && yaw.isFinite && speed.isFinite) {
            let p = room.stand(room.eye)
            pos = V3(p.x, room.ground(p.x, p.z) + radius - sink, p.z)
            yaw = .pi / 2
            yawRate = 0
            speed = 0
        }
        if h > 0 {
            let went = (pos - (stepFrom ?? pos)) / h
            let lost = (vel.x - went.x) * sin(yaw) + (vel.z - went.z) * cos(yaw)
            heldBack = stepFrom != nil && lost.isFinite ? max(lost, 0) : 0
            stepFrom = pos
        }
        walkers = world.bodies.filter { $0.onGround && $0.id != myId }
        react(world, h)
        restedFor = speed > 0.5 * pace ? 0 : restedFor + h
        if gaitMove == nil { think(h, world) }
        move(h, world)
        pickClip(h)
        // Retime the pose and the matching root travel together.
        motionElapsed += h
        let duration = compiled.asset.clips[currentClip]?.duration ?? 0
        let offset = TigerBalance.timingOffset(currentClip, elapsed: motionElapsed, duration: duration)
        let previous = TigerBalance.timingOffset(currentClip, elapsed: motionElapsed - h, duration: duration)
        advanceClips(h + (offset - previous))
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
        followLook(h)
        // Blink with a quicker downstroke. Separate the eyes from the gait
        // clock and the behaviour RNG so a blink never changes the patrol.
        let cycle = (time + Float(myId % 7) * 0.31).truncatingRemainder(dividingBy: 13.7)
        let beat = cycle < 8 ? cycle - 6.75 : cycle - 12.3
        lid = smooth(0, 0.075, beat) * (1 - smooth(0.105, 0.25, beat))
        // At night the iris dims a little. The glow pass adds the halo behind it.
        look.irisColor = ImportedTiger.iris * (1 - 0.25 * night)
        look.eyeColor = ImportedTiger.pupil
    }

    /// Anything alarmed near it: it stops and looks up at it, once, then goes on with what it was at. It gets used to
    /// a caller: one that calls on does not stop it again until it has been quiet for a while. And it gets used to
    /// alarms: each look is shorter than the one before, unless it has had some minutes of peace.
    private func react(_ world: World, _ dt: Float) {
        let went = simd_distance(pos, reactedAt)
        reactedAt = pos
        habit = max(habit - dt / 150, 0)
        if alarmLeft > 0 {
            alarmFor += dt
            // a walking tiger takes some seconds to come to a stand, and has its look then
            let braking = leg == .walk && (gaitMove != nil || went > 0.05 * k * dt) && alarmFor < 8
            if !braking { alarmLeft = max(alarmLeft - dt, 0) }
        } else {
            heedIn = max(heedIn - dt, 0)
        }
        var fresh: Body? = nil
        for b in world.bodies where b.id != myId {
            if b.id == alarmId && alarmLeft > 0 { alarmAt = b.pos }
            let d = simd_distance(b.pos, pos)
            let calls = b.alarm > 0.5 && d < 10 * k
            if let left = used[b.id] {
                if !calls { used[b.id] = left > dt ? left - dt : nil }
            } else if calls && alarmLeft <= 0 && heedIn <= 0 {
                if let f = fresh, simd_distance(f.pos, pos) <= d { continue }
                fresh = b
            }
        }
        guard let b = fresh else { return }
        alarmLeft = dice.range(6, 9) - 4 * habit
        // on its way off from the eye it only glances up
        if leg == .walk && away(yaw, world.room) > 0.3 { alarmLeft = max(0.5 * alarmLeft, 2.5) }
        habit = min(habit + 0.4, 1)
        alarmFor = 0
        alarmAt = b.pos
        alarmId = b.id
        used[b.id] = dice.range(8, 14)
        heedIn = 8
        if (leg == .sit || leg == .lie) && settle == .none {
            // not down yet: it stays up for this, and finds something else to do after it
            leg = .look
            goal = pos
            holdLeft = alarmLeft
        }
    }

    private func think(_ dt: Float, _ world: World) {
        let room = world.room
        // the time it stands and looks at an alarm is not time it failed to get there in
        if alarmLeft <= 0 { legTime += dt }
        switch leg {
        case .walk:
            if alarmLeft > 0 {
                strayed = true
            } else if strayed && !slowing {
                strayed = false
                if speed < 0.12 * pace { resume(room) }
            }
            let to = goal - pos
            let d = (to.x * to.x + to.z * to.z).squareRoot()
            if slowing {
                break
            } else if d < 0.3 * k {
                reachGoal(world)
            } else if legTime > 30 {
                // it could not get there: give it up and do something else
                plan = .patrol
                pickNext(room)
            } else if world.scene != .stage {
                gazeIn -= dt
                if gazeIn <= 0 && speed > 0.3 * pace && alarmLeft <= 0 && plan == .patrol && canStopHere(room) {
                    // it stops in its tracks and looks at you
                    leg = .look
                    holdLeft = dice.range(3.5, 6)
                    gazeLeft = holdLeft - dice.range(0.3, 1) + (clipMove("walk.stop")?.duration ?? 0)
                    gazeIn = dice.range(30, 70)
                }
            }
        case .look:
            // its look begins when it has come to a stand
            if currentClip == "walk" { break }
            holdLeft -= dt
            if holdLeft <= 0 {
                if plan == .near {
                    // done looking at you from close by: off about its business
                    plan = .out
                    pickNext(room)
                } else {
                    leg = .walk
                    legTime = 0
                    // where it looked up it may be there already: it does not turn round for a goal under its feet
                    strayed = simd_length(V3(goal.x - pos.x, 0, goal.z - pos.z)) >= 0.4 * k
                    if !strayed { reachGoal(world) }
                }
            }
        case .stand, .sniff:
            // the time it looks at an alarm is not time it sniffs in
            if leg == .sniff && (!turned || alarmLeft > 0) { break }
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
            // from a step aside its strides no longer end at the goal
            if detours > 0 { strayed = true }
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
            // nose to the bark from where it really stands
            restYaw = atan2(lastTrunk.x - pos.x, lastTrunk.z - pos.z)
            let there = afterTurns(at: pos, from: yaw, to: restYaw)
            if cut("sniff", at: there.at, yaw: there.yaw, room) > 0 {
                // it came to a stand where the picture would cut off its head: on, and to a trunk again soon
                sinceSniff = 2
                pickNext(room)
                return
            }
            leg = .sniff
            turned = false
            holdLeft = dice.range(6, 10)
            sniffAgain = 0
        case .near:
            let there = afterTurns(at: pos, from: yaw, to: nearYaw)
            if cut("idle", at: there.at, yaw: there.yaw, room) > 0 {
                sinceNear = 5
                pickNext(room)
                return
            }
            // close to the eye, three-quarter on: it stops and looks at you
            leg = .look
            holdLeft = dice.range(9, 13)
            gazeLeft = -dice.range(0.8, 1.6)
        case .pool:
            let lie = restHeading("soak.idle", room)
            if room.view != nil, let w = room.landmarks(.water).first,
               lie.cut > poolCut || room.ground(lie.at.x, lie.at.z) > w.at.y - min(0.1 * k, 0.15) {
                // it was held up short of the water, or where the picture would cut it off: on, and back here soon
                sincePool = 3
                pickNext(room)
                return
            }
            leg = .soak
            settle = .none
            turned = false
            holdLeft = dice.range(18, 32)
            if dice.uni() < 0.8 { gazeLeft = -dice.range(5, 9) }
            restYaw = lie.yaw
        case .rest:
            if alarmLeft > 0 {
                // it looks at what calls first, then lies down
                leg = .look
                holdLeft = alarmLeft
                goal = pos
                return
            }
            rest(restNext.leg, restNext.hold, room)
        }
    }

    /// The next thing it does, never quite the last one again.
    private func pickNext(_ room: Room) {
        legTime = 0
        strays = 0
        settle = .none
        yawning = false
        let water = room.landmarks(.water).first
        let trunks = room.landmarks(.scratch)
        sinceSniff += 1
        sincePool += 1
        sinceNear += 1
        remember()
        if sinceNear >= 7, let hero = room.lookoutHero, dice.uni() < 0.45 {
            goNear(hero, room)
            return
        }
        var tries = 0, least: Float = 0
        while tries < 6 {
            tries += 1
            let r = dice.range(least, 1)
            if r < 0.12, let w = water, sincePool >= 2, goPool(w, room) { return }
            if r < 0.54, sinceSniff >= 2, let t = pickTrunk(trunks) {
                // the same trunk again only when it has not been at one for a while
                if goSniff(t, room) || trunks.contains(where: { $0.at != t.at && ($0.at != lastTrunk || sinceSniff >= 5) && goSniff($0, room) }) {
                    return
                }
            }
            // no trunk or water for it now: it walks on, or something else
            if r < 0.54 {
                if dice.uni() < 0.4 { break }
                least = 0.54
                continue
            }
            // one rest after another, but not for ever: it has lain about long enough. Nor does it lie down to an alarm
            if restedFor > 36 || alarmLeft > 0 { break }
            if r < 0.63 && lastRest != .sit {
                rest(.sit, dice.range(8, 15), room)
                return
            }
            if r < 0.71 && lastRest != .lie {
                rest(.lie, dice.range(10, 18), room)
                return
            }
            if r < 0.8 && lastRest != .stand && away(yaw, room) < 0.2 && !isFarBack(pos, room)
                && cut("idle", at: pos, yaw: yaw, room) == 0 {
                rest(.stand, dice.range(3, 7), room)
                return
            }
            if r >= 0.8 { break }
        }
        // just come to a stand where it shows well, it looks about for a while before it walks on
        if leg == .walk && speed < 0.12 * pace && alarmLeft <= 0 && away(yaw, room) < 0.2 && !isFarBack(pos, room)
            && cut("idle", at: pos, yaw: yaw, room) == 0 && slope(at: pos, yaw: yaw, room) < 0.05 {
            rest(.stand, dice.range(5, 12), room)
            return
        }
        let on = patrolPoint(room)
        if !on.good && alarmLeft <= 0 && (restedFor < 8 || room.view == nil) && cut("idle", at: pos, yaw: yaw, room) == 0 {
            // no walk from here is worth it: it stays for a while
            let l: Leg = lastRest != .stand && away(yaw, room) < 0.2 && dice.uni() < 0.6 ? .stand : lastRest == .sit ? .lie : .sit
            rest(l, l == .stand ? dice.range(4, 10) : dice.range(8, 16), room)
            return
        }
        plan = .patrol
        leg = .walk
        waypoints = []
        goal = on.goal
        pace = easyPace(0.55 ... 0.72, room)
    }

    /// A stroll to its goal; brisker when it goes off from the eye, so that it does not show its back for long.
    private func easyPace(_ range: ClosedRange<Float>, _ room: Room) -> Float {
        let off = away(atan2(goal.x - pos.x, goal.z - pos.z), room)
        return dice.range(range.lowerBound, range.upperBound) * (1 + 0.85 * smooth(0, 0.3, off)) * k
    }

    private func rest(_ l: Leg, _ hold: Float, _ room: Room) {
        leg = l
        if l != .stand {
            let here = restHeading(holdClip, room)
            let wet = room.landmarks(.water).contains { room.ground(here.at.x, here.at.z) < $0.at.y && $0.spread(here.at.x, here.at.z) < 1 }
            let far = isFarBack(here.at, room)
            if far && plan == .rest && farRests < 1 {
                // one walk has not brought it out of there: on, and it lies down another time
                farRests += 1
                plan = .patrol
                pickNext(room)
                return
            }
            if here.cut > 0 || wet || far, plan != .rest, room.view != nil {
                // the picture would cut it off here, or it stands in the pool: it goes and rests at a better place
                restNext = (l, hold)
                plan = .rest
                leg = .walk
                waypoints = []
                goal = patrolPoint(room, rest: l == .sit ? "sit.idle" : "lie.idle").goal
                pace = easyPace(0.5 ... 0.62, room)
                return
            }
            restYaw = here.yaw
            farRests = 0
        }
        plan = .patrol
        turned = false
        lastRest = l
        holdLeft = hold
        settle = .none
        if dice.uni() < 0.5 { gazeLeft = -dice.range(1.5, 4) }
    }

    /// Whether a place is up the slope behind the bed: the picture shows hardly any ground there, and an animal that
    /// settles on it floats in the dark.
    private func isFarBack(_ p: V3, _ room: Room) -> Bool {
        guard room.view != nil, let start = room.landmarks(.start(.ground)).first?.at else { return false }
        return p.z < start.z - ImportedTiger.restBack * k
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

    /// To a trunk, to stand on the side of it where the picture shows its whole head; false when there is none.
    private func goSniff(_ t: Landmark, _ room: Room) -> Bool {
        let r = max(t.across.x, 0.1)
        let base = V3(t.at.x, room.ground(t.at.x, t.at.z), t.at.z)
        var best: (goal: V3, out: V3)?
        var bestScore: Float = -10
        // its strides are of one length, so few of these places are ones it can come to a stand at
        for i in 0..<48 {
            let a = (Float(i) + dice.uni()) * TAU / 48
            for gap: Float in [1, 1.1, 1.2, 1.3] {
                let to = walk(from: pos, yaw, to: base + V3(sin(a), 0, cos(a)) * (r + gap * k), room)
                let heading = atan2(base.x - to.end.x, base.z - to.end.z), way = simd_distance(pos, to.end) / k
                let there = afterTurns(at: to.end, from: to.yaw, to: heading)
                let off = V3(there.at.x - base.x, 0, there.at.z - base.z), out = norm(off, V3(0, 0, 1))
                // near enough to the bark to sniff at it but not in it, and not with its back to the eye; it walks off
                // from the eye to one only when it has not been at a trunk for long
                let left = (simd_length(off) - r) / k - 1
                guard room.view == nil || left > -0.1 && left < 0.45 && away(there.yaw, room, at: there.at) < 0.35
                    && to.back < 0.5 + 0.1 * Float(sinceSniff) else { continue }
                // no other trunk in its way, nor its own through it
                guard !to.dithers, to.swing <= 0, to.crowd <= 0 || crowd(from: to.end, yaw: to.yaw, nose: 0.6) <= 0,
                      there.swing <= 0, crowd(from: there.at, yaw: there.yaw, nose: 0.6) <= 0 else { continue }
                let score = -3 * abs(left) - 6 * abs(room.ground(to.end.x, to.end.z) - base.y)
                    - 3 * away(there.yaw, room, at: there.at) - 0.1 * beenAt(there.at) - way * (0.15 + 2 * to.back) - abs(wrapAngle(to.yaw - heading))
                    - 12 * slope(at: there.at, yaw: there.yaw, room) - 6 * slope(at: to.end, yaw: to.yaw, room)
                guard score > bestScore else { continue }
                if cut("sniff", at: there.at, yaw: there.yaw, room) <= 0
                    && cut("idle", at: to.end, yaw: to.yaw, room, margin: false) <= 0 {
                    bestScore = score
                    best = (to.goal, out)
                }
            }
        }
        guard let to = best else { return false }
        sinceSniff = 0
        lastTrunk = t.at
        goal = to.goal
        restYaw = atan2(-to.out.x, -to.out.z)
        sniffAt = base + V3(0, 0.45 * k, 0) + to.out * r
        plan = .sniff
        leg = .walk
        waypoints = []
        pace = easyPace(0.5 ... 0.62, room)
        return true
    }

    /// Into the water off the bank, to where the picture shows its face and front paws when it lies there; false when
    /// its strides take it to no such place from here.
    private func goPool(_ w: Landmark, _ room: Room) -> Bool {
        let hx = max(w.across.x, 0.3), hz = max(w.across.y, 0.2)
        var best: [V3] = [], spare: [V3] = []
        var bestScore = -Float.greatestFiniteMagnitude, spareScore = bestScore, spareCut: Float = 0
        let bank = w.at.z - hz
        for i in 0..<200 {
            // straight there or, when that brings it to no such place, by a stop on the bank
            var first = Way(goal: pos, end: pos, yaw: yaw)
            if i >= 80 {
                if !best.isEmpty { break }
                first = walk(from: pos, yaw, to: room.stand(V3(dice.range(-1, 1) * room.halfWidth(bank), 0, bank - dice.range(0, 1) * k),
                                                            radius: radius + 0.1), room)
                if first.back > 0.5 || first.crowd > 0 || cut("idle", at: first.end, yaw: first.yaw, room, margin: false) > 0 { continue }
            }
            // most of them near the bank: further in, the bottom of the picture cuts off its paws
            let deep = dice.uni()
            let p = V3(w.at.x + dice.range(-0.9, 0.9) * min(hx, room.halfWidth(w.at.z)), 0,
                       w.at.z + (0.95 * deep * deep * deep - 0.85) * hz)
            let to = walk(from: first.end, first.yaw, to: p, room)
            let lie = restHeading("soak.idle", room, at: to.end, from: to.yaw), q = lie.at
            // the water reaches its flanks there, and its rump is off the bank
            let ex = (q.x - w.at.x) / hx, ez = (q.z - w.at.z) / hz
            // no further in than it takes: from the middle its shortest walk out goes straight away from the eye
            var score = -4 * max(ex * ex + ez * ez - 0.8, 0) - 0.3 * simd_distance(first.end, q) / k
                - 5 * max(q.z - bank, 0) / k - 0.1 * (beenAt(q) + (i >= 80 ? beenAt(first.end) : 0)) + dice.range(0, 0.5)
            if score <= bestScore || room.view != nil && room.ground(q.x, q.z) > w.at.y - min(0.15 * k, 0.2) { continue }
            if to.crowd > 0 || to.dithers || first.dithers { score -= 4 }
            if poolMisses >= 5 && score - 20 * lie.cut > spareScore {
                spareScore = score - 20 * lie.cut
                spareCut = lie.cut
                spare = i < 80 ? [to.goal] : [first.goal, to.goal]
            }
            if score > bestScore && lie.cut <= 0 && cut("idle", at: to.end, yaw: to.yaw, room, margin: false) <= 0 {
                bestScore = score
                best = i < 80 ? [to.goal] : [first.goal, to.goal]
            }
        }
        // too big for the picture to show it whole in the pool, it soaks where that cuts off least of it
        poolCut = best.isEmpty ? spareCut + 0.05 : 0
        poolMisses = best.isEmpty ? poolMisses + 1 : 0
        if best.isEmpty { best = spare }
        guard let next = best.first else { return false }
        sincePool = 0
        goal = next
        waypoints = Array(best.dropFirst())
        plan = .pool
        leg = .walk
        pace = easyPace(0.45 ... 0.55, room)
        return true
    }

    /// Up close to the eye at the hero's lookout, coming on three-quarter: the moment where it fills half the
    /// picture and looks at you.
    private func goNear(_ hero: Landmark, _ room: Room) {
        sinceNear = 0
        let toEye = norm(V3(room.eye.x - hero.at.x, 0, room.eye.z - hero.at.z), V3(0, 0, 1))
        var bestScore = -Float.greatestFiniteMagnitude
        goal = room.stand(hero.at, radius: radius)
        waypoints = []
        nearYaw = atan2(toEye.x, toEye.z)
        for side: Float in [1, -1] {
            // its heading at the spot, about 45 degrees off the line to the eye, from this side towards the other
            let dir = norm(V3(-side, 0, 0) * 0.72 + toEye * 0.62, V3(-side, 0, 0))
            let want = atan2(dir.x, dir.z)
            for i in 0..<7 {
                let spot = room.stand(V3(hero.at.x + (0.15 - 0.3 * Float(i)) * k, 0, hero.at.z), radius: radius)
                // straight there if that brings it on three-quarter, or by a point behind the spot, a start and a stop away
                for by in [false, true] {
                    var first = Way(goal: pos, end: pos, yaw: yaw)
                    var score = -0.15 * Float(i) + dice.range(0, 0.4)
                    if by {
                        first = walk(from: pos, yaw, to: room.stand(spot - dir * (1.7 * k), radius: radius), room)
                        score -= 0.6 + 4 * cut("idle", at: first.end, yaw: first.yaw, room) + 8 * first.back + 20 * first.crowd
                            + 0.4 * beenAt(first.end)
                    }
                    let to = walk(from: first.end, first.yaw, to: spot, room)
                    let there = afterTurns(at: to.end, from: to.yaw, to: want)
                    score -= 4 * simd_length(V3(there.at.x - spot.x, 0, there.at.z - spot.z)) / k + 0.4 * beenAt(there.at)
                        + 8 * to.back + 20 * to.crowd + (to.dithers || first.dithers ? 4 : 0) + 2 * abs(wrapAngle(to.yaw - want)) + 8 * cut("idle", at: there.at, yaw: there.yaw, room)
                        + 8 * cut("idle", at: to.end, yaw: to.yaw, room, margin: false)
                    if score > bestScore {
                        bestScore = score
                        goal = by ? first.goal : to.goal
                        waypoints = by ? [to.goal] : []
                        nearYaw = want
                    }
                }
            }
        }
        plan = .near
        leg = .walk
        pace = easyPace(0.5 ... 0.6, room)
    }

    /// Somewhere along the bed ahead of the trees, where the picture shows all of it when it stops there; with `rest`,
    /// also when it turns to rest in that pose. `good` when it is a walk worth making: more than a start and a stop, and
    /// not up and down between the same two places.
    private func patrolPoint(_ room: Room, rest: String? = nil) -> (goal: V3, good: Bool) {
        remember()
        let start = room.landmarks(.start(.ground)).first?.at ?? room.stand(room.eye)
        let floor = room.ground(start.x, start.z)
        if room.view != nil {
            // to rest, well within the part of the bed it may lie down on
            let back = rest == nil ? 1.6 : ImportedTiger.restBack - 0.2
            return patrolInView(room, floor: floor, bed: start.z - back * k ... start.z + 1.2 * k, rest: rest)
        }
        let stage = room.depth.upperBound - room.depth.lowerBound < 5
        let water = room.landmarks(.water).first
        var best = start
        var bestScore = -Float.greatestFiniteMagnitude
        let other: Float = pos.x > start.x ? -1 : 1
        for _ in 0..<60 {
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
            // nor where somebody stands
            if isTaken(p, heading: atan2(p.x - pos.x, p.z - pos.z), room: room) { score -= 4 }
            let dx = abs(p.x - pos.x), dz = abs(p.z - pos.z)
            score += min(dx, 2.6 * k) - 0.8 * dz + dice.range(0, 0.6)
            if score > bestScore { bestScore = score; best = p }
        }
        // in a picture too narrow for a start and a stop it would only turn round and round
        let least = (clipMove("walk.start")?.travel.z ?? 0) + (clipMove("walk.stop")?.travel.z ?? 0)
        return (best, stage || simd_length(V3(best.x - pos.x, 0, best.z - pos.z)) > 0.75 * least)
    }

    /// The same where the picture is known: of the walks that its turns and steps can make from here, the one that
    /// shows it best.
    private func patrolInView(_ room: Room, floor: Float, bed: ClosedRange<Float>, rest: String?) -> (goal: V3, good: Bool) {
        var best = pos
        var bestScore = -Float.greatestFiniteMagnitude
        let water = room.landmarks(.water).first
        var ways: [(score: Float, to: Way)] = []
        for i in 0..<120 {
            let to = way(i, from: pos, yaw, bend: dice.range(-0.38, 0.38), room), p = to.end
            // some steps of its walk between the start and the stop, and no long turn for it
            var score = [-9, 0, 1.2, 2, 2.4][min(to.steps, 4)] - 1.4 * to.turned + dice.range(0, 2.5)
            // keep to the bed, or wade through the edge of the pool but not to rest, and not where somebody stands
            let high = room.ground(p.x, p.z) - floor, wades = water.map { $0.at.y > room.ground(p.x, p.z) } ?? false
            score -= high > 0 ? 6 * high : wades ? (rest == nil ? 2.5 : 12) : -6 * high
            if isTaken(p, heading: to.yaw, room: room) { score -= 4 }
            score -= beenAt(p) + 8 * max(bed.lowerBound - p.z, p.z - bed.upperBound, 0) / k
            if to.dithers { score -= 8 }
            // side on or coming nearer rather than walking off, clear of the trunks, and whole in the picture where it
            // stops: the end of its tail may go out for the sake of a longer walk, its head never
            score -= 18 * to.back + 40 * slope(at: p, yaw: to.yaw, room) + (to.crowd > 0 ? 4 + 40 * to.crowd : 0)
            ways.append((score, to))
        }
        // what is left to look at takes longer and only counts against a walk: the best of them first, till none can win.
        for (first, to) in ways.sorted(by: { $0.score > $1.score }) {
            if first <= bestScore { break }
            var score = first
            let p = to.end
            score -= 40 * cut("idle", at: p, yaw: to.yaw, room, margin: false, body: 0.15)
            if score <= bestScore { continue }
            if let c = rest {
                score -= 40 * restHeading(c, room, at: p, from: to.yaw).cut
            } else if cut("idle", at: p, yaw: to.yaw, room) > 0 {
                // rather where it can stand and look about than where it only turns round
                score -= 1.5
            }
            if score <= bestScore { continue }
            // and where it can walk on from
            score += min(onward(from: p, to.yaw, room), 0)
            if score > bestScore {
                bestScore = score
                best = to.goal
            }
        }
        return (best, bestScore > -6)
    }

    /// The `i`th of the walks it can make from a place: a turn on the spot, all the way round by eighths, and then none
    /// to four steps between the start and the stop, `bend` off that heading.
    private func way(_ i: Int, from p: V3, _ yaw: Float, bend: Float, _ room: Room) -> Way {
        let there = afterTurns(at: p, from: yaw, to: wrapAngle(yaw + Float(i % 8) * .pi / 4))
        let step = walkSpeed * (compiled.asset.clips["walk"]?.duration ?? 1) / 2
        let far = (clipMove("walk.start")?.travel.z ?? 0) + (clipMove("walk.stop")?.travel.z ?? 0) + Float(i / 8 % 5) * step
        let to = there.at + V3(sin(there.yaw + bend), 0, cos(there.yaw + bend)) * far
        return walk(from: p, yaw, to: room.stand(to, radius: radius + 0.1), room)
    }

    /// How well it can walk on from a place where it stands like that: below 0 when each walk of a step or two from
    /// there takes it out of the picture, up the slope, into a trunk or away with its back to the eye.
    private func onward(from p: V3, _ yaw: Float, _ room: Room) -> Float {
        var best = -Float.greatestFiniteMagnitude
        for i in 8..<24 where best < 0 {
            let to = way(i, from: p, yaw, bend: 0, room)
            // and not only back to here
            let score = 1 - 8 * max(1 - simd_length(V3(to.end.x - pos.x, 0, to.end.z - pos.z)) / (0.9 * k), 0) - 18 * to.back - 40 * slope(at: to.end, yaw: to.yaw, room) - (to.crowd > 0 ? 4 + 40 * to.crowd : 0)
            if score > best { best = max(best, score - 40 * cut("idle", at: to.end, yaw: to.yaw, room, margin: false, body: 0.15)) }
        }
        return max(best, -14)
    }

    /// Keeps the place it stands at among the last few it stood at.
    private func remember() {
        if let last = been.last, simd_length(V3(last.x - pos.x, 0, last.z - pos.z)) < 0.5 * k { return }
        been.append(pos)
        if been.count > 6 { been.removeFirst() }
    }

    /// How little it wants to go to a place because it has been there: its steps and turns are of set lengths, and would
    /// take it up and down the same line for ever.
    private func beenAt(_ p: V3) -> Float {
        // 1 within half a metre, 0 from one metre on
        func near(_ a: V3, _ b: V3) -> Float { clamp01(2 - simd_length(V3(a.x - b.x, 0, a.z - b.z)) / (0.5 * k)) }
        let last = Array(been.reversed()), back: [Float] = [0, 20, 6, 10, 4, 4]
        var worst: Float = 0
        for (i, stop) in last.enumerated() where i < back.count { worst = max(worst, back[i] * near(p, stop)) }
        // it has come back to here once already
        if last.count > 2 && near(last[0], last[2]) > 0.5 { worst += 30 * near(p, last[1]) }
        return worst
    }

    // MARK: in the picture

    /// some points of its skin in one pose, in the model's space: the head's, and all the rest
    private struct Outline {
        var head: [V3] = [], rest: [V3] = [], rump: [V3] = []
        /// the corners of the box round the head and the rest
        var box: [V3] = []
    }

    private func outline(_ name: String) -> Outline {
        if let known = outlines[name] { return known }
        var out = Outline()
        if let sk = compiled.asset.skeleton, let clip = compiled.asset.clips[name] {
            // a hold is still; the sniff is taken with its nose down, at its middle
            let pose = Pose.sample(clip: clip, at: name == "sniff" ? clip.duration / 2 : 0, rest: sk)
            let matrices = Skinning.matrices(pose: pose, skeleton: sk)
            let face = ["head", "jaw", "ear.L", "ear.R"].compactMap { compiled.asset.part($0) }
            var p: [V3] = [], n: [V3] = []
            for mesh in compiled.asset.meshes where mesh.part < compiled.asset.parts.count {
                Skinning.apply(mesh, matrices: matrices, positions: &p, normals: &n)
                if face.contains(mesh.part) {
                    out.head += stride(from: 0, to: p.count, by: 8).map { p[$0] }
                } else {
                    out.rest += stride(from: 0, to: p.count, by: 48).map { p[$0] }
                    if mesh.part == compiled.asset.part("body") {
                        // the most of it is under the water when it soaks: enough of them for what is not
                        out.rump += stride(from: 0, to: p.count, by: 4).map { p[$0] }.filter { $0.z < -0.3 }
                    }
                }
            }
        }
        if let first = (out.head + out.rest).first {
            let lo = (out.head + out.rest).reduce(first) { simd_min($0, $1) }, hi = (out.head + out.rest).reduce(first) { simd_max($0, $1) }
            out.box = (0..<8).map { V3($0 & 1 == 0 ? lo.x : hi.x, $0 & 2 == 0 ? lo.y : hi.y, $0 & 4 == 0 ? lo.z : hi.z) }
        }
        outlines[name] = out
        return out
    }

    /// How much of it the edges of the picture would cut off if it held the pose of this clip at `p`, heading `yaw`:
    /// 0 when its whole head and nine tenths of the rest are clear of them, with a little to spare for its breath, and
    /// no trunk or root is before its face. `least`: how much the rest counts beside the head.
    private func cut(_ name: String, at p: V3, yaw: Float, _ room: Room, margin: Bool = true, body least: Float = 1) -> Float {
        guard room.view != nil else { return 0 }
        let body = outline(name), k = self.k
        let g = room.ground(p.x, p.z)
        let c = cos(yaw) * k, s = sin(yaw) * k
        let foot = V3(p.x, (g.isFinite ? g : 0) - (name == "soak.idle" ? ImportedTiger.soakSink * k : 0), p.z)
        func stands(_ q: V3) -> V3 { foot + V3(q.x * c + q.z * s, q.y * k, q.z * c - q.x * s) }
        // of the points above `line`
        func share(_ points: [V3], over line: Float = -.infinity, _ gone: (V3) -> Bool) -> Float {
            var all = 0, out = 0
            for q in points {
                let at = stands(q)
                if !(at.y > line) { continue }
                all += 1
                if gone(at) { out += 1 }
            }
            return Float(out) / Float(max(all, 1))
        }
        // where the picture shows the whole box round it, it shows all of it
        let whole = !body.box.isEmpty && body.box.allSatisfy { room.shows(stands($0), margin: margin) }
        let head = whole ? 0 : share(body.head) { !room.shows($0, margin: margin) }
        // what lies under the water does not show anyway
        let line = name == "soak.idle" ? waterLine(room) : -.infinity
        let rest = whole ? 0 : share(body.rest, over: line) { !room.shows($0, margin: margin) }
        let covered = head > 0 ? 0 : share(body.head) { room.hides?($0) == true }
        // it soaks in the water, not with its rump in the bank
        let bank = line.isFinite ? share(body.rump, over: line) { room.ground($0.x, $0.z) > $0.y + 0.02 } : 0
        return (bank > 0.03 ? 0.3 + bank : 0) + (head > 0 ? 0.3 + head : 0) + (rest > 0.08 ? (0.2 + rest) * least : 0)
            + (covered > 0.25 ? 0.2 + covered : 0)
    }

    /// The height of the pool, below everything where there is none.
    private func waterLine(_ room: Room) -> Float {
        room.landmarks.first { $0.kind == .water }?.at.y ?? -.infinity
    }

    /// How far the ground is from level under its paws if it stood at `p` like that, past what the grass hides: its body
    /// stays level, at the height of the ground under its middle, so a slope swallows its legs or, half as bad, leaves
    /// them in the air.
    private func slope(at p: V3, yaw: Float, _ room: Room) -> Float {
        guard room.view != nil else { return 0 }
        // in the pool the water hides them, up to its line
        let line = waterLine(room), k = self.k
        let low = max(room.ground(p.x, p.z), line), c = cos(yaw) * k, s = sin(yaw) * k
        let off = ImportedTiger.paws.reduce(Float(0)) { worst, paw in
            let up = max(room.ground(p.x + paw.x * c + paw.y * s, p.z + paw.y * c - paw.x * s), line) - low
            return max(worst, up, -0.5 * up)
        }
        return off.isFinite ? max(off / k - 0.08, 0) : 0
    }

    /// How far a heading turns its back to the eye, here or at `p`: 0 side on or nearer, 1 straight away.
    private func away(_ heading: Float, _ room: Room, at p: V3? = nil) -> Float {
        let q = p ?? pos, e = V3(room.eye.x - q.x, 0, room.eye.z - q.z)
        return max(-0.2 - cos(wrapAngle(atan2(e.x, e.z) - heading)), 0) / 0.8
    }

    /// Where its turn clips leave it, at what heading and after how much turning, when it turns to face `target`: they
    /// go in steps of 45 degrees and, turning over its hind feet, carry it up to 0.4 m.
    private func afterTurns(at p: V3, from yaw: Float, to target: Float) -> (at: V3, yaw: Float, turned: Float, swing: Float) {
        afterTurns(at: p, from: yaw) { _ in target }
    }

    /// The same for a heading that depends on where it stands, as the one towards a point near by does.
    private func afterTurns(at p: V3, from yaw: Float, heading: (V3) -> Float) -> (at: V3, yaw: Float, turned: Float, swing: Float) {
        var p = p, y = yaw, last: Bool? = nil, turned: Float = 0, into: Float = 0
        for _ in 0..<4 {
            let d = wrapAngle(heading(p) - y)
            if abs(d) <= spotTurnFrom || (last == !(d > 0) && abs(d) < ImportedTiger.turnBackFrom) { break }
            let turn = spotTurn(d, at: p, yaw: y)
            guard let m = clipMove(turn.name) else { break }
            into = max(into, swing(at: p, yaw: y, by: m.yaw))
            p += V3(m.travel.x * cos(y) + m.travel.z * sin(y), 0, m.travel.z * cos(y) - m.travel.x * sin(y))
            y = wrapAngle(y + m.yaw)
            turned += abs(m.yaw)
            last = turn.left
        }
        return (p, y, turned, into)
    }

    /// The clip whose turn lands nearest a change of heading, so that one turn does: 45°, 90°, 135° or 180°. A half turn
    /// ends the same either way: it goes round clear of the trunks and by the eye, not with its back to it.
    private func spotTurn(_ d: Float, at p: V3, yaw: Float) -> (name: String, left: Bool) {
        let a = abs(d) * 180 / .pi
        let by = spotTurns.min { abs(Float($0) - a) < abs(Float($1) - a) } ?? 90
        var left = d > 0
        if by == 180 {
            let l = swing(at: p, yaw: yaw, by: .pi), r = swing(at: p, yaw: yaw, by: -.pi)
            left = l == r ? wrapAngle(atan2(eyeAt.x - p.x, eyeAt.z - p.z) - yaw) > 0 : l < r
        }
        return ((left ? "turn.L" : "turn.R") + String(by), left)
    }

    /// The heading to rest at in this pose: side-on to the eye and turned a little towards it, facing the way it
    /// already more or less faces, or the other way if the picture cuts less of it off so; and where it lies then.
    private func restHeading(_ clip: String, _ room: Room, at p: V3? = nil, from: Float? = nil) -> (yaw: Float, cut: Float, at: V3) {
        let side: Float = sin(from ?? yaw) >= 0 ? 1 : -1
        var best: (yaw: Float, cut: Float, at: V3) = (0, .greatestFiniteMagnitude, p ?? pos)
        for s in [side, -side] {
            let want = atan2(s * 0.88, 0.48)
            let there = afterTurns(at: p ?? pos, from: from ?? yaw, to: want)
            // the water covers its legs in a soak
            let c = cut(clip, at: there.at, yaw: there.yaw, room) + max(crowd(from: there.at, yaw: there.yaw), there.swing)
                + (clip == "soak.idle" ? 0 : slope(at: there.at, yaw: there.yaw, room))
            if c < best.cut { best = (want, c, there.at) }
            if c <= 0 { break }
        }
        return best
    }

    /// A walk as its clips will take it.
    private struct Way {
        /// the point to walk to for it
        var goal: V3
        /// where it comes to a stand, and at what heading
        var end: V3, yaw: Float
        /// how far it turns its back to the eye on the way
        var back: Float = 0
        /// how many steps, half a stride each, it walks between the start and the stop
        var steps = 0
        /// how far it turns on the spot before it sets off, radians: past half a turn it turns to and fro over a goal
        /// that is too near
        var turned: Float = 0
        var dithers: Bool { turned > .pi + 0.1 }
        /// how far it goes into a trunk on the way, and in its turn before that
        var crowd: Float = 0, swing: Float = 0
    }

    /// Where a walk from `a`, heading `from`, towards `p` really ends, and at what heading: it turns on the spot, then
    /// a start, whole steps and a stop carry the body.
    private func walk(from a: V3, _ from: Float, to p: V3, _ room: Room) -> Way {
        guard room.view != nil, let st = clipMove("walk.start"), let sp = clipMove("walk.stop"),
              let wc = compiled.asset.clips["walk"] else { return Way(goal: p, end: p, yaw: atan2(p.x - a.x, p.z - a.z)) }
        var (at, y, turned, swing) = afterTurns(at: a, from: from) { atan2(p.x - $0.x, p.z - $0.z) }
        let to = V3(p.x - at.x, 0, p.z - at.z)
        let d = simd_length(to), stride = walkSpeed * wc.duration, step = stopsOnEveryStep ? stride / 2 : stride
        let least = st.travel.z + sp.travel.z
        guard d.isFinite, d > 1e-3, stride > 0.01 else { return Way(goal: p, end: p, yaw: y) }
        let go = least + max(((d - least) / step).rounded(), 0) * step
        var way = Way(goal: room.stand(at + to * (go / d), radius: radius + 0.1), end: p, yaw: y)
        (at, y, turned, swing) = afterTurns(at: a, from: from) { atan2(way.goal.x - $0.x, way.goal.z - $0.z) }
        way.turned = turned
        way.swing = swing
        way.back = away(y, room, at: at)
        let begun = at
        at += V3(sin(y), 0, cos(y)) * st.travel.z
        // it curves only from the start of a stride
        var halfway = false
        for _ in 0..<24 {
            let left = V3(way.goal.x - at.x, 0, way.goal.z - at.z)
            if simd_length(left) < sp.travel.z + 0.5 * step { break }
            let d = wrapAngle(atan2(left.x, left.z) - y)
            if !halfway, abs(d) > ImportedTiger.curveFrom, let m = clipMove(d > 0 ? "walk.L" : "walk.R") {
                at += V3(m.travel.x * cos(y) + m.travel.z * sin(y), 0, m.travel.z * cos(y) - m.travel.x * sin(y))
                y = wrapAngle(y + m.yaw)
                way.steps += 2
            } else {
                // a stride at an easy pace takes two seconds or so
                let trim = 2 * ImportedTiger.walkTrimRate * step / stride
                at += V3(sin(y), 0, cos(y)) * step
                y = wrapAngle(y + clampf(d, -trim, trim))
                way.steps += stopsOnEveryStep ? 1 : 2
                if stopsOnEveryStep { halfway.toggle() }
            }
        }
        at += V3(sin(y), 0, cos(y)) * sp.travel.z
        way.end = room.stand(at, radius: radius)
        way.yaw = y
        way.back = max(way.back, away(y, room, at: at))
        way.crowd = max(crowd(from: begun, to: way.end, yaw: y), swing)
        return way
    }

    /// How far its flanks go into the bark of a trunk, in metres at its own size, when it stands at `a` at this heading
    /// or walks from there straight to `b`: 0 when they are clear. A trunk through its body would cut it in two in the
    /// picture. `nose`: how far it reaches ahead of its middle.
    private func crowd(from a: V3, to b: V3? = nil, yaw: Float, nose: Float = 0.9, tail: Float = 1) -> Float {
        if trunks.isEmpty { return 0 }
        let f = V3(sin(yaw), 0, cos(yaw)) * k, from = a - f * tail, to = (b ?? a) + f * nose
        let d = V3(to.x - from.x, 0, to.z - from.z), long = max(simd_length_squared(d), 1e-6)
        return trunks.reduce(0) { worst, t in
            let q = V3(t.a.x - from.x, 0, t.a.z - from.z)
            let off = simd_length(q - d * clamp01(simd_dot(q, d) / long))
            return max(worst, (t.radius - off) / k + 0.2)
        }
    }

    /// The same for a turn on the spot: its rump swings round behind the hind feet it turns over.
    private func swing(at p: V3, yaw: Float, by turn: Float) -> Float {
        if trunks.isEmpty { return 0 }
        let feet = p - V3(sin(yaw), 0, cos(yaw)) * 0.2 * k, n = max(Int(abs(turn) / 0.35), 1)
        // its nose reaches 0.8 m from them: most turns are nowhere near one
        if trunks.allSatisfy({ simd_length(V3($0.a.x - feet.x, 0, $0.a.z - feet.z)) > $0.radius + 1.01 * k }) { return 0 }
        return (1...n).reduce(0) { worst, i in
            let y = yaw + turn * Float(i) / Float(n)
            return max(worst, crowd(from: feet + V3(sin(y), 0, cos(y)) * 0.2 * k, yaw: y, nose: 0.6, tail: 0.7))
        }
    }

    /// Whether the picture shows all of it, and not from behind, wherever in the next stride it comes to a stop.
    private func canStopHere(_ room: Room) -> Bool {
        guard room.view != nil else { return true }
        let f = V3(sin(yaw), 0, cos(yaw)), stop = clipMove("walk.stop")?.travel.z ?? 0
        return away(yaw, room) < 0.5 && [stop, stop + 1.2 * k].allSatisfy { cut("idle", at: pos + f * $0, yaw: yaw, room) == 0 }
    }

    /// Walks on after a stop on the way: to the end of the strides nearest the goal it had, or to a new place.
    private func resume(_ room: Room) {
        guard waypoints.isEmpty || plan == .near || plan == .pool else { return }
        // it is there already
        if waypoints.isEmpty && simd_length(V3(goal.x - pos.x, 0, goal.z - pos.z)) < 0.3 * k { return }
        strays += 1
        // called away again and again on the way there, it would go the same round for ever: it lets that be
        if strays > 2 && plan != .rest { return pickNext(room) }
        switch plan {
        case .pool:
            if let w = room.landmarks(.water).first, !goPool(w, room) { pickNext(room) }
        case .near:
            if let hero = room.lookoutHero { goNear(hero, room) }
        case .sniff:
            if let t = room.landmarks(.scratch).first(where: { $0.at == lastTrunk }), !goSniff(t, room) { pickNext(room) }
        case .patrol, .out, .rest:
            let on = walk(from: pos, yaw, to: goal, room)
            if plan != .rest && on.turned > 1.2 {
                // it is as good as there: the rest of the way it would turn round for
                pickNext(room)
            } else if on.turned > 1.2 || on.crowd > 0 || cut("idle", at: on.end, yaw: on.yaw, room, margin: false) > 0 {
                goal = patrolPoint(room, rest: plan == .rest ? (restNext.leg == .sit ? "sit.idle" : "lie.idle") : nil).goal
            } else {
                goal = on.goal
            }
        }
    }

    // MARK: moving

    private func move(_ dt: Float, _ world: World) {
        let room = world.room
        // Count time spent in walking clips too. Otherwise the previous
        // turn can still block a new one after an entire crossing.
        sinceTurn += dt
        // a clip that carries the body runs to its end; then the tiger carries on from where it put it
        if let g = gaitMove {
            if !clipDone(g) {
                // held against something, its steps would tread on the spot: it leaves them and comes to a stand
                let pushing = (vel.x * vel.x + vel.z * vel.z).squareRoot()
                guard g.hasPrefix("walk."), isBlocked(going: pushing - heldBack, of: pushing, dt: dt) else { return }
                speed = 0
                gaitMove = nil
                slowing = true
                play("idle", fade: 0.35)
                if !g.hasPrefix("walk.stop") { stepRound(room) }
                return
            }
            gaitMove = nil
            switch g {
            case "walk.start", "walk.L", "walk.R":
                play("walk", fade: 0)
            case "walk.stop", "walk.stop.half":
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
                // A half turn carries the body 0.4 m back. Another turn brings it no nearer to a goal within
                // that, it would only step over it and turn round again for ever: it is there.
                let to = goal - pos
                if leg == .walk && (to.x * to.x + to.z * to.z).squareRoot() < 0.4 * k { reachGoal(world) }
            }
        }
        if slowing && currentClip != "walk" && fade >= 1 {
            slowing = false
            speed = 0
            if arriveAfterStop {
                arriveAfterStop = false
                if leg == .walk { reachGoal(world) }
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
            let clear = crowd(from: pos, to: goal, yaw: yaw, nose: 0.8) < 0.05
            let ahead = pos + f * (0.6 * k)
            for t in room.landmarks(.trunk) where plan != .sniff && !(clear && room.view != nil) {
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
        if resting && settle == .none || leg == .sniff && !turned { settleTo = restYaw }
        if let target = settleTo {
            let d = wrapAngle(target - yaw)
            // Once the paws have settled, keep this heading unless a
            // stepping turn would bring the tiger closer to the target.
            if abs(d) > spotTurnFrom && !spotTurns.isEmpty {
                wantYaw = target
            } else if (resting || leg == .sniff) && speed < 0.012 * k && currentClip != "walk" && fade >= 1 {
                turned = true
            }
        }
        let dyaw = wrapAngle(wantYaw - yaw)
        let spotDyaw = settleTo != nil ? dyaw : wrapAngle(goalYaw - yaw)
        if startGait(dyaw: dyaw, spotDyaw: spotDyaw, want: &want, settling: settleTo != nil, room: room) { return }
        // A blocked pivot (for example during an alarm) must wait for a
        // stepping clip. Never swivel the idle feet or carry yaw into a sit.
        let turning = leg == .walk && alarmLeft <= 0 && !slowing
        if resting || settleTo != nil {
            yawRate = 0
            if settle != .none { speed = 0 }
        }
        // Limit steering to the arc the planted paws can support.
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
        speed += (want - speed) * min(1, dt * ImportedTiger.paceRate)
        if !(speed >= 0) { speed = 0 }
        let dir = V3(sin(yaw), 0, cos(yaw))
        let was = pos
        // The rig already lowers the hips 50 cm. Let the water take the
        // last few centimetres only after the front paws have reached out.
        if leg == .soak {
            let phase = clipTime / max(0.01, compiled.asset.clips[currentClip]?.duration ?? 1)
            switch settle {
            case .none: sink = 0
            case .down: sink = ImportedTiger.soakSink * k * smooth(0.24, 0.94, phase)
            case .hold: sink = ImportedTiger.soakSink * k
            case .up: sink = ImportedTiger.soakSink * k * smooth(0.8, 0.06, phase)
            }
        } else { sink = 0 }
        var next = pos + dir * (speed * dt)
        next = room.fit(next, radius: radius, sink: sink)
        let g = room.ground(next.x, next.z)
        next.y = (g.isFinite ? g : 0) + radius - sink
        pos = next
        facing = dir
        vel = dt > 0 ? V3(next.x - was.x, 0, next.z - was.z) / dt : .zero
        // along its heading only: slid along the room's edge, its paws do not carry it
        let go = vel.x * dir.x + vel.z * dir.z - heldBack
        groundGo = go.isFinite ? max(go, 0) : 0
        unstick(want: want, dt: dt, room: room)
    }

    /// Something holds it where it is (another animal, the room's edge, a trunk's push) while it walks, on its way or
    /// to the end of the stride it means to stop with: after a moment it comes to a stand and goes round.
    private func unstick(want: Float, dt: Float, room: Room) {
        guard gaitMove == nil, !slowing, currentClip == "walk" else {
            blockedFor = max(blockedFor - dt, 0)
            return
        }
        // it sees another walker in its way in time to stop short of it
        let look = speed / ImportedTiger.paceRate + 0.2 * k
        let ahead = V3(pos.x + sin(yaw) * look, pos.y, pos.z + cos(yaw) * look)
        let held = isBlocked(going: groundGo, of: speed, dt: dt)
        if held { speed = groundGo }
        if held || (leg == .walk && alarmLeft <= 0 && want > 0.1 * pace && isTaken(ahead, heading: yaw, room: room)) {
            slowing = true
            stepRound(room)
        }
    }

    /// Whether it has got hardly any of the way it means to go for a moment now.
    private func isBlocked(going: Float, of meant: Float, dt: Float) -> Bool {
        if meant > 0.05 * k && going < 0.3 * meant {
            blockedFor += dt
        } else {
            blockedFor = max(blockedFor - 2 * dt, 0)
        }
        guard blockedFor > 0.5 else { return false }
        blockedFor = 0
        return true
    }

    /// Aside round what is in the way by a point off to the side; after a few such tries, or with no way to either
    /// side, it gives the goal up.
    private func stepRound(_ room: Room) {
        guard leg == .walk else { return }
        let to = goal - pos
        let d = max((to.x * to.x + to.z * to.z).squareRoot(), 1e-4)
        let g = V3(to.x / d, 0, to.z / d)
        let side = V3(g.z, 0, -g.x)
        // the side point that the room leaves where it is, on the level and the further from the trunks
        var best: V3? = nil
        var bestScore = -Float.infinity
        for (sgn, on) in [(1, 0.4), (-1, 0.4), (1, -0.6), (-1, -0.6)] as [(Float, Float)] {
            let p = pos + side * (sgn * 1.2 * k) + g * (on * k)
            let f = room.fit(p, radius: radius, sink: 0)
            let way = V3(f.x - pos.x, 0, f.z - pos.z), heading = atan2(way.x, way.z)
            if (1...3).contains(where: { isTaken(pos + way * (Float($0) / 3), heading: heading, room: room) }) { continue }
            var score = on - simd_length(V3(f.x - p.x, 0, f.z - p.z)) * 10
                - abs(room.ground(f.x, f.z) - room.ground(pos.x, pos.z)) * 6
            for t in room.landmarks(.trunk) {
                score += min(simd_length(V3(p.x - t.a.x, 0, p.z - t.a.z)) - t.radius, 2)
            }
            if score > bestScore { bestScore = score; best = V3(f.x, p.y, f.z) }
        }
        detours += 1
        guard let b = best, detours <= 2 else {
            // it stands for a while, then picks something else to do
            detours = 0
            plan = .patrol
            waypoints = []
            leg = .stand
            holdLeft = dice.range(3, 5.5)
            return
        }
        waypoints.insert(goal, at: 0)
        goal = b
        legTime = 0
    }

    /// Starts a clip that carries the body when one fits what the tiger is about to do, and says whether it did:
    /// a turn on the spot (`turn.L90` ... `turn.R180`) when it stands and must face well away; `walk.start` when it
    /// stands and means to walk ahead; `walk.stop` at the start of a stride (`walk.stop.half` at its middle) when it
    /// means to stop, timed so that it comes to rest at its goal. Without those clips in the asset it does nothing and the old steering goes on.
    private func startGait(dyaw: Float, spotDyaw: Float, want: inout Float, settling: Bool, room: Room) -> Bool {
        if slowing {
            want = 0
            return false
        }
        let still = speed < 0.12 * pace
        let free = alarmLeft <= 0
        // the stride: where the walk is in its cycle, and whether it has just begun a new one or its second half
        var strideStart = false, halfway = false
        if currentClip == "walk", let wc = compiled.asset.clips["walk"], wc.duration > 0 {
            let phase = clipTime.truncatingRemainder(dividingBy: wc.duration)
            // A start or curve lands at phase zero. A short approach can
            // go straight into the stopping steps without an extra stride.
            strideStart = phase == 0 || phase < lastWalkPhase
            halfway = stopsOnEveryStep && !strideStart && phase >= wc.duration / 2 && lastWalkPhase < wc.duration / 2
            lastWalkPhase = phase
        } else {
            lastWalkPhase = 0
        }
        // turn on the spot, only when the clip's turn brings it nearer the heading it wants (a quarter turn for more
        // than 45°, a half turn past 135°), so it never turns back and forth; what is left it walks off in a curve
        // and not straight back the way it has just turned, unless the change is big
        let reversing = sinceTurn < 4 && (spotDyaw > 0) != (lastTurnLeft) && abs(spotDyaw) < ImportedTiger.turnBackFrom
        if still && free && abs(spotDyaw) > spotTurnFrom && (settling || leg == .walk) && !reversing
            && (!settling || (currentClip != "walk" && (fade >= 1 || previousClip != "walk"))) {
            let (name, left) = spotTurn(spotDyaw, at: pos, yaw: yaw)
            if hasClip(name) && clipMove(name) != nil {
                beginGait(name, rate: 1, fade: ImportedTiger.turnFade)
                lastTurnLeft = left
                return true
            }
        }
        guard leg == .walk || leg == .look || alarmLeft > 0 || currentClip == "walk" else { return false }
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
        // too near for a start and a stop, which would carry it past there and maybe out of the picture
        if leg == .walk && still && free && plan == .patrol && room.view != nil && waypoints.isEmpty
            && abs(spotDyaw) <= spotTurnFrom, let st = clipMove("walk.start"), d <= st.travel.z + 0.4 * k {
            pickNext(room)
            want = 0
            return true
        }
        // stop at the start of a stride or of its second half, so the stop begins where the walk is
        guard currentClip == "walk", fade >= 1, speed > 0.25 * pace,
              let sp = clipMove("walk.stop"), let wc = compiled.asset.clips["walk"] else { return false }
        // from one place it can stop at to the next
        let step = w * wc.duration * (stopsOnEveryStep ? 0.5 : 1)
        // A sharp waypoint (e.g. the turn into the pool) needs the same
        // braking distance as the final destination. Finish the stride, then
        // step round in place instead of swivelling on the planted feet.
        let corner = waypoints.first.map { next in
            let out = next - goal
            return abs(wrapAngle(atan2(out.x, out.z) - yaw)) > spotTurnFrom
        } ?? false
        let arriving = leg == .walk && free && (waypoints.isEmpty || corner) && d < sp.travel.z + 0.5 * step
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
        let fits = curveArcFitsRoom(sp, room: room)
        if (strideStart || halfway) && fits {
            arriveAfterStop = arriving
            beginGait(halfway ? "walk.stop.half" : "walk.stop", rate: w > 1e-4 ? clampf(speed / w, 0.3, 2) : 1, fade: 0)
            return true
        }
        // no room for the stopping steps, here or where the next step begins: it slows to a stand by itself, at
        // once, or for a goal in time to stand at it. Walking on for a step with room it would press on the edge
        let toStep = step - (lastWalkPhase * w).truncatingRemainder(dividingBy: max(step, 1e-3))
        if halting ? strideStart || halfway || !isClear(ahead: toStep + sp.travel.z, room: room)
            : !fits && d < 0.3 * k + speed / ImportedTiger.paceRate {
            slowing = true
            arriveAfterStop = arriving && !halting
            want = 0
            return false
        }
        // until the step begins, it keeps its pace, so the stop starts at the speed the walk is going
        if fits || halting { want = speed }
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
            if !isFree(p, heading: yaw + totalYaw * s, room: room) { return false }
        }
        return true
    }

    /// Whether the scene would leave it at `p`: the room holds it there, and nobody is in its way.
    private func isFree(_ p: V3, heading: Float, room: Room) -> Bool {
        let fitted = room.fit(p, radius: radius, sink: sink)
        if abs(fitted.x - p.x) > 0.0005 || abs(fitted.z - p.z) > 0.0005 { return false }
        return !isTaken(p, heading: heading, room: room)
    }

    /// Whether at `p` it would run into another walker, or further into one than it is now, as the scene has it: one
    /// on a branch counts too where the ground lifts the tiger to it, as the bank does under the low sal branch.
    private func isTaken(_ p: V3, heading: Float, room: Room) -> Bool {
        func gap(_ at: V3, _ dir: V3, _ b: Body) -> Float {
            let sum = radius + b.radius
            guard abs(at.y - b.pos.y) < sum + abs(b.facing.y) * b.reach else { return .infinity }
            let (c, d) = closest(at + dir * reach, at - dir * reach, b.pos + b.facing * b.reach, b.pos - b.facing * b.reach)
            return simd_length(V3(d.x - c.x, 0, d.z - c.z)) - sum
        }
        let at = V3(p.x, room.ground(p.x, p.z) + radius - sink, p.z)
        let dir = V3(sin(heading), 0, cos(heading)), now = V3(sin(yaw), 0, cos(yaw))
        return walkers.contains { b in
            let there = gap(at, dir, b)
            return there < -0.01 && there < gap(pos, now, b) - 0.01
        }
    }

    /// Whether it can go this far straight on.
    private func isClear(ahead: Float, room: Room) -> Bool {
        (1...4).allSatisfy { i in
            let d = ahead * Float(i) / 4
            return isFree(V3(pos.x + sin(yaw) * d, pos.y, pos.z + cos(yaw) * d), heading: yaw, room: room)
        }
    }

    private func beginGait(_ name: String, rate: Float, fade f: Float) {
        gaitMove = name
        gaitRate = rate.isFinite && rate > 0 ? rate : 1
        yawRate = 0
        play(name, fade: f)
    }

    // A turn plants its paws from the first frame and carries the body in full.
    // Only what is above the legs fades, unless a stride left them elsewhere.
    override func play(_ name: String, fade duration: Float = 0.22) {
        guard currentClip != resolveClip(name) else { return }
        if name.hasPrefix("turn.") {
            let stance = stands(currentPose(), atStartOf: name)
            playCarrying(name, fade: stance ? ImportedTiger.turnFade : 0.2, planted: stance)
        } else {
            super.play(name, fade: duration)
        }
        motionElapsed = 0
    }

    /// Whether the legs of `pose` are where the clip begins, give or take a
    /// shoulder: idle, a sniff and the end of every rest share one stance.
    private func stands(_ pose: Pose, atStartOf name: String) -> Bool {
        guard let sk = compiled.asset.skeleton else { return false }
        let start = Pose.sample(clip: compiled.asset.clips[name], at: 0, rest: sk).worldMatrices(sk)
        return zip(sk.names, zip(pose.worldMatrices(sk), start)).allSatisfy { joint, at in
            !joint.hasPrefix("leg.") || simd_distance(Pose.point(at.0, .zero), Pose.point(at.1, .zero)) < 0.05
        }
    }

    override func currentPose() -> Pose {
        guard let sk = compiled.asset.skeleton, let clip = compiled.asset.clips[currentClip] else {
            return super.currentPose()
        }
        var pose = super.currentPose()
        let prior = planted ? fadingPose() : nil
        TigerBalance.apply(to: &pose, skeleton: sk, clip: clip, name: currentClip, time: clipTime, entry: prior)
        // the ears come along with the head, from wherever a sniff had them
        if let prior, clipTime < 0.3 {
            for ear in [sk.index(of: "ear.L"), sk.index(of: "ear.R")].compactMap({ $0 }) {
                pose.joints[ear].rotation = simd_slerp(prior.joints[ear].rotation, pose.joints[ear].rotation,
                                                       smooth(0, 0.3, clipTime))
            }
        }
        return pose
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
        // whatever it means to do next, it walks until its last steps have brought it to a stand
        if currentClip == "walk" && speed > 0.06 * k { return }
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
            if !turned || alarmLeft > 0 { break }
            sniffAgain -= dt
            if currentClip == "sniff" && !clipDone("sniff") {
                want = "sniff"
            } else if sniffAgain <= 0 {
                sniffAgain = dice.range(1.4, 3)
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
        if let t = target { lookTarget = t }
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

    override func posedForDraw() -> Pose {
        var pose = super.posedForDraw()
        // One ear swivels back toward the trail while the eyes stay on
        // the viewer. Time it to the glance, independently of the feet.
        if passLeft > 0, let skel = compiled.asset.skeleton, let ear = skel.index(of: "ear.R") {
            let rest = Pose(rest: skel).worldMatrices(skel)
            let t = passLen - passLeft
            let flick = smooth(1.03, 1.16, t) * (1 - smooth(1.18, 1.52, t))
            let local = simd_conjugate(Pose.rotation(of: rest[ear]))
            let axis = local.act(norm(V3(1, 0, 0.64), V3(1, 0, 0)))
            let turn = simd_quatf(angle: -0.48 * flick, axis: axis)
            pose.joints[ear].rotation = simd_normalize(pose.joints[ear].rotation * turn)
        }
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
