// Galley V2 art. Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The Bengal tiger. A long, low body of rings round a bending spine, heavy at the shoulders; a broad head of its own
/// with a cheek ruff, short round ears and a jaw that opens to yawn; four thick legs that walk in four beats; a long
/// ringed tail with a dark tip. Its near-black stripes are marks: strokes that run the way the stripe runs.
///
/// What it does: it patrols the stream bed, sniffs a trunk, sits, lies down on the sand, wades into the pool and
/// lies in it with head and shoulders out, yawns, turns its ears, flicks its tail, looks up at anything alarmed above
/// it, and now and then turns its head to the eye and looks at you.
final class Tiger: Creature {
    static let species = Species(
        key: "tiger", name: "tiger", names: "tigers", title: "Tiger",
        about: "The Bengal tiger: it patrols the stream bed, sniffs the trunks, lies down in the pool to cool, "
            + "and now and then looks at you.",
        realms: [.ground], home: [.jungle], size: 1.9,
        // the stage is a patch of ground about 1.6 m across: a tiger of 0.8 m fits on it whole, for a close look
        sizes: [.stage: 0.8], most: 3, parts: Tiger.partCount, heft: 4)

    // MARK: parts

    static let pBody = 0, pHead = 1, pJaw = 2, pEar = 3, pLeg = 5, pTail = 9, pWhisker = 10, pDot = 11, pMouth = 12
    static let partCount = 13

    // what a dot is, in par.z
    static let dEye: Float = 1, dShut: Float = 2, dSpot: Float = 3, dFang: Float = 4, dNose: Float = 5

    // MARK: colours

    static let orange = rgb(240, 130, 30)
    static let deep = rgb(196, 84, 20)
    static let cream = rgb(246, 206, 150)
    static let white = rgb(238, 232, 220)
    static let stripe = rgb(66, 36, 22)
    static let earBack = rgb(52, 34, 26)
    static let eyeDay = rgb(250, 214, 96)
    static let eyeNight = rgb(170, 246, 160)
    static let nose = rgb(206, 120, 104)
    static let mouthTint = rgb(150, 52, 56)
    static let whiskerTint = rgb(232, 228, 216)
    /// the fur, light to heavy
    static let fur: [UInt8] = Array(":=+*x%#&8".utf8)

    // MARK: state

    var size: Float
    private let id: Int
    private var dice: RNG
    /// the ground under its shoulders and under its hips: the hips follow the shoulders round a turn
    private var front = V3(0.5, 0, 0)
    private var rear = V3(-0.5, 0, 0)
    private var lift: Float = 0.25
    private var yaw: Float = 0
    private var yawRate: Float = 0
    private var speed: Float = 0
    private(set) var vel = V3.zero

    private struct Foot {
        var at: V3
        var from: V3
        var swing: Float = 1
        var span: Float = 0.4
        var lift: Float = 0.08
        let side: Float
        let fore: Bool
        let offset: Float
    }
    private var feet: [Foot] = []
    /// the walk: one turn of it is one stride of every foot
    private var gait: Float = 0
    private static let duty: Float = 0.68

    /// how far down it is: the hips and the shoulders lie down one after the other; and how far it sits
    private var lieR: Float = 0, lieF: Float = 0, sitW: Float = 0
    private var lieGoal: Float = 0, sitGoal: Float = 0

    private var headYaw: Float = 0, headPitch: Float = -0.25
    private var lookYaw: Float = 0, lookPitch: Float = 0
    private var lookLeft: Float = 0
    private var jaw: Float = 0
    private var yawnLeft: Float = 0
    private var yawnIn: Float = 14
    private var blinkLeft: Float = 0
    private var blinkIn: Float = 3
    private var ears: [Float] = [0.2, 0.2]
    private var earGoal: [Float] = [0.2, 0.2]
    private var earIn: [Float] = [2, 3.5]
    private var flick: Float = 0, flickV: Float = 0, flickIn: Float = 3
    private var tailUp: Float = 0
    private var gazeLeft: Float = 0
    private var gazeIn: Float = 30
    private var alarmLeft: Float = 0
    private var alarmAt = V3.zero
    private var sniffAt = V3.zero
    private var time: Float = 0
    private var night: Float = 0

    enum Leg: String { case walk, look, stand, sit, lie, sniff, soak }
    private enum Plan { case patrol, sniff, pool, out }
    private var leg = Leg.walk
    private var plan = Plan.patrol
    private var goal = V3.zero
    private var waypoints: [V3] = []
    private var legTime: Float = 0
    private var holdLeft: Float = 0
    private var walkSpeed: Float = 0.5
    private var lastRest = Leg.walk
    private var sinceSniff = 1
    private var sincePool = 1

    var mood: String { leg.rawValue }
    var facing: V3 { axis() }
    var radius: Float { 0.13 * size }
    var reach: Float { 0.3 * size }
    private var k: Float { (size.isFinite && size > 0 ? size : 1.9) / 1.9 }

    var pos: V3 {
        get {
            let m = (front + rear) * 0.5
            return V3(m.x, lift, m.z)
        }
        set {
            let p = pos
            if p.x.isFinite && p.z.isFinite && newValue.x.isFinite && newValue.z.isFinite {
                let d = V3(newValue.x - p.x, 0, newValue.z - p.z)
                front += d
                rear += d
                for i in feet.indices {
                    feet[i].at += d
                    feet[i].from += d
                }
            } else {
                let f = axis()
                front = newValue + f * (0.5 * k)
                rear = newValue - f * (0.5 * k)
            }
            lift = newValue.y
        }
    }

    init(_ birth: Birth) {
        size = birth.size
        id = birth.id
        dice = birth.dice
        let room = birth.world.room
        let kk = size / 1.9
        let start = room.landmarks(.start(.ground)).first?.at ?? room.stand(room.eye)
        var at = start
        if birth.index > 0 {
            let side: Float = birth.index % 2 == 0 ? -1 : 1
            at = start + V3(side * 2.4 * kk * Float((birth.index + 1) / 2), 0, -0.6 * kk * Float(birth.index))
        }
        if birth.scattered { at = room.somewhereOnGround(&dice) }
        at = room.stand(at, radius: 1.2 * kk)
        yaw = dice.uni() < 0.5 ? 0 : .pi
        yaw += dice.range(-0.25, 0.25)
        let f = V3(cos(yaw), 0, sin(yaw))
        front = at + f * (0.5 * kk)
        rear = at - f * (0.5 * kk)
        front.y = room.ground(front.x, front.z)
        rear.y = room.ground(rear.x, rear.z)
        lift = room.ground(at.x, at.z) + 0.13 * size
        let s = Tiger.sideOf(f)
        let offs: [Float] = [0.25, 0.75, 0.0, 0.5]
        for i in 0..<4 {
            let fore = i < 2
            let side: Float = i % 2 == 0 ? -1 : 1
            var p = (fore ? front : rear) + s * (side * 0.12 * kk)
            p.y = room.ground(p.x, p.z)
            feet.append(Foot(at: p, from: p, side: side, fore: fore, offset: offs[i]))
        }
        gait = dice.uni()
        gazeIn = dice.range(10, 26)
        yawnIn = dice.range(8, 30)
        walkSpeed = dice.range(0.42, 0.56)
        goal = patrolPoint(room)
    }

    // MARK: life

    func step(dt: Float, world: World) {
        let room = world.room
        time = world.time
        night = world.clock.night
        if !(front.x.isFinite && front.z.isFinite && rear.x.isFinite && rear.z.isFinite && yaw.isFinite && speed.isFinite) {
            let p = room.stand(room.eye)
            front = p + V3(0.5 * k, 0, 0)
            rear = p - V3(0.5 * k, 0, 0)
            yaw = 0
            yawRate = 0
            speed = 0
            for i in feet.indices {
                feet[i].at = feet[i].fore ? front : rear
                feet[i].from = feet[i].at
                feet[i].swing = 1
            }
        }
        react(world, dt)
        think(dt, world)
        move(dt, room, world)
        stepFeet(dt, room)
        settlePose(dt)
        fidget(dt, world)
        let m = (front + rear) * 0.5
        let g = room.ground(m.x, m.z)
        lift = (g.isFinite ? g : 0) + radius
    }

    /// Anything alarmed near it: it stops and looks up at it.
    private func react(_ world: World, _ dt: Float) {
        alarmLeft = max(alarmLeft - dt, 0)
        if let b = world.nearest(to: pos, not: id, where: { $0.alarm > 0.5 }), simd_distance(b.pos, pos) < 10 * k {
            if alarmLeft < 1 { alarmLeft = dice.range(2.5, 4.5) }
            alarmAt = b.pos
        }
    }

    private func think(_ dt: Float, _ world: World) {
        let room = world.room
        legTime += dt
        switch leg {
        case .walk:
            let to = goal - front
            let d = (to.x * to.x + to.z * to.z).squareRoot()
            if d < 0.3 * k || legTime > 40 {
                arrive(world)
            } else if world.scene != .stage {
                gazeIn -= dt
                if gazeIn <= 0 && speed > 0.25 * k && alarmLeft <= 0 {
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
                leg = .walk
                legTime = 0
            }
        case .stand, .sit, .lie, .sniff, .soak:
            holdLeft -= dt
            if holdLeft <= 0 {
                lieGoal = 0
                sitGoal = 0
                // up on its feet before it walks on
                if lieR + lieF + sitW < 0.12 { pickNext(room) }
            }
        }
        if waypoints.isEmpty == false && leg == .walk {
            let to = goal - front
            if (to.x * to.x + to.z * to.z).squareRoot() < 0.35 * k {
                goal = waypoints.removeFirst()
            }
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
            holdLeft = dice.range(3.5, 6.5)
            lookLeft = 0
        case .pool:
            if !waypoints.isEmpty {
                goal = waypoints.removeFirst()
                leg = .walk
                return
            }
            leg = .soak
            lieGoal = 1
            holdLeft = dice.range(16, 30)
            if dice.uni() < 0.75 { scheduleGaze(after: dice.range(4, 9)) }
        }
    }

    private func scheduleGaze(after: Float) {
        gazeLeft = -after
    }

    /// The next thing it does, never quite the last one again.
    private func pickNext(_ room: Room) {
        legTime = 0
        lieGoal = 0
        sitGoal = 0
        let water = room.landmarks(.water).first
        let trunks = room.landmarks(.scratch) + room.landmarks(.trunk)
        sinceSniff += 1
        sincePool += 1
        var tries = 0
        while tries < 6 {
            tries += 1
            let r = dice.uni()
            if r < 0.24, let w = water, sincePool >= 2 {
                goPool(w, room)
                return
            }
            if r < 0.46, sinceSniff >= 2, let t = nearestTrunk(trunks) {
                goSniff(t, room)
                return
            }
            if r < 0.58 && lastRest != .sit {
                rest(.sit, dice.range(7, 14))
                sitGoal = 1
                return
            }
            if r < 0.66 && lastRest != .lie {
                rest(.lie, dice.range(9, 18))
                lieGoal = 1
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
        walkSpeed = dice.range(0.42, 0.58)
    }

    private func rest(_ l: Leg, _ hold: Float) {
        leg = l
        lastRest = l
        holdLeft = hold
        if dice.uni() < 0.45 { scheduleGaze(after: dice.range(1, 4)) }
    }

    private func nearestTrunk(_ trunks: [Landmark]) -> Landmark? {
        var best: Landmark?
        var bestD = Float.greatestFiniteMagnitude
        for t in trunks {
            let d = simd_distance(V3(t.a.x, 0, t.a.z), V3(front.x, 0, front.z)) + dice.range(0, 3)
            if d < bestD && d < 9 * k + 3 {
                bestD = d
                best = t
            }
        }
        return best
    }

    private func goSniff(_ t: Landmark, _ room: Room) {
        sinceSniff = 0
        let base = V3(t.a.x, room.ground(t.a.x, t.a.z), t.a.z)
        var away = V3(front.x - base.x, 0, front.z - base.z)
        if simd_length(away) < 1e-3 { away = V3(1, 0, 0) }
        away = norm(away)
        // stand side-on to the eye if it can: come at the trunk across the view
        let across = V3(away.x >= 0 ? 1 : -1, 0, 0)
        let dir = norm(away * 0.4 + across * 0.6)
        goal = room.stand(base + dir * (t.radius + 0.4 * k))
        sniffAt = base + V3(0, 0.35 * k, 0) + dir * t.radius
        plan = .sniff
        leg = .walk
        waypoints = []
        walkSpeed = dice.range(0.4, 0.52)
    }

    private func goPool(_ w: Landmark, _ room: Room) {
        sincePool = 0
        let hx = max(w.across.x, 0.3), hz = max(w.across.y, 0.2)
        let spot = V3(w.at.x + dice.range(-0.25, 0.25) * hx, 0, w.at.z - dice.range(0.05, 0.3) * hz)
        // into the water along its length, so it lies side-on to the eye
        let fromLeft: Float = front.x < spot.x ? 1 : -1
        let entry = V3(spot.x - fromLeft * min(1.6 * k, 1.1 * hx), 0, spot.z)
        let past = V3(spot.x + fromLeft * 0.4 * k, 0, spot.z)
        goal = room.stand(entry)
        waypoints = [room.stand(spot), room.stand(past)]
        plan = .pool
        leg = .walk
        walkSpeed = dice.range(0.36, 0.46)
    }

    /// Somewhere on the low ground ahead of the trees, in view with its tail and all.
    private func patrolPoint(_ room: Room) -> V3 {
        let start = room.landmarks(.start(.ground)).first?.at ?? room.stand(room.eye)
        let floor = room.ground(start.x, start.z)
        let stage = room.depth.upperBound - room.depth.lowerBound < 5
        var best = start
        var bestScore = -Float.greatestFiniteMagnitude
        // mostly across the view, to the other side from where it is
        let other: Float = front.x > start.x ? -1 : 1
        for _ in 0..<12 {
            var p: V3
            if stage {
                p = start + V3(other * dice.range(0.35, 0.8), 0, dice.range(-0.15, 0.15))
            } else {
                let z = clampf(start.z + dice.range(-1.0, 0.6) * k, room.depth.lowerBound + 0.6, room.depth.upperBound - 0.4)
                let w = max(room.halfWidth(z) - 0.9 * k, 0.3)
                p = V3(other * dice.range(0.15, 1) * w, 0, z)
            }
            p = room.stand(p)
            // keep to the bed, and go a good way
            let low = -abs(room.ground(p.x, p.z) - floor) * 6
            let dx = abs(p.x - front.x), dz = abs(p.z - front.z)
            let far = min(dx, 2.5 * k) - 0.8 * dz + dice.range(0, 0.6)
            let score = low + far
            if score > bestScore {
                bestScore = score
                best = p
            }
        }
        return best
    }

    // MARK: moving

    private func move(_ dt: Float, _ room: Room, _ world: World) {
        let L = 1.0 * k
        var want: Float = 0
        var wantYaw = yaw
        if leg == .walk && alarmLeft <= 0 {
            let to = goal - front
            let d = (to.x * to.x + to.z * to.z).squareRoot()
            wantYaw = atan2(to.z, to.x)
            // round the trunks, not through them
            var push = V3.zero
            for t in room.landmarks(.trunk) {
                let ahead = front + V3(cos(yaw), 0, sin(yaw)) * (0.4 * k)
                let off = V3(ahead.x - t.a.x, 0, ahead.z - t.a.z)
                let r = simd_length(off)
                let clear = t.radius + 0.45 * k
                if r < clear + 0.5 * k && r > 1e-4 && plan != .sniff {
                    push += off / r * (1 - max(r - clear, 0) / (0.5 * k)) * 2
                }
            }
            if simd_length_squared(push) > 1e-6 {
                let dir = norm(V3(cos(wantYaw), 0, sin(wantYaw)) + push)
                wantYaw = atan2(dir.z, dir.x)
            }
            let turn = abs(wrapAngle(wantYaw - yaw))
            want = walkSpeed * k * smooth(0, 0.9 * k, d) * (1 - 0.65 * min(turn / 1.6, 1))
            want = max(want, turn > 0.3 ? 0.12 * k : 0)
        }
        // in the pool it turns side-on before it lies down, the hips swinging round
        if leg == .soak && holdLeft > 0 && lieR < 0.05 {
            let ax = axis()
            var cur = atan2(ax.z, ax.x)
            let side: Float = cos(cur) >= 0 ? 0 : .pi
            let d = wrapAngle(side - cur)
            if abs(d) > 0.08 {
                lieGoal = 0
                cur = wrapAngle(cur + clampf(d * 1.5, -0.7, 0.7) * dt)
                let now = V3(cos(cur), 0, sin(cur))
                let mid = (front + rear) * 0.5
                front = mid + now * (0.5 * L)
                rear = mid - now * (0.5 * L)
                yaw = cur
            } else {
                lieGoal = 1
            }
        }
        let dyaw = wrapAngle(wantYaw - yaw)
        let most: Float = 0.75
        let wantRate = leg == .walk && alarmLeft <= 0 ? clampf(dyaw * 1.6, -most, most) : 0
        yawRate += (wantRate - yawRate) * min(1, dt * 3)
        yaw = wrapAngle(yaw + yawRate * dt)
        speed += (want - speed) * min(1, dt * 1.4)
        let dir = V3(cos(yaw), 0, sin(yaw))
        let was = (front + rear) * 0.5
        front += dir * (speed * dt)
        // the hips follow the shoulders
        var back = V3(front.x - rear.x, 0, front.z - rear.z)
        if simd_length(back) < 1e-4 { back = dir }
        rear = front - norm(back) * L
        // keep in the room
        for _ in 0..<1 {
            let m = (front + rear) * 0.5
            let f = room.fit(V3(m.x, room.ground(m.x, m.z) + radius, m.z), radius: radius)
            let d = V3(f.x - m.x, 0, f.z - m.z)
            front += d
            rear += d
        }
        front.y = room.ground(front.x, front.z)
        rear.y = room.ground(rear.x, rear.z)
        let now = (front + rear) * 0.5
        vel = dt > 0 ? V3(now.x - was.x, 0, now.z - was.z) / dt : .zero
        _ = world
    }

    private func home(_ i: Int) -> V3 {
        let f = feet[i]
        let s = Tiger.sideOf(axisFlat())
        var p = (f.fore ? front : rear) + s * (f.side * 0.12 * k)
        if f.fore { p += axisFlat() * (0.03 * k) }
        return p
    }

    private func stepFeet(_ dt: Float, _ room: Room) {
        let stride = 1.15 * k
        let rate = speed / stride
        let swingFrac = 1 - Tiger.duty
        let prev = gait
        let walking = speed > 0.04 * k
        if walking {
            gait += rate * dt
            if gait > 1000 { gait -= 1000 }
        }
        let dir = V3(cos(yaw), 0, sin(yaw))
        let posed = max(max(lieR, lieF), sitW)
        var swinging = feet.contains { $0.swing < 1 }
        for i in feet.indices {
            var f = feet[i]
            let h = home(i)
            if walking && f.swing >= 1 && posed < 0.05 {
                let a = (prev + f.offset).truncatingRemainder(dividingBy: 1)
                let b = (gait + f.offset).truncatingRemainder(dividingBy: 1)
                if b < a {
                    f.from = f.at
                    f.swing = 0
                    f.span = clampf(swingFrac / max(rate, 0.2), 0.25, 0.7)
                    f.lift = (f.fore ? 0.085 : 0.075) * k * dice.range(0.85, 1.15)
                }
            }
            if !walking && f.swing >= 1 && !swinging && posed < 0.05 {
                // standing: a foot left far behind or ahead is set down under it again
                let off = V3(h.x - f.at.x, 0, h.z - f.at.z)
                if simd_length(off) > 0.13 * k {
                    f.from = f.at
                    f.swing = 0
                    f.span = dice.range(0.35, 0.5)
                    f.lift = 0.05 * k
                    swinging = true
                }
            }
            if f.swing < 1 {
                f.swing = min(1, f.swing + dt / f.span)
                let left = (1 - f.swing) * f.span
                var land = h + dir * (speed * left + Tiger.duty * stride * 0.5 * min(speed / (0.3 * k), 1))
                land.y = room.ground(land.x, land.z)
                var p = lerp(f.from, land, smooth(0, 1, f.swing))
                p.y = room.ground(p.x, p.z) + f.lift * sin(.pi * f.swing)
                f.at = p
                if f.swing >= 1 { f.at.y = room.ground(f.at.x, f.at.z) }
            } else {
                f.at.y = room.ground(f.at.x, f.at.z)
            }
            feet[i] = f
        }
    }

    private func settlePose(_ dt: Float) {
        let r: Float = 0.55 * dt
        if lieGoal > 0.5 {
            // the hips go down first, then the shoulders
            lieR = min(lieR + r, 1)
            if lieR > 0.45 { lieF = min(lieF + r, 1) }
        } else {
            // up the front first
            lieF = max(lieF - r * 1.2, 0)
            if lieF < 0.6 { lieR = max(lieR - r * 1.2, 0) }
        }
        sitW += (sitGoal - sitW) * min(1, dt * 1.6)
        if abs(sitGoal - sitW) < 0.002 { sitW = sitGoal }
        let posed = max(max(lieR, lieF), sitW)
        if posed > 0.02 {
            // the feet it stands on again are where it lay down
            for i in feet.indices where feet[i].swing >= 1 {
                let h = home(i)
                feet[i].at = V3(h.x, feet[i].at.y, h.z)
                feet[i].from = feet[i].at
            }
        }
    }

    /// The head, the ears, the jaw, the eyes and the tail: all it does besides going somewhere.
    private func fidget(_ dt: Float, _ world: World) {
        let room = world.room
        lookLeft -= dt
        if lookLeft <= 0 {
            lookLeft = dice.range(1.6, 4.5)
            switch leg {
            case .walk: lookYaw = dice.range(-0.35, 0.35); lookPitch = dice.range(-0.28, -0.08)
            case .stand, .look: lookYaw = dice.range(-1.1, 1.1); lookPitch = dice.range(-0.15, 0.1)
            case .sit: lookYaw = dice.range(-0.9, 0.9); lookPitch = dice.range(-0.05, 0.2)
            case .lie, .soak:
                lookYaw = dice.range(-0.8, 0.8)
                // now and then it rests its chin
                lookPitch = leg == .lie && dice.uni() < 0.25 ? -0.55 : dice.range(0.0, 0.18)
            case .sniff: lookYaw = 0; lookPitch = 0
            }
        }
        var gy = lookYaw, gp = lookPitch
        if leg == .sniff {
            let a = aim(sniffAt + V3(0, 0.18 * k * sin(time * 0.9), 0))
            gy = a.yaw
            gp = a.pitch
        }
        // looking at you
        if gazeLeft < 0 {
            gazeLeft += dt
            if gazeLeft >= 0 { gazeLeft = dice.range(3, 6) }
        } else if gazeLeft > 0 {
            gazeLeft = max(gazeLeft - dt, 0)
            let a = aim(room.eye)
            // it does not look back over its shoulder: with the eye behind it, it looks round instead
            if abs(a.yaw) > 1.5 { gazeLeft = 0 }
            gy = a.yaw + 0.04 * sin(time * 1.3)
            gp = clampf(a.pitch, -0.4, 0.35)
        }
        if alarmLeft > 0 {
            let a = aim(alarmAt)
            gy = a.yaw
            gp = clampf(a.pitch, -0.2, 0.75)
        }
        // a yawn now and then, when it is at rest
        yawnIn -= dt
        if yawnIn <= 0 {
            yawnIn = dice.range(12, 34)
            if leg != .walk && leg != .sniff && gazeLeft <= 0 && alarmLeft <= 0 { yawnLeft = dice.range(2.4, 3.2) }
        }
        var jawGoal: Float = 0
        if yawnLeft > 0 {
            yawnLeft -= dt
            jawGoal = yawnLeft > 0.7 ? 1 : 0
            gp += 0.45 * jaw
        }
        jaw += (jawGoal - jaw) * min(1, dt * (jawGoal > jaw ? 2.2 : 3.5))
        gy = clampf(gy, -1.75, 1.75)
        gp = clampf(gp, -1.0, 0.8)
        let rate: Float = gazeLeft > 0 ? 2.2 : 1.6
        headYaw += clampf((gy - headYaw) * 3, -rate, rate) * dt
        headPitch += clampf((gp - headPitch) * 3, -rate, rate) * dt

        blinkIn -= dt
        if blinkIn <= 0 {
            blinkIn = dice.range(2, 7)
            blinkLeft = 0.14
        }
        blinkLeft = max(blinkLeft - dt, 0)

        for e in 0..<2 {
            earIn[e] -= dt
            if earIn[e] <= 0 {
                earIn[e] = dice.range(1.2, 6)
                earGoal[e] = dice.uni() < 0.6 ? dice.range(-0.15, 0.35) : dice.range(0.6, 1.4)
            }
            var g = earGoal[e]
            if alarmLeft > 0 || gazeLeft > 0 { g = -0.1 }
            if yawnLeft > 0 { g = 1.2 }
            ears[e] += (g - ears[e]) * min(1, dt * 7)
        }

        flickIn -= dt
        if flickIn <= 0 {
            flickIn = dice.range(1.5, 6.5)
            flickV += (dice.uni() < 0.5 ? -1 : 1) * dice.range(3, 7)
        }
        flickV += (-18 * flick - 3.2 * flickV) * dt
        flick += flickV * dt
        flick = clampf(flick, -1.4, 1.4)
        tailUp += ((alarmLeft > 0 ? 0.35 : 0) - tailUp) * min(1, dt * 2)
    }

    /// Where its head must turn and tip to look at a point, from the body as it stands.
    private func aim(_ at: V3) -> (yaw: Float, pitch: Float) {
        let b = bones()
        let d = at - b.neck
        let heading = atan2(b.flat.z, b.flat.x)
        let yaw = wrapAngle(atan2(d.z, d.x) - heading)
        let pitch = atan2(d.y, max((d.x * d.x + d.z * d.z).squareRoot(), 1e-3))
        return (yaw, pitch)
    }

    func shove(_ by: V3) {
        guard by.x.isFinite, by.z.isFinite else { return }
        let d = V3(by.x, 0, by.z)
        front += d
        rear += d
        for i in feet.indices {
            feet[i].at += d
            feet[i].from += d
        }
        lift += by.y
    }

    func pushOut(_ p: V3, margin: Float) -> V3? {
        let up: Float = 0.55 * k * (1 - 0.6 * max(lieR, lieF))
        let a = rear + V3(0, up, 0), b = front + V3(0, up, 0)
        let ab = b - a
        let t = clamp01(simd_dot(p - a, ab) / max(simd_length_squared(ab), 1e-8))
        let near = a + ab * t
        let off = p - near, len = simd_length(off), r = 0.27 * k + margin
        guard len < r, len > 1e-5, len.isFinite else { return nil }
        return near + off * (r / len)
    }

    // MARK: the skeleton

    private func axis() -> V3 {
        let d = V3(front.x - rear.x, 0, front.z - rear.z)
        let l = simd_length(d)
        return l > 1e-5 && l.isFinite ? d / l : V3(1, 0, 0)
    }

    private func axisFlat() -> V3 { axis() }

    private static func sideOf(_ f: V3) -> V3 { norm(simd_cross(f, V3(0, 1, 0)), V3(0, 0, 1)) }

    private struct Bones {
        var hip: V3, chest: V3, neck: V3
        var F: V3, U: V3, S: V3, flat: V3
        var head: V3, Fh: V3, Uh: V3, Sh: V3
        var moving: Float
    }

    private func bones() -> Bones {
        let flat = axisFlat()
        let s0 = Tiger.sideOf(flat)
        let moving = min(speed / (0.3 * k), 1)
        let wet: Float = leg == .soak ? 1 : 0
        let ph = gait * TAU
        let gR = rear.y, gF = front.y
        var hipH = lerp(0.7, 0.23 - 0.09 * wet, lieR)
        var chestH = lerp(0.68, 0.28 - 0.04 * wet, lieF)
        hipH = lerp(hipH, 0.24, sitW)
        chestH = lerp(chestH, 0.84, sitW)
        hipH += moving * 0.014 * cos(2 * ph + 0.6 + .pi)
        chestH += moving * 0.016 * cos(2 * ph + 0.6)
        // breathing
        let breath = 0.006 * sin(time * (leg == .walk ? 2.2 : 1.4))
        chestH += breath
        var hip = rear + flat * (0.15 * sitW * k) + V3(0, hipH * k, 0) + s0 * (0.018 * k * moving * sin(ph))
        var chest = front - flat * (0.06 * sitW * k) + V3(0, chestH * k, 0)
        hip.y += gR - rear.y
        chest.y += gF - front.y
        let F = norm(chest - hip, flat)
        let S = norm(simd_cross(F, V3(0, 1, 0)), s0)
        let U = simd_cross(S, F)
        let neck = chest + F * (0.2 * k) + V3(0, 0.03 * k, 0)
        let heading = atan2(flat.z, flat.x) + headYaw
        let hp = headPitch
        let hdir = V3(cos(heading), 0, sin(heading))
        let Fh = norm(hdir * cos(hp) + V3(0, sin(hp), 0), flat)
        var head = neck + norm(Fh + V3(0, 0.25, 0) + flat * 0.25) * (0.27 * k * Tiger.headScale)
        head.y += moving * 0.012 * k * cos(2 * ph + 1.2)
        // the chin does not go into the ground
        let floorY = min(gF, gR) + 0.13 * k * Tiger.headScale
        if head.y < floorY { head.y = floorY }
        let Uh = norm(V3(0, 1, 0) - Fh * Fh.y, V3(0, 1, 0))
        let Sh = simd_cross(Fh, Uh)
        return Bones(hip: hip, chest: chest, neck: neck, F: F, U: U, S: S, flat: flat, head: head, Fh: Fh, Uh: Uh, Sh: Sh,
                     moving: moving)
    }

    static let headScale: Float = 1.32

    /// The joint of a limb of two bones from `a` to `b`, bent towards `bend`.
    private func joint(_ a: V3, _ b: V3, _ la: Float, _ lb: Float, bend: V3) -> V3 {
        let ab = b - a
        let d = clampf(simd_length(ab), abs(la - lb) + 1e-3, la + lb - 1e-3)
        let dir = norm(ab, V3(1, 0, 0))
        let along = (la * la + d * d - lb * lb) / (2 * d)
        let out = max(la * la - along * along, 0).squareRoot()
        return a + dir * along + norm(bend - dir * simd_dot(bend, dir), V3(0, 1, 0)) * out
    }

    // MARK: drawing

    @inline(__always) private func shade(_ n: V3, _ p: V3, _ cam: Camera, _ light: V3) -> Float {
        let toCam = norm(cam.pos - p)
        let h = max(0, simd_dot(n, toCam))
        let d = max(0, simd_dot(n, light))
        return min(0.24 + 0.62 * d + 0.24 * h * h, 1)
    }

    private static let around = 18
    private static let cosA: [Float] = (0..<around).map { cos(Float($0) / Float(around) * TAU) }
    private static let sinA: [Float] = (0..<around).map { sin(Float($0) / Float(around) * TAU) }

    /// A closed surface of rings, `around` points each, with a pole at either end.
    private func rings(_ pen: Pen, _ P: [V3], _ LP: [V3], _ C: [V3], count n: Int, around m: Int, part: Int,
                       light: V3, lit: Float = 1, poles: (V3, V3)?, polePar: (V3, V3) = (.zero, .zero)) {
        let cam = pen.cam
        var V = [Vtx](repeating: Vtx(s: .zero, lum: 0, p: .zero), count: n * m)
        for i in 0..<n {
            let ia = max(i - 1, 0), ib = min(i + 1, n - 1)
            for j in 0..<m {
                let q = i * m + j
                let ja = (j + m - 1) % m, jb = (j + 1) % m
                let out = P[q] - C[i]
                var nrm = norm(simd_cross(P[i * m + jb] - P[i * m + ja], P[ib * m + j] - P[ia * m + j]), norm(out))
                if simd_dot(nrm, out) < 0 { nrm = -nrm }
                let sp = cam.project(P[q])
                V[q] = Vtx(s: sp, lum: shade(nrm, P[q], cam, light) * lit * (0.45 + 0.55 * cam.fog(sp.z)), p: LP[q])
            }
        }
        for i in 0..<(n - 1) {
            for j in 0..<m {
                let jb = (j + 1) % m
                let a = V[i * m + j], b = V[(i + 1) * m + j]
                let c = V[i * m + jb], d = V[(i + 1) * m + jb]
                pen.surface(a, b, c, part: part)
                pen.surface(c, b, d, part: part)
            }
        }
        if let (p0, p1) = poles {
            for (end, p, par) in [(0, p0, polePar.0), (n - 1, p1, polePar.1)] {
                let sp = cam.project(p)
                let out = norm(p - C[end])
                let v = Vtx(s: sp, lum: shade(out, p, cam, light) * lit * (0.45 + 0.55 * cam.fog(sp.z)), p: par)
                for j in 0..<m {
                    pen.surface(v, V[end * m + j], V[end * m + (j + 1) % m], part: part)
                }
            }
        }
    }

    /// A round limb through `pts`, as thick as `rad` at each; `par` for each ring point from its tone and normal.
    private func tube(_ pen: Pen, _ pts: [V3], _ rad: [Float], _ tone: [Float], part: Int, light: V3, lit: Float,
                      inward: V3?) {
        let cam = pen.cam
        let n = pts.count, m = 8
        var ring = [Vtx](repeating: Vtx(s: .zero, lum: 0, p: .zero), count: n * m)
        var sc = [V3](repeating: .zero, count: n)
        var mid = [Float](repeating: 0, count: n)
        var dirs = [SIMD2<Float>](repeating: .zero, count: n)
        for q in 0..<n { sc[q] = cam.project(pts[q]) }
        for q in 0..<n {
            let a = sc[max(q - 1, 0)], b = sc[min(q + 1, n - 1)]
            let ax = b.x - a.x, ay = b.y - a.y
            let al = max((ax * ax + ay * ay).squareRoot(), 1e-4)
            dirs[q] = SIMD2(ax / al, ay / al)
        }
        for q in 0..<n {
            let T = norm(pts[min(q + 1, n - 1)] - pts[max(q - 1, 0)])
            let e1 = norm(simd_cross(T, norm(cam.pos - pts[q])), V3(1, 0, 0))
            let e2 = simd_cross(e1, T)
            let dim = lit * (0.45 + 0.55 * cam.fog(sc[q].z))
            mid[q] = shade(e2, pts[q], cam, light) * dim
            for j in 0..<m {
                let ang = Float(j) / Float(m) * TAU
                let nrm = e1 * cos(ang) + e2 * sin(ang)
                let p = pts[q] + nrm * rad[q]
                let par: V3
                if let w = inward {
                    par = V3(tone[q], simd_dot(nrm, w), 0)
                } else {
                    par = V3(tone[q], dirs[q].x, dirs[q].y)
                }
                ring[q * m + j] = Vtx(s: cam.project(p), lum: shade(nrm, p, cam, light) * dim, p: par)
            }
        }
        for q in 0..<(n - 1) {
            for j in 0..<m {
                let jb = (j + 1) % m
                pen.surface(ring[q * m + j], ring[(q + 1) * m + j], ring[q * m + jb], part: part)
                pen.surface(ring[q * m + jb], ring[(q + 1) * m + j], ring[(q + 1) * m + jb], part: part)
            }
            var p0 = sc[q], p1 = sc[q + 1]
            p0.z += 0.004
            p1.z += 0.004
            let par: V3 = inward != nil ? V3((tone[q] + tone[q + 1]) / 2, -1, 0)
                : V3((tone[q] + tone[q + 1]) / 2, dirs[q].x, dirs[q].y)
            pen.thread(p0, p1, lumA: mid[q], lumB: mid[q + 1], par: par, part: part)
        }
    }

    // spine: rump end, hip, middle, chest, neck, back of the head; half height and half width at each
    private static let profH: [Float] = [0.11, 0.215, 0.215, 0.3, 0.18, 0.13]
    private static let profW: [Float] = [0.09, 0.17, 0.18, 0.2, 0.145, 0.12]

    @inline(__always) private static func catmull(_ p0: V3, _ p1: V3, _ p2: V3, _ p3: V3, _ t: Float) -> V3 {
        let t2 = t * t, t3 = t2 * t
        let a: V3 = p1 * 2
        let b: V3 = (p2 - p0) * t
        let c: V3 = (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2
        let d: V3 = (p1 * 3 - p0 - p2 * 3 + p3) * t3
        return (a + b + c + d) * 0.5
    }

    @inline(__always) private static func catmull(_ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float, _ t: Float) -> Float {
        let t2 = t * t, t3 = t2 * t
        let a = 2 * p1
        let b = (p2 - p0) * t
        let c = (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
        let d = (3 * p1 - p0 - 3 * p2 + p3) * t3
        return (a + b + c + d) * 0.5
    }

    func draw(_ pen: Pen, world: World) {
        let b = bones()
        let light = world.light
        let kk = k
        drawBody(pen, b, light, kk)
        drawHead(pen, b, light, kk)
        drawLegs(pen, b, light, kk, world.room)
        drawTail(pen, b, light, kk, world.room)
    }

    private func drawBody(_ pen: Pen, _ b: Bones, _ light: V3, _ kk: Float) {
        let up = V3(0, 1, 0)
        let ctrl: [V3] = [
            b.hip - b.F * (0.24 * kk) + up * (-0.04 * kk),
            b.hip,
            lerp(b.hip, b.chest, 0.5) + up * (-0.01 * kk),
            b.chest,
            b.neck,
            b.head - b.Fh * (0.1 * kk * Tiger.headScale) - b.Uh * (0.02 * kk),
        ]
        let nc = ctrl.count
        let NS = 28, m = Tiger.around
        var P = [V3](repeating: .zero, count: NS * m)
        var LP = P
        var C = [V3](repeating: .zero, count: NS)
        // the shoulder blade over a foreleg that bears the weight stands up
        let swingFrac = 1 - Tiger.duty
        var blade: [Float] = [0, 0]
        for i in 0..<2 {
            let p = (gait + feet[i].offset).truncatingRemainder(dividingBy: 1)
            let w = p < swingFrac ? 0 : 0.5 + 0.5 * cos(TAU * (p - (swingFrac + Tiger.duty / 2)) / Tiger.duty)
            blade[i] = (0.035 + b.moving * w * 0.04) * kk
        }
        var prevC = ctrl[0]
        for i in 0..<NS {
            let u = Float(i) / Float(NS - 1) * Float(nc - 1)
            let seg = min(Int(u), nc - 2)
            let t = u - Float(seg)
            let p0 = ctrl[max(seg - 1, 0)], p1 = ctrl[seg], p2 = ctrl[seg + 1], p3 = ctrl[min(seg + 2, nc - 1)]
            let c = Tiger.catmull(p0, p1, p2, p3, t)
            let h0 = Tiger.profH[max(seg - 1, 0)], h1 = Tiger.profH[seg], h2 = Tiger.profH[seg + 1], h3 = Tiger.profH[min(seg + 2, nc - 1)]
            let w0 = Tiger.profW[max(seg - 1, 0)], w1 = Tiger.profW[seg], w2 = Tiger.profW[seg + 1], w3 = Tiger.profW[min(seg + 2, nc - 1)]
            var hh = Tiger.catmull(h0, h1, h2, h3, t) * kk
            let hw = Tiger.catmull(w0, w1, w2, w3, t) * kk
            if u > 2.4 && u < 3.6 { hh *= 1 + 0.012 * sin(time * 1.4) }
            let ahead = Tiger.catmull(p0, p1, p2, p3, min(t + 0.05, 1.0))
            var T = norm(i == 0 ? ahead - c : c - prevC, b.F)
            if i == 0 { T = norm(ahead - c, b.F) }
            prevC = c
            let S = norm(simd_cross(T, up), b.S)
            let U = simd_cross(S, T)
            C[i] = c
            let s = Float(i) / Float(NS - 1)
            let bladeW = smooth(2.5, 3.0, u) * smooth(3.7, 3.15, u)
            for j in 0..<m {
                let ca = Tiger.cosA[j], sa = Tiger.sinA[j]
                // a little narrower along the spine than lower down
                let wide = hw * (1 - 0.16 * max(sa, 0))
                var p = c + U * (hh * sa) + S * (wide * ca)
                let side = ca >= 0 ? 1 : 0
                if sa > 0.2 && bladeW > 0 { p += U * (blade[side] * bladeW * (sa - 0.2) * abs(ca) * 1.6) }
                P[i * m + j] = p
                LP[i * m + j] = V3(s, sa, ca)
            }
        }
        let pole0 = C[0] - b.F * (0.05 * kk)
        rings(pen, P, LP, C, count: NS, around: m, part: Tiger.pBody, light: light, poles: (pole0, C[NS - 1]),
              polePar: (V3(0, 0, 0), V3(1, 0, 0)))
    }

    /// The head as seen along its length: back of the skull 0 to the nose 1.
    private static let headT: [Float] = [0, 0.07, 0.18, 0.32, 0.46, 0.58, 0.68, 0.78, 0.88, 0.96, 1.0]
    private static let headH: [Float] = [0.03, 0.095, 0.125, 0.135, 0.125, 0.105, 0.088, 0.078, 0.068, 0.05, 0.02]
    private static let headW: [Float] = [0.03, 0.1, 0.13, 0.145, 0.14, 0.115, 0.092, 0.082, 0.072, 0.052, 0.02]
    private static let headY: [Float] = [0.02, 0.025, 0.02, 0.012, 0.0, -0.016, -0.03, -0.042, -0.05, -0.053, -0.055]
    private static let headLen: Float = 0.37

    private func headPoint(_ b: Bones, _ i: Int, _ sa: Float, _ ca: Float, _ kk: Float, side: Float = 0) -> V3 {
        let hs = Tiger.headScale * kk
        let t = Tiger.headT[i]
        var hh = Tiger.headH[i], hw = Tiger.headW[i]
        // the ruff: the cheeks flare out and down
        let ruff = smooth(0.18, 0.4, t) * smooth(0.72, 0.5, t)
        let low = max(0.15 - sa, 0)
        hw += 0.06 * ruff * min(low * 1.6, 1)
        if sa < 0 { hh *= 1 + 0.35 * ruff }
        let x = (t - 0.45) * Tiger.headLen
        let y = Tiger.headY[i] + hh * sa
        let z = hw * ca
        return b.head + (b.Fh * x + b.Uh * y + b.Sh * z) * hs
    }

    private func drawHead(_ pen: Pen, _ b: Bones, _ light: V3, _ kk: Float) {
        let cam = pen.cam
        let hs = Tiger.headScale * kk
        let n = Tiger.headT.count, m = 16
        var P = [V3](repeating: .zero, count: n * m)
        var LP = P
        var C = [V3](repeating: .zero, count: n)
        for i in 0..<n {
            let t = Tiger.headT[i]
            C[i] = b.head + (b.Fh * ((t - 0.45) * Tiger.headLen) + b.Uh * Tiger.headY[i]) * hs
            for j in 0..<m {
                let a = Float(j) / Float(m) * TAU
                let sa = sin(a), ca = cos(a)
                P[i * m + j] = headPoint(b, i, sa, ca, kk)
                LP[i * m + j] = V3(t, sa, ca)
            }
        }
        let back = C[0] - b.Fh * (0.01 * hs)
        let tip = C[n - 1] + b.Fh * (0.012 * hs)
        rings(pen, P, LP, C, count: n, around: m, part: Tiger.pHead, light: light, poles: (back, tip),
              polePar: (V3(0, 0, 0), V3(1, 0.3, 0)))

        // the lower jaw, hinged under the cheek; it shows when it opens
        let open = jaw * 0.95
        let hinge = b.head + (b.Fh * (0.02 * Tiger.headLen) + b.Uh * (-0.06)) * hs
        let jdir = norm(b.Fh * cos(open) - b.Uh * sin(open), b.Fh)
        if jaw > 0.04 {
            let jl = 0.21 * hs
            let jawPts = [hinge, hinge + jdir * (jl * 0.5), hinge + jdir * jl]
            tube(pen, jawPts, [0.055 * hs, 0.05 * hs, 0.032 * hs], [0, 0.5, 1], part: Tiger.pJaw, light: light, lit: 1,
                 inward: nil)
            // the inside of the mouth, between the jaw and the muzzle above it
            let top = b.head + (b.Fh * (0.48 * Tiger.headLen) + b.Uh * (-0.06)) * hs
            let lowTip = hinge + jdir * jl
            let l: Float = 0.35
            for side: Float in [-0.035, 0.035] {
                let o = b.Sh * (side * hs)
                let v0 = Vtx(s: cam.project(hinge + o), lum: l, p: V3(0, 0, 0))
                let v1 = Vtx(s: cam.project(top + o), lum: l, p: V3(1, 0, 0))
                let v2 = Vtx(s: cam.project(lowTip + o), lum: l, p: V3(1, 1, 0))
                pen.surface(v0, v1, v2, part: Tiger.pMouth)
            }
            if jaw > 0.35 {
                for side: Float in [-1, 1] {
                    let fang = top + b.Sh * (side * 0.03 * hs) - b.Uh * (0.035 * hs) - b.Fh * (0.012 * hs)
                    pen.dot(cam.project(fang), lum: 1, par: V3(0, 0, Tiger.dFang), part: Tiger.pDot)
                }
            }
        }

        // eyes: one dot each, where the eye looks towards the eye that sees it
        let shut = blinkLeft > 0 || jaw > 0.5
        let ei = 6
        for side: Float in [-1, 1] {
            let sa: Float = 0.5, ca: Float = 0.82 * side
            let p = headPoint(b, ei, sa, ca, kk) + b.Fh * (0.004 * hs)
            let nrm = norm(b.Sh * (side * 0.75) + b.Fh * 0.6 + b.Uh * 0.3)
            let toCam = norm(cam.pos - p)
            if simd_dot(nrm, toCam) > 0.05 {
                pen.dot(cam.project(p), lum: 1, par: V3(0, 0, shut ? Tiger.dShut : Tiger.dEye), part: Tiger.pDot)
            }
        }

        // the nose
        let noseP = b.head + (b.Fh * (0.56 * Tiger.headLen) + b.Uh * (-0.045)) * hs
        if simd_dot(norm(cam.pos - noseP), b.Fh) > 0.35 {
            pen.dot(cam.project(noseP), lum: 1, par: V3(0, 0, Tiger.dNose), part: Tiger.pDot)
        }

        // whiskers: three a side, from the pads of the muzzle
        let wl = 0.075 * hs
        for side: Float in [-1, 1] {
            let pad = headPoint(b, 8, -0.35, 0.9 * side, kk)
            for w in 0..<2 {
                let dy = Float(w) * 0.3 - 0.15
                let dir = norm(b.Sh * side + b.Fh * (-0.15) + b.Uh * (dy - 0.08))
                let tipP = pad + dir * wl + b.Uh * (-0.012 * hs * Float(w))
                let a = cam.project(pad), c = cam.project(tipP)
                let lum: Float = 0.85 * (0.45 + 0.55 * cam.fog(a.z))
                pen.thread(a, c, lumA: lum, lumB: lum * 0.7, par: V3(c.x - a.x, c.y - a.y, 0), part: Tiger.pWhisker)
            }
        }

        // ears: short round half-domes on top, their backs black with a white spot
        for (e, side) in [Float(-1), 1].enumerated() {
            let base = headPoint(b, 2, 0.82, 0.55 * side, kk)
            let turn = ears[e]
            let face = norm(b.Fh * cos(turn) + b.Sh * (side * sin(turn)) * 0.9 - b.Fh * 0.0)
            let eu = norm(b.Uh + b.Sh * (side * 0.35))
            let across = norm(simd_cross(eu, face))
            let ra = 0.058 * hs, ru = 0.062 * hs, rd = 0.026 * hs
            let R = 4, M = 10
            var Q = [V3](repeating: .zero, count: R * M)
            var LQ = Q
            var CQ = [V3](repeating: .zero, count: R)
            for r in 0..<R {
                let th = Float(r) / Float(R) * (.pi / 2)
                CQ[r] = base + eu * (ru * sin(th) * 0.5)
                for j in 0..<M {
                    let ph = Float(j) / Float(M) * TAU
                    let p = base + eu * (ru * sin(th)) + (across * (cos(ph) * ra) + face * (sin(ph) * rd)) * cos(th)
                    Q[r * M + j] = p
                    LQ[r * M + j] = V3(Float(r) / Float(R), sin(ph) < 0 ? 1 : 0, 0)
                }
            }
            rings(pen, Q, LQ, CQ, count: R, around: M, part: Tiger.pEar + e, light: light,
                  poles: (base - eu * (0.01 * hs), base + eu * ru), polePar: (V3(0, 0.5, 0), V3(1, 0.5, 0)))
            let backN = -face
            let spot = base + eu * (ru * 0.45) - face * (rd * 1.05)
            if simd_dot(backN, norm(cam.pos - spot)) > 0.2 {
                pen.dot(cam.project(spot), lum: 1, par: V3(0, 0, Tiger.dSpot), part: Tiger.pDot)
            }
        }
    }

    private func drawLegs(_ pen: Pen, _ b: Bones, _ light: V3, _ kk: Float, _ room: Room) {
        let cam = pen.cam
        let flat = b.flat
        let up = V3(0, 1, 0)
        for (i, f) in feet.enumerated() {
            let sd = f.side
            // where the foot is put: walking, or folded under it lying and sitting
            var paw = f.at
            let s0 = Tiger.sideOf(flat)
            if f.fore {
                var lie = front + flat * (0.42 * kk) + s0 * (sd * 0.11 * kk)
                lie.y = room.ground(lie.x, lie.z)
                var sit = front + flat * (0.05 * kk) + s0 * (sd * 0.1 * kk)
                sit.y = room.ground(sit.x, sit.z)
                paw = lerp(paw, lie, smooth(0, 1, lieF))
                paw = lerp(paw, sit, sitW)
            } else {
                var lie = rear + flat * (0.36 * kk) + s0 * (sd * 0.24 * kk)
                lie.y = room.ground(lie.x, lie.z)
                var sit = rear + flat * (0.5 * kk) + s0 * (sd * 0.17 * kk)
                sit.y = room.ground(sit.x, sit.z)
                paw = lerp(paw, lie, smooth(0, 1, lieR))
                paw = lerp(paw, sit, sitW)
            }
            let swinging = f.swing < 1 ? sin(.pi * f.swing) : 0
            let flex = 1.1 * swinging
            let pawDir = norm(flat * cos(flex) - up * sin(flex), flat)
            let pawBack = paw - pawDir * (0.04 * kk) + up * (0.045 * kk)
            let pawTip = paw + pawDir * (0.085 * kk) + up * (0.035 * kk)
            let fold = f.fore ? lieF : max(lieR, sitW)
            var pts: [V3]
            var rad: [Float]
            if f.fore {
                let top = b.chest + b.S * (sd * 0.12 * kk) - b.U * (0.05 * kk) + b.F * (0.02 * kk)
                let standWrist = pawBack + up * (0.09 * kk) - flat * (0.03 * kk * swinging)
                let lieWrist = pawBack - flat * (0.11 * kk) + up * (0.0 * kk)
                let wrist = lerp(standWrist, lieWrist, fold)
                let elbow = joint(top, wrist, 0.32 * kk, 0.33 * kk, bend: -b.F + b.S * (sd * 0.12) - up * 0.2 * fold)
                pts = [top + b.U * (0.1 * kk), top, lerp(top, elbow, 0.5) + b.F * (0.02 * kk), elbow,
                       lerp(elbow, wrist, 0.5), wrist, pawBack, pawTip]
                rad = [0.14, 0.14, 0.125, 0.1, 0.092, 0.075, 0.085, 0.066]
            } else {
                let top = b.hip + b.S * (sd * 0.115 * kk) - b.U * (0.02 * kk) - b.F * (0.03 * kk)
                let standHock = pawBack + up * (0.2 * kk) - flat * (0.09 * kk) - flat * (0.05 * kk * swinging)
                let lieHock = pawBack - flat * (0.22 * kk) + up * (0.03 * kk)
                let hock = lerp(standHock, lieHock, fold)
                let knee = joint(top, hock, 0.37 * kk, 0.35 * kk, bend: b.F + b.S * (sd * (0.15 + 0.5 * fold)) + up * (0.3 * fold))
                pts = [top + b.U * (0.11 * kk) - b.F * (0.05 * kk), top, lerp(top, knee, 0.5) + b.F * (0.035 * kk), knee,
                       lerp(knee, hock, 0.5) - b.F * (0.012 * kk), hock, pawBack, pawTip]
                rad = [0.17, 0.17, 0.15, 0.1, 0.078, 0.064, 0.076, 0.06]
            }
            for q in rad.indices { rad[q] *= kk }
            let tone: [Float] = [0, 0.08, 0.3, 0.5, 0.65, 0.8, 0.92, 1]
            // the legs on the far side stand in the shade of the body
            let nearSide = simd_dot(b.S * sd, cam.pos - b.chest) > 0
            let lit: Float = nearSide ? 1 : 0.62
            tube(pen, pts, rad, tone, part: Tiger.pLeg + i, light: light, lit: lit, inward: -b.S * sd)
        }
    }

    private func drawTail(_ pen: Pen, _ b: Bones, _ light: V3, _ kk: Float, _ room: Room) {
        let n = 15
        let segLen = 0.8 * kk / Float(n - 1)
        let posed = max(lieR, sitW)
        let moving = b.moving
        var theta0 = lerp(-1.15, -0.45, posed) + tailUp * 2.4
        var curl = lerp(2.4, 0.5, posed) - tailUp * 1.4
        theta0 += 0.05 * sin(time * 0.7)
        curl += 0.15 * moving
        let back = -b.flat
        let side = Tiger.sideOf(b.flat)
        var p = b.hip - b.F * (0.24 * kk) + b.U * (0.1 * kk)
        var pts: [V3] = [p]
        var rad: [Float] = [0.05 * kk]
        var tone: [Float] = [0]
        let gaitSway = moving * 0.25 * sin(gait * TAU + 0.8)
        for i in 1..<n {
            let q = Float(i) / Float(n - 1)
            let th = theta0 + curl * pow(q, 1.6)
            let sway = gaitSway * q + 0.12 * sin(time * 0.53 + q * 2) * q + flick * q * q * q
            let d0 = back * cos(th) + V3(0, sin(th), 0)
            let d = norm(d0 * cos(sway) + side * sin(sway), back)
            p += d * segLen
            let g = room.ground(p.x, p.z) + 0.035 * kk
            if p.y < g { p.y = g }
            pts.append(p)
            rad.append((0.05 - 0.016 * q + 0.006 * smooth(0.8, 1, q)) * kk)
            tone.append(q)
        }
        tube(pen, pts, rad, tone, part: Tiger.pTail, light: light, lit: 1, inward: nil)
    }

    // MARK: characters

    /// The stripes of the body: a coordinate that goes up by one from each stripe to the next, round the body.
    @inline(__always) private static func bodyCoord(_ p: V3) -> Float {
        let s = p.x, v = p.y, w = p.z
        // over the haunch the stripes sweep back, over the shoulder they stand up; each one wavers
        let lean = 1.3 * (0.5 - s) * (1 - v) * (1 - v) * 0.5
        return s * 11.5 + lean + 0.45 * sin(v * 2.7 + s * 13) + 0.2 * sin(v * 6.1 + s * 31) + 0.18 * w
    }

    private static func bodyStripe(_ p: V3) -> Bool {
        let s = p.x, v = p.y
        guard s > 0.05, s < 0.9 else { return false }
        let g = bodyCoord(p)
        let i = Int(g.rounded(.down))
        let f = g - Float(i) - 0.5
        let h1 = hash01(i, 11), h2 = hash01(i, 23), h3 = hash01(i, 37)
        let end = -0.58 + 0.75 * h1 * h1
        if v < end { return false }
        let taper = smooth(end, end + 0.55, v)
        var half = (0.17 + 0.1 * h2) * (0.25 + 0.75 * taper)
        half *= 1 - 0.3 * smooth(0.72, 0.9, s)
        if h3 > 0.62 && v < 0.3 && v > end + 0.1 {
            return abs(abs(f) - 0.16) < half * 0.5
        }
        return abs(f) < half
    }

    private static func bodySkin(_ p: V3) -> V3 {
        let s = p.x, v = p.y
        var c = lerp(Tiger.deep, Tiger.orange, smooth(0.95, 0.15, v))
        c = lerp(c, Tiger.cream, smooth(-0.55, -0.78, v))
        c = lerp(c, Tiger.white, smooth(-0.78, -0.94, v))
        let throat = smooth(0.82, 0.97, s) * smooth(-0.35, -0.75, v)
        return lerp(c, Tiger.white, throat)
    }

    private static func headSkin(_ p: V3) -> (V3, Bool) {
        let t = p.x, sa = p.y, ca = p.z
        if t > 0.95 && sa > -0.35 { return (Tiger.nose, false) }
        var white: Float = 0
        white = max(white, smooth(-0.5, -0.7, sa))
        white = max(white, smooth(0.22, 0.32, t) * smooth(0.0, -0.2, sa))
        white = max(white, smooth(0.66, 0.74, t) * smooth(0.4, 0.2, sa))
        let brow = smooth(0.07, 0.0, abs(t - 0.57)) * smooth(0.12, 0.0, abs(sa - 0.68)) * smooth(0.2, 0.35, abs(ca))
        white = max(white, brow)
        var c = lerp(Tiger.deep, Tiger.orange, smooth(1, 0.4, sa))
        c = lerp(c, Tiger.white, white)
        // dark marks: lines up the forehead, and two over the white of each cheek
        var mark = false
        if sa > 0.55 && t > 0.12 && t < 0.6 {
            let g = ca * 5.5 + (t - 0.3) * 1.5 * ca
            let f = g - g.rounded()
            mark = abs(f) < 0.16 && abs(ca) < 0.75
        } else if sa < -0.05 && sa > -0.62 && t > 0.24 && t < 0.58 && abs(ca) > 0.45 {
            let g = sa * 4.2 + (t - 0.4) * 2.2
            let f = g - g.rounded(.down) - 0.5
            mark = abs(f) < 0.15
        }
        return (c, mark)
    }

    private static func headCoord(_ p: V3) -> Float {
        let t = p.x, sa = p.y, ca = p.z
        if sa > 0.4 { return ca * 5.5 + (t - 0.3) * 1.5 * ca }
        return sa * 4.2 + (t - 0.4) * 2.2
    }

    private static func legCoord(_ p: V3, fore: Bool) -> Float { p.x * (fore ? 8 : 9.5) + 0.35 * p.y }

    private static func legStripe(_ p: V3, fore: Bool) -> Bool {
        let t = p.x, inner = p.y
        if inner > (fore ? 0.05 : 0.2) { return false }
        if fore {
            guard t > 0.18, t < 0.62 else { return false }
        } else {
            guard t > 0.04, t < 0.5 else { return false }
        }
        let g = legCoord(p, fore: fore)
        let f = g - g.rounded(.down) - 0.5
        return abs(f) < (fore ? 0.12 : 0.15)
    }

    private func nightTint(_ c: V3) -> V3 {
        guard night > 0.01 else { return c }
        let lum = simd_dot(c, V3(0.3, 0.59, 0.11))
        let cool = V3(0.6, 0.7, 1.0) * lum
        return lerp(c, cool, 0.5 * night) * (1 - 0.22 * night)
    }

    /// The way a mark runs on screen, from the coordinate it is a line of, at this cell and its neighbours.
    private func markGlyph(_ patch: Patch, _ coord: (V3) -> Float) -> UInt8 {
        let gL = coord(patch.near(-1, 0)), gR = coord(patch.near(1, 0))
        let gU = coord(patch.near(0, -1)), gD = coord(patch.near(0, 1))
        let gx = gR - gL, gy = gD - gU
        if abs(gx) + abs(gy) < 1e-5 { return ch("|") }
        return strokeGlyph(-gy, gx)
    }

    func cell(_ patch: Patch) -> (glyph: UInt8, color: V3) {
        let l = patch.lum.isFinite ? clamp01(patch.lum) : 0
        let p = patch.par
        let part = patch.part
        switch part {
        case Tiger.pDot:
            switch p.z {
            case Tiger.dEye: return (ch("o"), nightTint(night > 0.5 ? Tiger.eyeNight : Tiger.eyeDay) * (night > 0.5 ? 1.6 : 1))
            case Tiger.dShut: return (ch("-"), nightTint(Tiger.stripe * 1.6))
            case Tiger.dSpot: return (ch("o"), nightTint(Tiger.white))
            case Tiger.dFang: return (ch("v"), nightTint(Tiger.white))
            case Tiger.dNose: return (ch("v"), nightTint(Tiger.nose * 0.9))
            default: return (ch("."), nightTint(Tiger.white))
            }
        case Tiger.pWhisker:
            return (strokeGlyph(p.x, p.y), nightTint(Tiger.whiskerTint * (0.22 + 0.25 * l)))
        case Tiger.pMouth:
            return (ch("="), nightTint(Tiger.mouthTint * (0.6 + 0.3 * p.y)))
        default:
            break
        }
        var base = Tiger.orange
        var mark = false
        var coord: ((V3) -> Float)?
        var stroke: UInt8 = 0
        switch part {
        case Tiger.pBody:
            base = Tiger.bodySkin(p)
            if Tiger.bodyStripe(p) && simd_dot(base, V3(0, 0, 1)) < 0.75 {
                mark = true
                coord = Tiger.bodyCoord
            }
        case Tiger.pHead:
            let (c, m) = Tiger.headSkin(p)
            base = c
            if m {
                mark = true
                coord = Tiger.headCoord
            }
        case Tiger.pJaw:
            base = Tiger.white
        case Tiger.pEar, Tiger.pEar + 1:
            base = p.y > 0.5 ? Tiger.earBack : lerp(Tiger.orange, Tiger.cream, smooth(0.5, 0.1, p.x))
        case Tiger.pTail:
            let q = p.x
            base = lerp(Tiger.orange, Tiger.cream, 0.15)
            let band = q * 10.5 - (q * 10.5).rounded(.down)
            if q > 0.86 || (q > 0.22 && band < 0.34) {
                mark = true
                // a ring runs across the tail
                stroke = strokeGlyph(-p.z, p.y)
            }
        case Tiger.pLeg ..< Tiger.pLeg + 4:
            let fore = part < Tiger.pLeg + 2
            let inner = p.y
            base = lerp(Tiger.orange, Tiger.cream, smooth(0.7, 0.95, p.x) * 0.7)
            if p.y > -0.9 {
                base = lerp(base, Tiger.white, smooth(0.3, 0.7, inner))
                if Tiger.legStripe(p, fore: fore) {
                    mark = true
                    coord = { Tiger.legCoord($0, fore: fore) }
                }
            }
        default:
            break
        }
        if mark {
            var g = stroke
            if g == 0, let c = coord { g = markGlyph(patch, c) }
            if g == 0 { g = ch("|") }
            return (g, nightTint(Tiger.stripe * (0.75 + 0.6 * l)))
        }
        let e = patch.rim()
        if e.edge {
            return (rimGlyph(e.gx, e.gy, round: true), nightTint(base * (0.3 + 0.42 * l)))
        }
        let ramp = Tiger.fur
        let idx = min(Int((0.28 + 0.72 * l) * Float(ramp.count)), ramp.count - 1)
        return (ramp[idx], nightTint(base * (0.42 + 0.62 * l)))
    }
}
