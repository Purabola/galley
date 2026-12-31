// Galley V2 art: the Hanuman (grey) langur, a side hero of the Jungle, drawn from the Blender model with its clips.
// Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The Hanuman langur exported from Blender (`assets/export/animals/langur.glb`), drawn by `ModelCreature` and moved
/// by a behaviour of its own.
///
/// What it does: it sits on a branch (`perch.idle`) facing the eye with its long tail hanging, grooms now and then
/// (`groom`), swings below a clear bough, leaps to another free branch (`leap`), or climbs head first down the trunk
/// (`climb`, pitched onto the bark) and walks about the bed (`walk`, `idle`, `sit`), then climbs back
/// up to a free branch. When a large walker comes near, it barks (`alarm.perch`, or `alarm` on the ground), raises its
/// own alarm so the others can react, and watches the walker with its head until it has gone. On the ground it barks
/// one short bout and gets away: up a trunk the walker does not stand before, turning a bird off the branch if it must,
/// or else off over the bed, to watch from further away. It knows the walker only by its body: size, heft, whether it walks.
final class Langur: ModelCreature {
    private static let langurSpecies = Species(
        key: "langur", name: "langur", names: "langurs", title: "Langur",
        about: "The Hanuman langur: it sits on a sal branch with its long tail hanging, grooms, leaps between "
            + "branches, climbs down to the bed, and barks an alarm when a large walker comes near.",
        realms: [.trees, .ground], home: [.jungle], size: 0.65,
        // side heroes are drawn at twice their real size in the scenes (docs/V2.md), so at 1.3 m it reads on a
        // far branch. The Jungle is the exception: its langur sits on the right sal's high limb near the frame top,
        // where 1.3 m was cropped by the frame edge, so it is drawn at 0.55 m to match the approved mockup
        sizes: [.jungle: 0.55, .philmont: 1.3], most: 3, parts: 10, heft: 1)

    override class var species: Species { langurSpecies }
    override class var assetKey: String { "langur" }

    // MARK: colours

    /// grey-buff fur, a cool pale for the brow, ruff and belly, and the black skin of face, ears, hands and feet
    static let fur = rgb(176, 170, 152)
    static let pale = rgb(236, 232, 216)
    static let skin = rgb(52, 46, 44)
    static let eyeDay = rgb(236, 168, 70)
    static let eyeNight = rgb(200, 230, 170)
    static let skinRamp = Ramp("##@@@")
    static let paleRamp = Ramp("=+**#")

    // MARK: state

    enum Leg: String { case perch, groom, alarm, swing, down, ground, up, leap }
    /// what it does on the ground
    private enum Foot { case walk, idle, sit, alarm }

    private var dice: RNG
    private let myId: Int
    private var leg = Leg.perch
    private var foot = Foot.idle
    /// where the model's origin is: on the top of a branch, on the bark, or on the ground
    private var origin = V3.zero
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var moved = V3.zero
    /// in a tree (on a branch, on the bark, in a leap): small to the others, and not pushed about
    private var aloft = false
    /// set once the first step has placed it; before that the troupe's start placement is ignored
    private var placed = false

    /// the branches it can sit on and the trunks it can climb, from the room
    private var perches: [Landmark] = []
    private var trunks: [Landmark] = []
    /// the branch it sits on (or is going to), and where along it, 0 at the trunk end
    private var perchAt = -1
    private var perchT: Float = 0.45
    private var seatYaw: Float = 0
    /// One excursion below the branch per visit. Wait out a passing walker.
    private var swingIn: Float = 14
    /// the others of its kind, to keep off the branch one of them sits on or is going to
    private var kin: [Langur] = []

    // timers
    private var legTime: Float = 0
    private var holdLeft: Float = 0
    private var fidgetLeft: Float = 0
    private var stayLeft: Float = 0

    // a move from one place and pose to another: the perch, the bark, the ground
    private var phase = 0
    private var fromAt = V3.zero, toAt = V3.zero
    private var fromYaw: Float = 0, toYaw: Float = 0
    private var fromPitch: Float = 0, toPitch: Float = 0
    private var moveLen: Float = 0.8
    private var trunkAt = -1
    /// the way out from the trunk's axis to the side it climbs on
    private var side = V3(0, 0, 1)
    private var climbTo: Float = 0
    private var climbRate: Float = 1

    // on the ground
    private var goal = V3.zero
    private var goals = 0
    private var speed: Float = 0
    private var pace: Float = 1
    /// it bounds away from a walker: no stopping to bark before it is there
    private var fleeing = false
    /// where it was when the last step began: from there to here is the way it really made
    private var stepFrom: V3? = nil
    /// how much of the last step's pace along its heading the scene took away, keeping it off another animal
    private var heldBack: Float = 0
    /// the way it meant to make lately and the way it made, each forgotten over 0.8 s; and how often it hardly got
    /// anywhere on the way to `walkTo`, held still or put back again and again
    private var meantWay: Float = 0
    private var madeWay: Float = 0
    private var holds = 0
    private var walkTo = V3.zero
    /// the trunk it could not get to the last time: it looks for another first
    private var closedTrunk = -1
    /// it has got to the trunk it goes up and turns to the bark: pushed a little, it does not walk there again
    private var atBark = false
    /// a few steps along the flank of what held it, the way `roundYaw` points
    private var roundLeft: Float = 0
    private var roundYaw: Float = 0

    // a leap
    private var leapFrom = V3.zero, leapTo = V3.zero
    private var leapHigh: Float = 0.4

    // alarm
    private var threat: Body? = nil
    /// every large walker about, near or far: the ways it takes over the ground keep clear of them
    private var walkers: [Body] = []
    private var threatAt = V3.zero
    private var calmFor: Float = 0
    /// seconds since a walker last was near
    private var peace: Float = 100
    private var alarmLevel: Float = 0
    private var barkLeft: Float = 0
    private var callRate: Float = 1
    private var quietLeft: Float = 0
    /// how many more barks before it only watches, and the nearest the walker has come since
    private var barks = 0
    private var closest: Float = 0
    private var threatDist: Float = 0

    // the head
    private var gazeLeft: Float = 0
    private var gazeIn: Float = 20
    private var glanceLeft: Float = 0
    private var glanceAt: V3? = nil
    private var eyeAt = V3.zero
    private var night: Float = 0

    override var vel: V3 { get { moved } set { moved = newValue } }
    override var facing: V3 {
        get { super.facing }
        set {
            super.facing = newValue
            let f = super.facing
            yaw = atan2(f.x, f.z)
        }
    }
    override var alarm: Float { alarmLevel }
    override var mood: String { leg.rawValue }
    /// In a tree its body is small to the others: a langur on a branch is not in the way of a tiger walking under it.
    override var radius: Float { (aloft ? 0.1 : 0.22) * bodySize }
    override var reach: Float { (aloft ? 0.12 : 0.42) * bodySize }

    private var bodySize: Float { size.isFinite && size > 0 ? size : Langur.langurSpecies.size }
    /// world metres per model metre
    private var k: Float { modelScale }

    required init(_ birth: Birth) {
        dice = birth.dice
        myId = birth.id
        super.init(birth)
        var lk = ModelLook()
        lk.palette = ModelLookPalette(fill: Langur.fur, pale: Langur.pale, stripe: Langur.skin)
        lk.textureMix = 0.15
        lk.fill = Ramp(":-=+*x#", gamma: 0.9)
        lk.lumAmbient = 0.32
        lk.lumSun = 0.45
        lk.lumFacing = 0.4
        lk.partGap = 0.07
        lk.eyeColor = Langur.eyeDay
        look = lk
        aimLimit = 0.9
        // monkeys look in snaps: quick, with a soft start and stop
        lookReach = SIMD2(1.4, 1.2)
        lookPace = (5.4, 62)

        for other in birth.kin {
            if let l = other as? Langur {
                kin.append(l)
                l.kin.append(self)
            }
        }
        let world = birth.world
        learn(world.room)
        eyeAt = world.room.eye
        gazeIn = dice.range(8, 26)
        // the first ones sit on branches, one to a branch; the rest start on the ground
        let free = freePerches(world, near: nil)
        if !free.isEmpty {
            let pick = free.count > 1 && dice.uni() < 0.3 ? free[1] : free[0]
            sit(on: pick, world: world, t: dice.range(0.35, 0.55))
        } else {
            startOnGround(world)
        }
        place()
    }

    /// The branches thick enough for it and the trunks of the room.
    private func learn(_ room: Room) {
        perches = room.landmarks(.perch).filter { $0.radius >= 0.015 && simd_distance($0.a, $0.b) > 0.15 }
        trunks = room.landmarks(.trunk)
    }

    private func startOnGround(_ world: World) {
        let room = world.room
        let at = room.landmarks(.start(.ground)).first?.at ?? room.stand(room.eye)
        let p = room.stand(at + V3(dice.range(-1.5, 1.5), 0, dice.range(-0.8, 0.2)), radius: 0.3 * bodySize)
        origin = V3(p.x, room.ground(p.x, p.z), p.z)
        aloft = false
        leg = .ground
        foot = .idle
        fleeing = false
        holdLeft = dice.range(1, 3)
        goals = 1 + dice.int(3)
        yaw = dice.range(-1.2, 1.2) + (dice.uni() < 0.5 ? 0 : .pi)
        pitch = 0
        perchAt = -1
        play("idle", fade: 0)
    }

    // MARK: life

    override func wake(world: World) {
        learn(world.room)
        if perchAt >= perches.count { perchAt = -1 }
        if !(origin.x.isFinite && origin.y.isFinite && origin.z.isFinite) || (leg == .perch && perchAt < 0) {
            startOnGround(world)
        }
        place()
    }

    override func shove(_ by: V3) {
        // in a tree it holds on: a branch or the bark does not give way, and the one that walks into it goes round
        guard placed, !aloft else { return }
        let n = origin + by
        if n.x.isFinite && n.y.isFinite && n.z.isFinite {
            origin = n
            place()
        }
    }

    /// The body's centre from the model origin: what the scene sees as `pos`.
    private func place() {
        pos = V3(origin.x, origin.y + radius, origin.z)
        facing = V3(sin(yaw), 0, cos(yaw))
        bodyPitch = pitch
    }

    override func step(dt: Float, world: World) {
        let h = dt.isFinite && dt > 0 ? min(dt, 0.1) : 0
        let room = world.room
        eyeAt = room.eye
        night = clamp01(world.clock.night)
        // before its first step the troupe's start placement is ignored: it chose its own place
        placed = true
        if !(origin.x.isFinite && origin.y.isFinite && origin.z.isFinite && yaw.isFinite && pitch.isFinite) {
            startOnGround(world)
        }
        let was = origin
        if h > 0 {
            let went = (origin - (stepFrom ?? origin)) / h
            let lost = (moved.x - went.x) * sin(yaw) + (moved.z - went.z) * cos(yaw)
            heldBack = stepFrom != nil && lost.isFinite ? max(lost, 0) : 0
            stepFrom = origin
        }
        legTime += h
        sense(world, h)
        switch leg {
        case .perch, .groom, .alarm: perched(h, world)
        case .swing: swinging(world)
        case .down: down(h, world)
        case .up: up(h, world)
        case .leap: leaping(h, world)
        case .ground: ground(h, world)
        }
        // keep in the room as a walker is kept, so that the scene never has to move it
        place()
        let fit = room.fit(pos, radius: radius)
        if simd_distance(fit, pos) > 1e-4 {
            origin += fit - pos
            place()
        }
        moved = h > 0 ? (origin - was) / h : .zero
        advanceClips(h)
        aimHead(h, world)
        followLook(h)
        look.eyeColor = lerp(Langur.eyeDay, Langur.eyeNight, night)
    }

    // MARK: what is about

    /// A walker much larger than itself near enough to be a danger: the nearest, by its body alone.
    private func sense(_ world: World, _ dt: Float) {
        let me = bodySize
        let range: Float = (leg == .ground ? 1.6 : 1.1) * k
        var best: Body? = nil
        var bestD = Float.greatestFiniteMagnitude
        walkers.removeAll(keepingCapacity: true)
        for b in world.bodies where b.id != myId && b.species != Langur.langurSpecies.key && b.onGround {
            let big = (b.size > 1.25 * me && b.heft >= 2) || b.size > 2 * me
            guard big else { continue }
            // walking on the ground, not up a tree itself
            let g = world.room.ground(b.pos.x, b.pos.z)
            guard b.pos.y - g < 0.6 * b.size + 0.2 else { continue }
            walkers.append(b)
            let dx = b.pos.x - origin.x, dz = b.pos.z - origin.z
            let d = (dx * dx + dz * dz).squareRoot()
            let reachOut = range + 0.35 * b.size + (threat != nil ? 0.3 * k : 0)
            if d < reachOut && d < bestD {
                bestD = d
                best = b
            }
        }
        if let b = best {
            if threat == nil {
                // a new danger: it will bark two or three times, more if the walker keeps coming; one that was here a
                // moment ago is less of one
                barks = (peace < 25 ? 1 : 2) + dice.int(2)
                quietLeft = 0
                closest = bestD
            }
            threat = b
            threatAt = b.pos + V3(0, 0.25 * b.size, 0)
            threatDist = bestD
            calmFor = 0
            if bestD < closest - 0.6 * k {
                // it comes closer still: bark again
                closest = bestD
                barks = max(barks, 1 + dice.int(2))
            }
        } else if threat != nil {
            calmFor += dt
            if calmFor > 2.5 { threat = nil }
        }
        peace = threat != nil ? 0 : peace + dt
        // its own alarm: up at once, down slowly once the walker has gone; a walker that stays about and comes no
        // nearer is only watched, so the others need not stop for it
        let want: Float
        if threat == nil {
            want = 0
        } else if currentClip == "alarm" || currentClip == "alarm.perch" {
            want = 1
        } else if barks > 0 {
            want = 0.7
        } else {
            want = 0.3
        }
        let rate: Float = want > alarmLevel ? 6 : 0.6
        alarmLevel += (want - alarmLevel) * min(1, dt * rate)
        if alarmLevel < 0.01 { alarmLevel = 0 }
    }

    // MARK: on a branch

    private func perched(_ dt: Float, _ world: World) {
        guard perchAt >= 0, perchAt < perches.count else {
            startOnGround(world)
            return
        }
        let p = perches[perchAt]
        origin = seatPoint(p, perchT)
        // Follow a walker with the shoulders too, so the head doesn't hit
        // its yaw limit while the body keeps facing the other way.
        var bearing = seatYaw
        if threat != nil {
            let across = acrossYaw(p, at: origin)
            let to = threatAt - origin
            bearing = across + clampf(wrapAngle(atan2(to.x, to.z) - across), -0.8, 0.8)
        }
        yaw += wrapAngle(bearing - yaw) * (1 - exp(-dt * 3.2))
        pitch = 0

        if threat != nil && (leg == .alarm || barks > 0) {
            if leg != .alarm {
                leg = .alarm
                barkLeft = dice.range(3, 6.5)
                quietLeft = 0
                barks -= 1
                callFromPerch(fade: 0.2)
            }
            // it barks a while, watches a while, and barks again while the walker is still about
            if barkLeft > 0 {
                barkLeft -= dt
                if barkLeft <= 0 {
                    quietLeft = dice.range(2.5, 6)
                    play("perch.idle", fade: 0.4)
                }
            } else {
                quietLeft -= dt
                if quietLeft <= 0 {
                    if barks > 0 {
                        barks -= 1
                        barkLeft = dice.range(3, 6)
                        callFromPerch(fade: 0.25)
                    } else {
                        // done barking: it goes on with its life and keeps an eye on the walker
                        leg = .perch
                        fidgetLeft = dice.range(3, 7)
                        stayLeft = max(stayLeft, dice.range(8, 16))
                    }
                }
            }
            return
        }
        if leg == .alarm {
            // the walker has gone: it settles, and stays a while longer to be sure
            leg = .perch
            play("perch.idle", fade: 0.5)
            fidgetLeft = dice.range(4, 9)
            swingIn = max(swingIn, 4)
            stayLeft = max(stayLeft, dice.range(8, 16))
        }
        swingIn -= dt
        if swingIn <= 0 && threat == nil && gazeLeft <= 0 && canSwing(p, world) {
            swingIn = .infinity
            leg = .swing
            legTime = 0
            fromYaw = yaw
            toYaw = acrossYaw(p, at: origin)
            play("swing", fade: 0.35)
            return
        }
        stayLeft -= dt
        fidgetLeft -= dt
        if fidgetLeft <= 0 {
            if leg == .groom || dice.uni() < 0.4 {
                leg = .perch
                fidgetLeft = dice.range(6, 15)
                play("perch.idle", fade: 0.6)
                // a new way of sitting: a little more to one side
                seatYaw = sideYaw(p, at: origin)
            } else {
                leg = .groom
                fidgetLeft = dice.range(5, 12)
                play("groom", fade: 0.6)
            }
        }
        if currentClip != "perch.idle" && currentClip != "groom" {
            play(leg == .groom ? "groom" : "perch.idle", fade: 0.4)
        }
        if stayLeft <= 0 && gazeLeft <= 0 {
            decideFromPerch(world)
        }
    }

    // Fit whole calls to the bout so the jaw closes and the tail settles
    // before the quiet interval. Keep the alarm timing the other animals see.
    private func callFromPerch(fade: Float) {
        if let duration = compiled.asset.clips["alarm.perch"]?.duration, duration > 0, barkLeft > 0 {
            callRate = max(1, (barkLeft / duration).rounded()) * duration / barkLeft
        }
        play("alarm.perch", fade: fade)
    }

    // The keyed hands straddle the seat by 14 cm. The outer end of the
    // bough must clear both grips and the tail needs space below them.
    private func canSwing(_ p: Landmark, _ world: World) -> Bool {
        guard hasClip("swing"), p.radius >= 0.06 * k, p.radius <= 0.09 * k,
              simd_distance(p.a, p.b) * min(perchT, 1 - perchT) > 0.17 * k,
              abs(p.a.y - p.b.y) < 0.13 * simd_distance(p.a, p.b),
              origin.y - world.room.ground(origin.x, origin.z) > 1.7 * k else { return false }
        return !world.bodies.contains { body in
            guard body.id != myId, body.pos.y < origin.y else { return false }
            let d = body.pos - origin
            let clearance = 0.65 * k + body.radius + body.reach
            return d.x * d.x + d.z * d.z < clearance * clearance
        }
    }

    private func swinging(_ world: World) {
        guard perches.indices.contains(perchAt), let clip = compiled.asset.clips["swing"] else {
            startOnGround(world)
            return
        }
        // The clip moves the pelvis around the branch. Keep the root on
        // the seat and finish turning before either hand takes the load.
        origin = seatPoint(perches[perchAt], perchT)
        let square = smooth(0, 0.65, clipTime) * smooth(0, 0.65, clip.duration - clipTime)
        yaw = fromYaw + wrapAngle(toYaw - fromYaw) * square
        if clipTime >= clip.duration {
            leg = .perch
            seatYaw = fromYaw
            fidgetLeft = max(fidgetLeft, 4)
            stayLeft = max(stayLeft, 7)
            play("perch.idle", fade: 0)
        }
    }

    /// Off the branch: a leap to another, down the trunk to the ground, or a while longer here.
    private func decideFromPerch(_ world: World) {
        let r = dice.uni()
        if (r < 0.45 || threat != nil), hasClip("leap"), let to = leapTarget(world) {
            startLeap(to, world)
            return
        }
        // never down to the ground with a large walker about
        if r < 0.8, threat == nil, hasClip("climb"), let t = trunkIndex(of: perches[perchAt]) {
            startDown(trunk: t, world)
            return
        }
        stayLeft = dice.range(10, 25)
    }

    private func sit(on index: Int, world: World, t: Float) {
        perchAt = index
        perchT = t
        let p = perches[index]
        origin = seatPoint(p, t)
        seatYaw = sideYaw(p, at: origin)
        yaw = seatYaw
        pitch = 0
        aloft = true
        leg = .perch
        stayLeft = dice.range(18, 45)
        fidgetLeft = dice.range(3, 10)
        play("perch.idle", fade: 0)
    }

    /// The top of the branch at `t`, measured from its trunk end.
    private func seatPoint(_ p: Landmark, _ t: Float) -> V3 {
        let (inner, outer) = ends(p)
        let c = inner + (outer - inner) * clampf(t, 0, 1)
        return c + V3(0, p.radius, 0)
    }

    /// The branch's two ends: the one at its trunk first.
    private func ends(_ p: Landmark) -> (V3, V3) {
        var dA = Float.greatestFiniteMagnitude, dB = Float.greatestFiniteMagnitude
        for t in trunks {
            dA = min(dA, axisDistance(t, p.a))
            dB = min(dB, axisDistance(t, p.b))
        }
        return dB < dA ? (p.b, p.a) : (p.a, p.b)
    }

    /// How far a point is from a trunk's axis, across the ground.
    private func axisDistance(_ t: Landmark, _ q: V3) -> Float {
        let c = axisPoint(t, q.y)
        let dx = q.x - c.x, dz = q.z - c.z
        return (dx * dx + dz * dz).squareRoot()
    }

    /// The point on a trunk's axis at height `y`.
    private func axisPoint(_ t: Landmark, _ y: Float) -> V3 {
        let dy = t.b.y - t.a.y
        let s = abs(dy) > 1e-4 ? (y - t.a.y) / dy : 0
        return t.a + (t.b - t.a) * s
    }

    /// Across the branch, turned to the eye's side: the way it faces when it sits.
    /// How it sits: turned well round from facing the eye, so that it shows in three-quarter or near profile, the
    /// black face, the arms and the long hanging tail apart, never the front-on blob a seated monkey makes.
    private func sideYaw(_ p: Landmark, at: V3) -> Float {
        let side: Float = dice.uni() < 0.5 ? -1 : 1
        return acrossYaw(p, at: at) + side * dice.range(0.75, 1.05)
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

    /// The trunk a branch grows from, if it is near one.
    private func trunkIndex(of p: Landmark) -> Int? {
        var best: Int? = nil
        var bestD = Float.greatestFiniteMagnitude
        for (i, t) in trunks.enumerated() {
            let d = min(axisDistance(t, p.a), axisDistance(t, p.b)) - t.radius
            if d < 0.35 && d < bestD && p.a.y > t.a.y && p.a.y < t.b.y {
                bestD = d
                best = i
            }
        }
        return best
    }

    /// Branches no other langur sits on or is going to, with nothing of its size on them, nearest first to `near`.
    /// `overBirds`: one with only a light bird on it counts too, as the bird makes way for a climber.
    private func freePerches(_ world: World, near: V3?, overBirds: Bool = false) -> [Int] {
        var out: [(Int, Float)] = []
        for (i, p) in perches.enumerated() {
            if kin.contains(where: { $0.perchAt == i && $0.leg != .ground }) { continue }
            let seat = seatPoint(p, 0.45)
            var taken = false
            for b in world.bodies where b.id != myId && b.size > 0.5 * bodySize {
                if overBirds && b.heft < 0.5 * Langur.langurSpecies.heft { continue }
                if simd_distance(b.pos, seat) < 0.7 * bodySize + b.radius { taken = true }
            }
            if taken { continue }
            // a branch the room would not hold it on is no use
            let at = seat + V3(0, 0.1 * bodySize, 0)
            if simd_distance(world.room.fit(at, radius: 0.1 * bodySize), at) > 0.01 { continue }
            let d = near.map { simd_distance($0, seat) } ?? Float(i)
            out.append((i, d))
        }
        return out.sorted { $0.1 < $1.1 }.map(\.0)
    }

    // MARK: a leap

    private func leapTarget(_ world: World) -> Int? {
        let here = origin
        let free = freePerches(world, near: here).filter { i in
            let d = simd_distance(seatPoint(perches[i], 0.45), here)
            return i != perchAt && d > 0.8 && d < 4.2 * max(k, 0.5)
        }
        guard !free.isEmpty else { return nil }
        return free[dice.int(min(free.count, 2))]
    }

    private func startLeap(_ to: Int, _ world: World) {
        leapFrom = origin
        perchAt = to
        perchT = dice.range(0.35, 0.55)
        leapTo = seatPoint(perches[to], perchT)
        let d = simd_distance(leapFrom, leapTo)
        leapHigh = 0.25 * k + 0.18 * d
        fromYaw = yaw
        toYaw = atan2(leapTo.x - leapFrom.x, leapTo.z - leapFrom.z)
        seatYaw = sideYaw(perches[to], at: leapTo)
        leg = .leap
        legTime = 0
        play("leap", fade: 0.25)
    }

    private func leaping(_ dt: Float, _ world: World) {
        guard let clip = compiled.asset.clips["leap"], currentClip == "leap" else {
            arrive(world)
            return
        }
        let t = clipTime
        // the crouch: it turns to where it goes; the flight: it is carried along the arc; the catch: it turns to sit
        let fly = clampf((t - 0.32) / 0.66, 0, 1)
        // even along the arc, but for a tenth of a second of push at the start and of give at the catch
        let push: Float = 0.15
        let ends = min(fly, 1 - fly, push)
        let slip = ends * ends / (2 * push * (1 - push))
        let u = fly < push ? slip : fly > 1 - push ? 1 - slip : (fly - push / 2) / (1 - push)
        origin = lerp(leapFrom, leapTo, u) + V3(0, leapHigh * 4 * u * (1 - u), 0)
        let catchEnd = clip.duration - 0.06
        // a turn of more than a quarter takes longer, never faster than 6.4 rad/s
        let out = wrapAngle(toYaw - fromYaw), back = wrapAngle(seatYaw - toYaw)
        yaw = fromYaw + out * smooth(0, max(0.36, abs(out) * 1.5 / 6.4), t)
        yaw += back * smooth(0.96, 0.96 + max(catchEnd - 0.96, abs(back) * 1.5 / 6.4), t)
        // the body follows the arc a little: up on the way out, down to the catch. It rears into it as the legs
        // push off, and levels out over the catch
        pitch = clampf(0.6 * (1 - 2 * u) * (leapHigh * 4) / max(simd_distance(leapFrom, leapTo), 0.3), -0.5, 0.5)
            * smooth(0.16, 0.42, t) * smooth(1.3, 0.92, t)
        if t >= catchEnd { arrive(world) }
    }

    /// On the new branch.
    private func arrive(_ world: World) {
        guard perchAt >= 0, perchAt < perches.count else {
            startOnGround(world)
            return
        }
        origin = seatPoint(perches[perchAt], perchT)
        pitch = 0
        leg = .perch
        swingIn = 12
        stayLeft = dice.range(15, 40)
        fidgetLeft = dice.range(3, 8)
        play("perch.idle", fade: 0.4)
        if dice.uni() < 0.5 { gazeIn = min(gazeIn, dice.range(1, 4)) }
    }

    // MARK: down the trunk

    private func climbSide(_ t: Landmark, toward: V3?) -> V3 {
        let c = axisPoint(t, t.a.y + 1)
        let toEye = norm(V3(eyeAt.x - c.x, 0, eyeAt.z - c.z), V3(0, 0, 1))
        let across = V3(toEye.z, 0, -toEye.x)
        var s: Float = dice.uni() < 0.5 ? 1 : -1
        if let w = toward {
            let d = V3(w.x - c.x, 0, w.z - c.z)
            s = d.x * across.x + d.z * across.z >= 0 ? 1 : -1
        }
        // on the side of the trunk, most of the way round from the eye: it shows in profile against the bark
        return norm(toEye * 0.45 + across * s, toEye)
    }

    private func startDown(trunk ti: Int, _ world: World) {
        let t = trunks[ti]
        trunkAt = ti
        let (_, outer) = ends(perches[perchAt])
        side = climbSide(t, toward: outer)
        perchAt = -1
        leg = .down
        phase = 0
        legTime = 0
        fromAt = origin
        fromYaw = yaw
        fromPitch = 0
        let y = origin.y - 0.2 * bodySize
        toAt = axisPoint(t, y) + side * t.radius
        // head first down the bark, the back to the outside
        toYaw = atan2(side.x, side.z)
        toPitch = -.pi / 2
        moveLen = 0.9
        play("climb", fade: 0.3)
        climbRate = 0.5
    }

    private func down(_ dt: Float, _ world: World) {
        guard trunkAt >= 0, trunkAt < trunks.count else {
            startOnGround(world)
            return
        }
        let t = trunks[trunkAt]
        switch phase {
        case 0:
            // from the branch onto the bark
            if blend(dt) {
                phase = 1
                climbRate = 1
                climbTo = world.room.ground(origin.x, origin.z) + 0.55 * bodySize
            }
        case 1:
            let v = max(clipSpeedOf("climb"), 0.3 * k)
            let y = max(origin.y - v * dt, climbTo)
            origin = axisPoint(t, y) + side * t.radius
            if y <= climbTo + 1e-4 {
                phase = 2
                legTime = 0
                fromAt = origin
                fromYaw = yaw
                fromPitch = pitch
                let out = axisPoint(t, origin.y) + side * (t.radius + 0.5 * bodySize)
                toAt = V3(out.x, world.room.ground(out.x, out.z), out.z)
                toYaw = yaw
                toPitch = 0
                moveLen = 0.7
                climbRate = 0.6
            }
        default:
            // off the bark onto the ground
            if legTime > 0.35 && currentClip == "climb" { play("walk", fade: 0.35) }
            if blend(dt) {
                aloft = false
                leg = .ground
                foot = .idle
                goals = 1 + dice.int(3)
                holdLeft = dice.range(0.8, 2.5)
                stayLeft = dice.range(18, 40)
                play("idle", fade: 0.3)
            }
        }
    }

    /// One step of a move from `fromAt` to `toAt`; true when it is done.
    private func blend(_ dt: Float) -> Bool {
        let s = clamp01(legTime / max(moveLen, 0.05))
        let e = smooth(0, 1, s)
        origin = lerp(fromAt, toAt, e)
        yaw = fromYaw + wrapAngle(toYaw - fromYaw) * e
        pitch = lerp(fromPitch, toPitch, e)
        return s >= 1
    }

    // MARK: up the trunk

    private func startUp(trunk ti: Int, perch pi: Int, _ world: World) {
        let t = trunks[ti]
        trunkAt = ti
        perchAt = pi
        perchT = dice.range(0.35, 0.55)
        let (_, outer) = ends(perches[pi])
        side = climbSide(t, toward: outer)
        let base = axisPoint(t, t.a.y) + side * (t.radius + 0.5 * bodySize)
        goal = world.room.stand(base, radius: 0.3 * bodySize)
        leg = .up
        fleeing = false
        phase = 0
        legTime = 0
        atBark = false
        holds = 0
        pace = walkSpeed * (threat != nil ? 1.3 : dice.range(0.75, 0.95))
        play("walk", fade: 0.3)
    }

    private func up(_ dt: Float, _ world: World) {
        guard trunkAt >= 0, trunkAt < trunks.count, perchAt >= 0, perchAt < perches.count else {
            startOnGround(world)
            return
        }
        let t = trunks[trunkAt]
        let room = world.room
        switch phase {
        case 0:
            // to the foot of the trunk, then face it
            if !atBark { atBark = walk(toward: goal, dt, room, stopAt: 0.12 * k) }
            let nudged = heldBack > 0.01 && simd_distance(V3(goal.x, 0, goal.z), V3(origin.x, 0, origin.z)) < 0.3 * k
            if !atBark && (holds > 0 || nudged) {
                // something stands before the trunk: it goes up the side it has got to, or leaves it for now
                let axis = axisPoint(t, origin.y)
                let out = V3(origin.x - axis.x, 0, origin.z - axis.z)
                if simd_length(out) < t.radius + 1.3 * bodySize {
                    side = norm(out, side)
                    atBark = true
                } else if holds > 2 {
                    closedTrunk = trunkAt
                    perchAt = -1
                    leg = .ground
                    speed = 0
                    watch()
                    return
                }
            }
            if atBark || legTime > 25 {
                let face = atan2(-side.x, -side.z)
                yaw = approachAngle(yaw, face, dt * 4)
                speed = 0
                if abs(wrapAngle(face - yaw)) < 0.08 || legTime > 28 {
                    closedTrunk = -1
                    phase = 1
                    legTime = 0
                    fromAt = origin
                    fromYaw = yaw
                    fromPitch = 0
                    let y = room.ground(origin.x, origin.z) + 0.2 * bodySize
                    toAt = axisPoint(t, y) + side * t.radius
                    toYaw = face
                    toPitch = .pi / 2
                    moveLen = 0.7
                    aloft = true
                    climbRate = 0.6
                    play("climb", fade: 0.3)
                }
            }
        case 1:
            if blend(dt) {
                phase = 2
                climbRate = 1
                climbTo = seatPoint(perches[perchAt], perchT).y - 0.55 * bodySize
            }
        case 2:
            let v = max(clipSpeedOf("climb"), 0.3 * k)
            let y = min(origin.y + v * dt, climbTo)
            origin = axisPoint(t, y) + side * t.radius
            if y >= climbTo - 1e-4 {
                phase = 3
                legTime = 0
                fromAt = origin
                fromYaw = yaw
                fromPitch = pitch
                toAt = seatPoint(perches[perchAt], perchT)
                seatYaw = sideYaw(perches[perchAt], at: toAt)
                toYaw = seatYaw
                toPitch = 0
                moveLen = 0.9
                climbRate = 0.5
            }
        default:
            if legTime > 0.45 && currentClip == "climb" { play("perch.idle", fade: 0.4) }
            if blend(dt) { arrive(world) }
        }
    }

    // MARK: on the ground

    private func ground(_ dt: Float, _ world: World) {
        let room = world.room
        pitch = 0
        aloft = false
        origin.y = room.ground(origin.x, origin.z)
        stayLeft -= dt
        // a few short bouts with quiet between, as on a branch: a walker that stays about after that is only watched
        quietLeft -= dt
        if threat != nil && barks > 0 && quietLeft <= 0 && foot != .alarm && !fleeing {
            foot = .alarm
            speed = 0
            barks -= 1
            holdLeft = dice.range(2, 3.5)
            play("alarm", fade: 0.2)
        }
        switch foot {
        case .alarm:
            // it turns to the walker and barks, then gets away from it
            if let b = threat {
                yaw = approachAngle(yaw, atan2(b.pos.x - origin.x, b.pos.z - origin.z), dt * 3)
            }
            holdLeft -= dt
            if holdLeft <= 0 {
                quietLeft = dice.range(4, 8)
                if threat != nil {
                    getAway(world)
                } else {
                    watch()
                }
            }
        case .walk:
            if walk(toward: goal, dt, room, stopAt: 0.25 * k) || legTime > 20 || holds > 1 {
                speed = 0
                if fleeing {
                    fleeing = false
                    watch()
                } else if dice.uni() < 0.4 && hasClip("sit") {
                    foot = .sit
                    holdLeft = dice.range(5, 12)
                    phase = 0
                    play("sit", fade: 0.3)
                } else {
                    foot = .idle
                    holdLeft = dice.range(1.5, 5)
                    play("idle", fade: 0.35)
                }
            }
        case .idle:
            if let b = threat {
                yaw = approachAngle(yaw, atan2(b.pos.x - origin.x, b.pos.z - origin.z), dt * 1.5)
            }
            holdLeft -= dt
            if holdLeft <= 0 { nextOnGround(world) }
        case .sit:
            holdLeft -= dt
            if phase == 0, clipDone("sit") {
                phase = 1
                play("sit.idle", fade: 0.3)
            } else if phase == 1, holdLeft <= 0 {
                phase = 2
                play("stand", fade: 0.3)
            } else if phase == 2, clipDone("stand") {
                foot = .idle
                holdLeft = dice.range(0.5, 1.5)
                play("idle", fade: 0.3)
            }
        }
    }

    /// It stands and looks about, or at the walker while there is one.
    private func watch() {
        foot = .idle
        holdLeft = dice.range(2, 4)
        play("idle", fade: 0.4)
    }

    /// Away from the walker: up a trunk with a branch to sit on, else off over the bed. Where neither leads further
    /// from it, it stays and watches, and thinks again in a moment.
    private func getAway(_ world: World) {
        legTime = 0
        if let c = climbable(world) {
            startUp(trunk: c.0, perch: c.1, world)
        } else if let to = refuge(world.room) {
            goal = to
            foot = .walk
            fleeing = true
            pace = walkSpeed * 1.7
            play("walk", fade: 0.2)
        } else {
            watch()
        }
    }

    private func nextOnGround(_ world: World) {
        if threat != nil {
            getAway(world)
            return
        }
        legTime = 0
        if stayLeft <= 0 || goals <= 0, let c = climbable(world) {
            startUp(trunk: c.0, perch: c.1, world)
            return
        }
        goals -= 1
        goal = groundGoal(world.room)
        foot = .walk
        pace = walkSpeed * dice.range(0.7, 0.95)
        play("walk", fade: 0.3)
    }

    /// A trunk with a free branch on it, the nearest; not one a walker is in the way of. A branch with a bird on it
    /// will do when there is no other: the birds sleep on them all night.
    private func climbable(_ world: World) -> (Int, Int)? {
        if let c = climbable(freePerches(world, near: origin)), c.0 != closedTrunk { return c }
        return climbable(freePerches(world, near: origin, overBirds: true))
    }

    private func climbable(_ free: [Int]) -> (Int, Int)? {
        var best: (Int, Int)? = nil
        var bestD = Float.greatestFiniteMagnitude
        for pi in free {
            guard let ti = trunkIndex(of: perches[pi]) else { continue }
            let t = trunks[ti]
            if !clearOfWalkers(t.a) { continue }
            let d = simd_distance(V3(t.a.x, 0, t.a.z), V3(origin.x, 0, origin.z)) + (ti == closedTrunk ? 100 : 0)
            if d < bestD {
                bestD = d
                best = (ti, pi)
            }
        }
        return best
    }

    /// Whether the straight way from here to `to` keeps out of every walker's reach, where it is now and where its next
    /// steps take it; a way that only leads out of its reach is clear.
    private func clearOfWalkers(_ to: V3) -> Bool {
        for b in walkers {
            let near = 0.35 * b.size + 0.4 * k
            for ahead: Float in [0, 1, 2] {
                let at = b.pos + b.vel * ahead
                if wayDistance(at, to) < min(near, flat(at, origin) - 0.02) { return false }
            }
        }
        return true
    }

    /// The distance between two points over the ground.
    private func flat(_ a: V3, _ b: V3) -> Float {
        let dx = a.x - b.x, dz = a.z - b.z
        return (dx * dx + dz * dz).squareRoot()
    }

    /// How near the straight way from here to `to` passes to `p`, over the ground.
    private func wayDistance(_ p: V3, _ to: V3) -> Float {
        let w = V3(to.x - origin.x, 0, to.z - origin.z)
        let u = clamp01(simd_dot(V3(p.x - origin.x, 0, p.z - origin.z), w) / max(simd_length_squared(w), 1e-6))
        return flat(p, origin + w * u)
    }

    /// Where it bounds off to from the walker: in view, dry, no trunk in the way, and further from the walker than here.
    private func refuge(_ room: Room) -> V3? {
        guard let b = threat else { return nil }
        let water = room.landmarks(.water).first
        let here = flat(b.pos, origin)
        var best: V3? = nil
        var bestScore = -Float.greatestFiniteMagnitude
        for i in 0..<16 {
            let a = (Float(i) + dice.range(0, 1)) * (.pi / 8)
            let p = room.stand(origin + V3(sin(a), 0, cos(a)) * (dice.range(1.4, 2.8) * k), radius: 0.4 * bodySize)
            let gain = min(flat(b.pos, p), flat(b.pos + b.vel * 2, p)) - here
            guard gain > 0.4 * k, flat(p, origin) > 0.6 * k, clearOfWalkers(p) else { continue }
            if let w = water, w.spread(p.x, p.z) < 1.1 { continue }
            let walled = trunks.contains { t in
                wayDistance(t.a, p) < min(t.radius + 0.35 * bodySize, flat(t.a, origin) - 0.02)
            }
            if walled { continue }
            // no deeper into the forest than it must: it is small, and lost to sight there
            let score = min(gain, 2 * k) - 0.4 * max(origin.z - p.z, 0) + dice.range(0, 0.3 * k)
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    /// Somewhere on the bed near the trees, out of the water, a fair way from where it is.
    private func groundGoal(_ room: Room) -> V3 {
        let water = room.landmarks(.water).first
        var best = origin
        var bestScore = -Float.greatestFiniteMagnitude
        for _ in 0..<10 {
            var p: V3
            // about the foot of the trees, and towards the eye rather than back into the forest
            p = origin + V3(dice.range(-1.4, 1.4), 0, dice.range(-0.2, 1.1)) * k
            p = room.stand(p, radius: 0.4 * bodySize)
            var score = dice.range(0, 1)
            if let w = water, w.spread(p.x, p.z) < 1.25 { score -= 5 }
            for t in trunks where axisDistance(t, V3(p.x, t.a.y + 0.5, p.z)) < t.radius + 0.35 * bodySize { score -= 3 }
            let d = simd_distance(V3(p.x, 0, p.z), V3(origin.x, 0, origin.z))
            score += min(d, 2.5 * k) * 0.6
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    /// Walks toward `to`, turning as it goes; true when it is there.
    @discardableResult
    private func walk(toward to: V3, _ dt: Float, _ room: Room, stopAt: Float) -> Bool {
        let dx = to.x - origin.x, dz = to.z - origin.z
        let d = (dx * dx + dz * dz).squareRoot()
        if to != walkTo {
            walkTo = to
            meantWay = 0
            madeWay = 0
            holds = 0
            roundLeft = 0
        }
        if d < stopAt { return true }
        var want = atan2(dx, dz)
        // held by a body in its way: a few steps along its flank, towards the end nearer to where it is going
        let kept = 1 - min(dt / 0.8, 1)
        meantWay = meantWay * kept + speed * dt
        madeWay = madeWay * kept + (speed - heldBack) * dt
        if meantWay - madeWay > max(0.3 * speed, 0.005 * k) && madeWay < 0.5 * meantWay {
            meantWay = 0
            madeWay = 0
            holds += 1
            roundLeft = 1.2
            var along = threat.map { $0.facing } ?? V3(cos(want), 0, -sin(want))
            if along.x * dx + along.z * dz < 0 { along = -along }
            if holds % 2 == 0 { along = -along }
            roundYaw = atan2(along.x, along.z)
        }
        if roundLeft > 0 {
            roundLeft -= dt
            want = roundYaw
        }
        yaw = approachAngle(yaw, want, dt * 3.2)
        let turn = abs(wrapAngle(want - yaw))
        let target = pace * smooth(0, 0.5 * k, d) * (1 - 0.8 * min(turn / 1.5, 1))
        speed += (target - speed) * min(1, dt * 4)
        if !(speed >= 0) { speed = 0 }
        var next = origin + V3(sin(yaw), 0, cos(yaw)) * (speed * dt)
        next = room.fit(V3(next.x, room.ground(next.x, next.z) + radius, next.z), radius: radius)
        origin = V3(next.x, room.ground(next.x, next.z), next.z)
        if currentClip != "walk" && speed > 0.05 * k { play("walk", fade: 0.3) }
        return false
    }

    private func clipDone(_ name: String) -> Bool {
        guard let clip = compiled.asset.clips[name] else { return true }
        guard currentClip == name else { return false }
        return clipTime >= clip.duration - 0.04
    }

    /// The world speed of a clip with a speed, whether it plays or not.
    private func clipSpeedOf(_ name: String) -> Float {
        let sp = compiled.asset.clips[name]?.speed ?? 0
        return sp.isFinite && sp > 0 ? sp * modelScale : 0
    }

    override func clipRate(_ name: String) -> Float {
        if name == "alarm.perch" { return callRate }
        if name == "walk" {
            let w = walkSpeed
            return w > 1e-4 ? clampf(max(speed - heldBack, 0.15 * w) / w, 0.1, 2) : 1
        }
        if name == "climb" { return climbRate }
        return super.clipRate(name)
    }

    // MARK: the head

    /// Where it looks: at the walker that alarms it, at you now and then, or a glance about.
    private func aimHead(_ dt: Float, _ world: World) {
        var target: V3? = nil
        var weight: Float = 0
        let still = leg == .perch || leg == .groom || leg == .alarm || (leg == .ground && foot != .walk)
        if threat != nil && (leg == .alarm || leg == .perch || (leg == .ground && (foot == .alarm || foot == .idle))) {
            target = threatAt
            weight = 1
        } else if still {
            gazeIn -= dt
            if gazeLeft > 0 {
                gazeLeft -= dt
                target = eyeAt
                weight = 1
            } else if gazeIn <= 0 {
                gazeIn = dice.range(14, 40)
                gazeLeft = dice.range(2.5, 5.5)
            } else if leg != .groom {
                glanceLeft -= dt
                if glanceLeft <= 0 {
                    glanceLeft = dice.range(1.5, 4.5)
                    let a = yaw + dice.range(-1.3, 1.3)
                    glanceAt = dice.uni() < 0.3 ? nil
                        : origin + V3(sin(a), dice.range(-0.6, 0.5), cos(a)) * (3 * k)
                }
                if let g = glanceAt {
                    target = g
                    weight = 0.8
                }
            }
        } else {
            gazeLeft = 0
        }
        if let t = target { lookTarget = t }
        let rate: Float = 4
        lookWeight += ((target == nil ? 0 : weight) - lookWeight) * min(1, dt * rate)
        if target == nil && lookWeight < 0.02 {
            lookWeight = 0
            lookTarget = nil
        }
    }

    // MARK: characters

    override func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        var out = super.cell(patch)
        let p = patch.par
        let z = p.z
        let l = patch.lum.isFinite ? clamp01(patch.lum) : 0
        if z >= 1.5 && z <= 3.5 {
            // the nostrils and the mouth line, small and dark on the black face
            out = z < 2.5 ? (ch("v"), Langur.skin * 0.9) : (ch("-"), Langur.skin * 0.8)
        } else if abs(z) < 0.25, let mask = compiled.asset.mask {
            let m = maskTexel(mask, p.x, p.y)
            if m.x > 0.5 {
                // the black skin of face, ears, hands and feet: a solid dark mass, not stripes, so that the face is
                // a dark hole framed by the pale brow and ruff with the two amber eyes in it
                let rimmed = out.glyph == ch("(") || out.glyph == ch(")") || out.glyph == ch("/")
                    || out.glyph == ch("\\") || out.glyph == ch("_") || out.glyph == ch("-")
                out = (rimmed ? out.glyph : Langur.skinRamp.glyph(l), Langur.skin * (0.75 + 0.7 * l))
            } else if m.y > 0.5 {
                // the pale brow, ruff and belly: lighter in ink, brighter in colour than the grey fur
                let rimmed = out.glyph == ch("(") || out.glyph == ch(")") || out.glyph == ch("/")
                    || out.glyph == ch("\\") || out.glyph == ch("_") || out.glyph == ch("-")
                if !rimmed { out.glyph = Langur.paleRamp.glyph(l) }
            }
        }
        // a side hero is small and sits in the trees, among the haze: it is lifted over the muted scenery
        if !(z >= 0.5 && z <= 1.5) {
            let c = out.color * 1.3
            out.color = V3(min(c.x, 1), min(c.y, 1), min(c.z, 1))
        }
        guard night > 0.01 else { return out }
        if z >= 0.5 && z <= 1.5 { return out }
        let c = out.color
        let lum = simd_dot(c, V3(0.3, 0.59, 0.11))
        let cool = V3(0.6, 0.7, 1.0) * lum
        return (out.glyph, lerp(c, cool, 0.4 * night) * (1 - 0.1 * night))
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
