// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// Where an animal may be on land, asked for a body of a given radius, whatever the place is: the ground, the
/// branches and the air above them.
public struct Room {
    /// the depths (z) the eye can see walkers at; the eye looks towards lower z
    public let depth: ClosedRange<Float>
    /// where the eye is, at rest
    public let eye: V3
    /// the height of the ground here
    public let ground: (Float, Float) -> Float
    /// how far to either side the room goes at this depth
    public let halfWidthAt: (Float) -> Float
    /// the highest a point may be at this depth
    public let ceilingAt: (Float) -> Float
    /// what there is to go to, hide in, climb on or keep away from
    public let landmarks: [Landmark]
    /// the main hero's close spot, `lm.lookout.0`: where it fills about half the frame height and looks at the
    /// viewer. Nil when the place has no such landmark.
    public let lookoutHero: Landmark?
    /// where the eye at rest, without sway or drift, shows a world point: shares of the picture from its top left
    /// corner, 0...1 inside it. Nil when the place does not say.
    public var view: ((V3) -> SIMD2<Float>)? = nil
    /// whether solid scenery stands between that eye and a world point. Nil when the place does not say.
    public var hides: ((V3) -> Bool)? = nil

    public init(depth: ClosedRange<Float>, eye: V3, ground: @escaping (Float, Float) -> Float,
                halfWidthAt: @escaping (Float) -> Float, ceilingAt: @escaping (Float) -> Float,
                landmarks: [Landmark] = [], lookoutHero: Landmark? = nil) {
        self.depth = depth
        self.eye = eye
        self.ground = ground
        self.halfWidthAt = halfWidthAt
        self.ceilingAt = ceilingAt
        self.landmarks = landmarks
        self.lookoutHero = lookoutHero
    }

    /// The height of the ground here. Goes through the stored closure under another name so that the method and the
    /// closure do not call one another.
    @inline(__always) private func groundHere(_ x: Float, _ z: Float) -> Float {
        let g = ground
        return g(x, z)
    }

    /// The height of the ground here.
    public func ground(_ x: Float, _ z: Float) -> Float { groundHere(x, z) }

    /// How far to either side the room goes at this depth.
    public func halfWidth(_ z: Float) -> Float { halfWidthAt(z) }

    /// The highest a point may be at this depth.
    public func ceiling(_ z: Float) -> Float { ceilingAt(z) }

    /// Whether the picture shows this point: clear of its edges and of the Dock along the bottom, or with no `margin`
    /// anywhere inside them. True where the place gives no view.
    public func shows(_ p: V3, margin: Bool = true) -> Bool {
        guard let view = view else { return true }
        let q = view(p), m: Float = margin ? 0.03 : 0
        return q.x >= m && q.x <= 1 - m && q.y >= m && q.y <= 0.95
    }

    /// The landmarks of a kind.
    public func landmarks(_ kind: Landmark.Kind) -> [Landmark] { self.landmarks.filter { $0.kind == kind } }

    /// The nearest point to `p` where a ball of this radius is wholly in view and on or above the ground. `sink` is
    /// how far below its standing height (the ground plus the radius) the body may be held, for wading or soaking.
    public func fit(_ p: V3, radius: Float, sink: Float = 0) -> V3 {
        let radius = Room.measure(radius)
        let sink = Room.measure(sink)
        let zLo = depth.lowerBound + radius, zHi = depth.upperBound - radius
        let z = zLo <= zHi ? clampf(p.z, zLo, zHi) : (depth.lowerBound + depth.upperBound) / 2
        let w = max(halfWidth(z) - radius, 0)
        let x = clampf(p.x, -w, w)
        let low = groundHere(x, z) + radius - sink
        let high = ceiling(z) - radius
        return V3(x, p.y.isNaN ? low : max(min(p.y, high), low), z)
    }

    /// How far inside each edge of the room, as `fit` has it, something is: up to its radius, below 0 past that edge.
    public struct Leash {
        public var floor: Float, ceiling: Float, side: Float, back: Float, front: Float
        /// how far its lowest end is under its middle: the ground's edge holds that end
        public var drop: Float = 0
    }

    /// How far inside each edge a ball of this radius at `p` is, its lowest end `drop` under it.
    public func leash(_ p: V3, radius: Float, drop: Float = 0) -> Leash {
        let radius = Room.measure(radius), drop = Room.measure(drop)
        return Leash(floor: min(p.y - drop - groundHere(p.x, p.z), radius), ceiling: min(ceiling(p.z) - p.y, radius),
                     side: min(halfWidth(p.z) - abs(p.x), radius), back: min(p.z - depth.lowerBound, radius),
                     front: min(depth.upperBound - p.z, radius), drop: drop)
    }

    /// The nearest point to `p` that is no nearer to any edge, or further past it, than the leash lets it be.
    public func keep(_ p: V3, _ l: Leash) -> V3 {
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return p }
        let zLo = depth.lowerBound + l.back, zHi = depth.upperBound - l.front
        let z = zLo <= zHi ? clampf(p.z, zLo, zHi) : p.z
        let w = max(halfWidth(z) - l.side, 0)
        let x = clampf(p.x, -w, w)
        let low = groundHere(x, z) + l.floor + l.drop, high = ceiling(z) - l.ceiling
        return V3(x, low <= high ? clampf(p.y, low, high) : max(p.y, low), z)
    }

    /// The nearest point to `p` where a ball of this radius is within what nothing may pass: not in the ground, and
    /// only `leeway` past the sides, the top and the far end of the room. Unlike `fit` it leaves an animal its own way
    /// of keeping in view. `sink` is how far below its standing height the body may be held.
    public func contain(_ p: V3, radius: Float, sink: Float = 0) -> V3 {
        let radius = Room.measure(radius)
        let sink = Room.measure(sink)
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return fit(p, radius: radius, sink: sink) }
        var q = p
        let zLo = depth.lowerBound - Room.leeway + radius, zHi = depth.upperBound + Room.leeway - radius
        q.z = clampf(q.z, zLo, max(zHi, zLo))
        let w = halfWidth(q.z) + Room.leeway - radius
        q.x = clampf(q.x, -w, w)
        q.y = min(q.y, ceiling(q.z) + Room.leeway - radius)
        q.y = max(q.y, groundHere(q.x, q.z) + radius - sink)
        return q
    }

    /// how far past the edge of the picture `contain` lets anyone go
    public static let leeway: Float = 1.5

    /// The point on the ground nearest to `p` where a body of this radius is still in view.
    public func stand(_ p: V3, radius: Float = 0) -> V3 {
        let r = Room.measure(radius)
        let z = clampf(p.z, depth.lowerBound, depth.upperBound)
        let w = max(halfWidth(z) - r, 0)
        let x = clampf(p.x, -w, w)
        return V3(x, groundHere(x, z), z)
    }

    /// a radius that is not a number, below nothing or out of all measure is none
    private static func measure(_ r: Float) -> Float { r >= 0 && r < 100 ? r : 0 }

    /// Anywhere a ball of this radius may be, in the air.
    public func somewhere(radius: Float, _ dice: inout RNG) -> V3 {
        let z = dice.range(depth.lowerBound, depth.upperBound)
        let x = dice.range(-1, 1) * halfWidth(z)
        let low = groundHere(x, z)
        let y = dice.range(low, max(ceiling(z), low))
        return fit(V3(x, y, z), radius: radius)
    }

    /// Anywhere on the ground a walker of any size may stand.
    public func somewhereOnGround(_ dice: inout RNG) -> V3 {
        let z = dice.range(depth.lowerBound, depth.upperBound)
        return stand(V3(dice.range(-1, 1) * halfWidth(z), 0, z))
    }
}

/// Something in a place an animal may go to, hide in, climb on or keep away from.
public struct Landmark {
    public enum Kind: Equatable {
        /// where the first of a realm begins when the scene is not scattered
        case start(Realm)
        /// a tree trunk: the segment `a` (base) to `b` (top), this thick: climbable
        case trunk
        /// a branch: the segment `a` to `b` a bird or a climber can sit on
        case perch
        /// a pool: centre `at`, half extents `across`, surface at `at.y`
        case water
        /// a log or a rock a walker can turn over
        case dig
        /// something hung up, the bear bag
        case cache
        /// a trunk to rub on
        case scratch
        /// a spot with a view of the eye
        case lookout
    }

    public let kind: Kind
    /// the middle of it: for a segment, its middle
    public let at: V3
    /// half its width across and in depth
    public let across: SIMD2<Float>
    /// how high it stands over the ground
    public let high: Float
    /// how much an animal likes it, 0...1
    public let liking: Float
    /// the ends of its segment, for a trunk or a perch; equal to `at` otherwise
    public let a: V3
    public let b: V3
    /// how thick the trunk or the perch is about its segment
    public let radius: Float

    public init(_ kind: Kind, at: V3, across: SIMD2<Float> = .zero, high: Float = 0, liking: Float = 1,
                a: V3? = nil, b: V3? = nil, radius: Float = 0) {
        self.kind = kind
        self.at = at
        self.across = across
        self.high = high
        self.liking = liking
        self.a = a ?? at
        self.b = b ?? at
        self.radius = radius
    }

    /// How far a place is from its middle, as a share of its size: under 1 is inside, far for one of no size.
    public func spread(_ x: Float, _ z: Float) -> Float {
        guard across.x > 0, across.y > 0 else { return .greatestFiniteMagnitude }
        let ex = (x - at.x) / across.x, ez = (z - at.z) / across.y
        return (ex * ex + ez * ez).squareRoot()
    }
}
