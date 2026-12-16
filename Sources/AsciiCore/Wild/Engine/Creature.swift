// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// Which V2 scene a species, a crowd or a camera setting is for.
public enum SceneKind: String, CaseIterable {
    case jungle
    case philmont
    /// a small patch of ground for one animal close up
    case stage
    /// the engine's own ground for tests and probes
    case test
}

/// Where a kind of animal lives.
public enum Realm: Hashable {
    case ground
    case trees
    case air
}

/// How a kind of animal is described to the options, the settings file and the menus.
public struct Species {
    /// "tiger": lower-case letters and digits, 3...16; the stem of its options' keys
    public let key: String
    /// "tiger", as in a sentence
    public let name: String
    /// "tigers"
    public let names: String
    /// "Tiger", on its box in the options windows
    public let title: String
    /// One sentence for a tooltip and the settings file: "The tiger: it patrols the stream bed."
    public let about: String
    /// which realms it lives in: ground, trees and air
    public let realms: Set<Realm>
    /// the scenes it is in until the user says otherwise (may be empty)
    public let home: Set<SceneKind>
    /// across its body in world units before any option
    public let size: Float
    /// across its body before any option in a scene where it is not `size` × how large animals are there: a langur
    /// on a branch is smaller than a tiger on the ground
    public let sizes: [SceneKind: Float]
    /// how many there can be at most, 1...9
    public let most: Int
    /// how many parts one animal draws with, 1...64: a part gets a rim of its own where it lies on another
    public let parts: Int
    /// how hard it is to push aside when it is in another's way: a tiger is 4, a squirrel 0.6
    public let heft: Float
    /// what about it the user can turn
    public let knobs: [Knob]
    /// how many of it a scene has until the user says otherwise, and how far from one size, where that is not one
    public let crowds: [SceneKind: Crowd]
    /// How much of the scene's light smoothing its cells get: 0 off, 1 the full pass. Kept in 0...1; a value out of
    /// range is clamped and one that is not a number is 0.
    public let smoothing: Float

    /// `title`: its name with a capital unless it says otherwise.
    public init(key: String, name: String, names: String, title: String? = nil, about: String, realms: Set<Realm>,
                home: Set<SceneKind> = [], size: Float, sizes: [SceneKind: Float] = [:], most: Int = 5, parts: Int = 8,
                heft: Float = 1, knobs: [Knob] = [], crowds: [SceneKind: Crowd] = [:], smoothing: Float = 1) {
        self.key = key
        self.name = name
        self.names = names
        self.title = title ?? name.prefix(1).uppercased() + name.dropFirst()
        self.about = about
        self.realms = realms
        self.home = home
        self.size = size
        self.sizes = sizes
        self.most = most
        self.parts = parts
        self.heft = heft
        self.knobs = knobs
        self.crowds = crowds
        self.smoothing = smoothing.isFinite ? clampf(smoothing, 0, 1) : 0
    }

    /// What a scene has of it until the user says otherwise: in each of its homes, its crowd there, or one of one size.
    public func defaults(in kind: SceneKind) -> SpeciesOptions {
        var o = SpeciesOptions()
        o.on = home.contains(kind)
        if let c = crowds[kind] {
            o.count = c.count
            o.spread = c.spread
        }
        return o
    }

    /// How many there are of a kind, and how far they are from one size, 0...1 either way.
    public struct Crowd {
        public let count: Int
        public let spread: Float

        public init(count: Int, spread: Float) {
            self.count = count
            self.spread = spread
        }
    }

    /// One thing about a species the user can turn. Nested, because the options windows have sliders of that name.
    public struct Knob {
        public enum Kind {
            /// Next to the usual: 0 is the usual, and the range must hold 0. The animal is given 1 + the value, after the spread.
            case amount(ClosedRange<Float>)
            /// A value of its own, `usual` until the user says otherwise. The animal is given it as it is, the spread
            /// added to it and the sum kept in the range.
            case level(ClosedRange<Float>, usual: Float)
            /// one of these words; the first is the default
            case choice([String])
        }

        /// "plumage": lower-case letters, 3...12
        public let key: String
        /// "Plumage"
        public let title: String
        /// one sentence about what it does
        public let about: String
        public let kind: Kind
        /// how far one press of an arrow moves a slider: 0.01 unless it says otherwise
        public let step: Float?
        /// For the tools that show one animal alone: no option, no window, no flag has it.
        public let tool: Bool

        public init(key: String, title: String, about: String, kind: Kind, step: Float? = nil, tool: Bool = false) {
            self.key = key
            self.title = title
            self.about = about
            self.kind = kind
            self.step = step
            self.tool = tool
        }
    }
}

/// The day outside. The engine never reads the system clock: whoever shows the scene sets this.
public struct Clock: Equatable {
    /// 0..<24, local time
    public var hour: Float = 12
    /// of the year, 1...366
    public var day: Int = 172

    public init(hour: Float = 12, day: Int = 172) {
        self.hour = hour
        self.day = day
    }

    /// 0 in daylight, 1 at night, easing over dawn (6 to 7) and dusk (19 to 20)
    public var night: Float {
        let h = hour - 24 * (hour / 24).rounded(.down)
        return 1 - smooth(6, 7, h) + smooth(19, 20, h)
    }
}

/// What another animal looks like from outside.
public struct Body {
    /// its `Species.key`
    public let species: String
    /// the same for the whole life of the animal, and no other has it
    public let id: Int
    public let pos: V3
    public let vel: V3
    /// a unit vector: where its front points
    public let facing: V3
    /// across its body, as its species means it
    public let size: Float
    /// how thick its trunk is, from the line through its middle
    public let radius: Float
    /// half its length along `facing`, the rounded ends not counted: 0 for something round
    public let reach: Float
    /// how hard it is to push aside
    public let heft: Float
    /// whether it stands and walks on the ground
    public let onGround: Bool
    /// 0 calm ... 1 threatening, as a jay with its crest up
    public let alarm: Float
    /// a word its species uses for what it is doing now; "" if it says nothing
    public let mood: String

    public init(species: String, id: Int, pos: V3, vel: V3, facing: V3, size: Float, radius: Float, reach: Float,
                heft: Float, onGround: Bool, alarm: Float, mood: String) {
        self.species = species
        self.id = id
        self.pos = pos
        self.vel = vel
        self.facing = facing
        self.size = size
        self.radius = radius
        self.reach = reach
        self.heft = heft
        self.onGround = onGround
        self.alarm = alarm
        self.mood = mood
    }
}

extension Body {
    /// the line through the middle of its trunk, front end first
    public var spine: (front: V3, back: V3) { (pos + facing * reach, pos - facing * reach) }

    /// How far its trunk is from another's, below 0 where the two are in one another; of two that walk, across the ground.
    public func gap(to o: Body) -> Float {
        let a = spine, b = o.spine
        let (pa, pb) = closest(a.front, a.back, b.front, b.back)
        var d = pb - pa
        if onGround && o.onGround { d.y = 0 }
        return simd_length(d) - radius - o.radius
    }

    /// How far its trunk is from a ball at `p`, below 0 where the ball is in it.
    public func gap(to p: V3, radius r: Float) -> Float { simd_length(p - onSpine(p)) - radius - r }

    /// Where a point that is within `margin` of its trunk goes to be out of it; nil if it is not in it.
    public func clear(_ p: V3, margin: Float) -> V3? {
        let n = onSpine(p), off = p - n, len = simd_length(off), r = radius + margin
        guard len < r else { return nil }
        return n + (len > 1e-5 ? off / len : V3(0, 1, 0)) * r
    }

    private func onSpine(_ p: V3) -> V3 {
        let s = spine, d = s.back - s.front, l2 = simd_length_squared(d)
        return l2 > 1e-12 ? s.front + d * clamp01(simd_dot(p - s.front, d) / l2) : pos
    }
}

/// The nearest points of two segments, either of which may be a single point.
public func closest(_ p1: V3, _ q1: V3, _ p2: V3, _ q2: V3) -> (V3, V3) {
    let d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2
    let a = simd_dot(d1, d1), e = simd_dot(d2, d2), f = simd_dot(d2, r)
    let tiny: Float = 1e-8
    if a <= tiny && e <= tiny { return (p1, p2) }
    var s: Float = 0, t: Float = 0
    if a <= tiny {
        t = clamp01(f / e)
    } else {
        let c = simd_dot(d1, r)
        if e <= tiny {
            s = clamp01(-c / a)
        } else {
            let b = simd_dot(d1, d2)
            let den = a * e - b * b
            s = den > tiny ? clamp01((b * f - c * e) / den) : 0
            t = (b * s + f) / e
            if t < 0 {
                t = 0
                s = clamp01(-c / a)
            } else if t > 1 {
                t = 1
                s = clamp01((b - c) / a)
            }
        }
    }
    return (p1 + d1 * s, p2 + d2 * t)
}

/// A log of what could be heard: a word for what, where and how hard, 0...1. Nothing plays them; the scene reads them
/// once every animal has had its step.
public final class CueLog {
    public private(set) var sounds: [(kind: String, at: V3, force: Float)] = []

    public init() {}

    /// Hands over each sound since the last time, and forgets them.
    public func hear(_ each: (_ kind: String, _ at: V3, _ force: Float) -> Void) {
        for s in sounds { each(s.kind, s.at, s.force) }
        sounds.removeAll(keepingCapacity: true)
    }

    fileprivate func add(_ kind: String, at p: V3, force: Float) {
        guard sounds.count < 64 else { return }
        sounds.append((kind, p, force))
    }
}

/// Everything an animal is told about the scene on each step.
public struct World {
    /// seconds since the scene began
    public let time: Float
    public let clock: Clock
    public let scene: SceneKind
    public let room: Room
    /// every animal in the scene now, the same order on every step: where each is now, those that have had their step
    /// in this tick among them
    public let bodies: [Body]
    /// the way the light comes from: a unit vector towards it
    public let light: V3
    private let cues: CueLog

    init(time: Float, clock: Clock, scene: SceneKind, room: Room, bodies: [Body], light: V3, cues: CueLog) {
        self.time = time
        self.clock = clock
        self.scene = scene
        self.room = room
        self.bodies = bodies
        self.light = light
        self.cues = cues
    }

    /// Something that could be heard: a word for what, where and how hard, 0...1. It goes to the cue log only.
    public func sound(_ kind: String, at p: V3, force: Float) {
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite, !force.isNaN else { return }
        cues.add(String(kind.prefix(16)), at: p, force: clampf(force, 0, 1))
    }

    /// every animal but this one
    public func others(than id: Int) -> [Body] { bodies.filter { $0.id != id } }

    /// The nearest other animal to `p` that passes `test`.
    public func nearest(to p: V3, not id: Int, where test: (Body) -> Bool = { _ in true }) -> Body? {
        var best: Body?
        var bestD = Float.greatestFiniteMagnitude
        for b in bodies where b.id != id && test(b) {
            let d = simd_length_squared(b.pos - p)
            if d < bestD {
                bestD = d
                best = b
            }
        }
        return best
    }
}

/// What an animal is given when it is made.
public struct Birth {
    /// which one of its kind, from 0
    public let index: Int
    /// its `Body.id`
    public let id: Int
    /// its own dice, the same for the same scene every time: use them for everything random
    public var dice: RNG
    /// across its body, as it will be set
    public let size: Float
    /// the scene as it is when the animal is made
    public let world: World
    /// those of its kind already made, in order
    public let kin: [Creature]
    /// whether the scene was asked to begin with everyone anywhere they might be, not where it puts each
    public let scattered: Bool

    init(index: Int, id: Int, dice: RNG, size: Float, world: World, kin: [Creature], scattered: Bool) {
        self.index = index
        self.id = id
        self.dice = dice
        self.size = size
        self.world = world
        self.kin = kin
        self.scattered = scattered
    }
}

/// An animal: one class for each species, in Creatures. One is made for each that may be shown and lives as long as
/// the scene; what it did before is its own to keep.
public protocol Creature: AnyObject {
    static var species: Species { get }
    init(_ birth: Birth)
    var pos: V3 { get set }
    var vel: V3 { get }
    /// a unit vector: where its front points
    var facing: V3 { get }
    /// metres its body is held and drawn below its standing height (wading, soaking); 0 unless it says otherwise
    var sink: Float { get }
    /// across its body, as the options and the spread set it; setting it may rebuild what depends on it
    var size: Float { get set }
    /// how thick its trunk is, from the line through its middle; 0.5 × size unless it says otherwise
    var radius: Float { get }
    /// half its length along `facing`, the rounded ends not counted; 0 unless it says otherwise
    var reach: Float { get }
    /// 0 calm ... 1 threatening
    var alarm: Float { get }
    /// a word for what it is doing now, for others to read
    var mood: String { get }
    /// An amount knob, 1 the usual; or a level knob, as it is.
    func set(_ knob: String, to value: Float)
    /// A choice knob: one of its words.
    func set(_ knob: String, to word: String)
    /// 1/60 s of its life.
    func step(dt: Float, world: World)
    /// Its kind has just been switched on: every one of them is told once.
    func wake(world: World)
    /// Moved out of another it ran into, or back into the room, once every animal has had its step: what it does not
    /// move, the other one does.
    func shove(_ by: V3)
    /// Where a point inside its body goes to be out of it, or nil; thin things give way by it.
    func pushOut(_ p: V3, margin: Float) -> V3?
    /// Draws it, as `pen.cam` sees it.
    func draw(_ pen: Pen, world: World)
    /// The character and colour of one of its cells, once everything is drawn.
    func cell(_ patch: Patch) -> (glyph: UInt8, color: V3)
    /// Whether any of its cells give the glow extra light (`glow`); false skips the call for every cell.
    var glows: Bool { get }
    /// The extra glow light behind one of its cells, given the glyph and colour `cell` chose: a halo that the glow
    /// pass blurs, while the glyph keeps its own colour. Zero for none.
    func glow(glyph: UInt8, color: V3) -> V3
}

public extension Creature {
    var radius: Float { 0.5 * size }
    var reach: Float { 0 }
    var alarm: Float { 0 }
    var sink: Float { 0 }
    var mood: String { "" }
    func set(_ knob: String, to value: Float) {}
    func set(_ knob: String, to word: String) {}
    func wake(world: World) {}
    func shove(_ by: V3) { pos += by }
    var glows: Bool { false }
    func glow(glyph: UInt8, color: V3) -> V3 { .zero }
}
