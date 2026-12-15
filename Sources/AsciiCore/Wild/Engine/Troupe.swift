// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation

/// What the options make of a species in a scene, with every nil taken as the species' own default for that scene.
struct Resolved {
    var on: Bool
    var count: Int
    var size: Float
    var spread: Float
    var values: [String: Float]
    var choices: [String: String]
}

/// The animals of one species in a scene, and what the options have set for them.
public final class Troupe {
    /// the object ids of the animals begin here, above every one a place draws with
    public static let firstOid = 2048
    /// and their `Body.id`s here
    public static let firstId = 1
    /// the most object ids one animal may have
    public static let mostParts = 64
    /// how many of a species there can be at most, and so how many object id slots each species has
    public static let mostAnimals = 9
    /// the object ids one species has to itself: every one of its animals and parts
    public static let slotOids = mostAnimals * mostParts

    public let species: Species
    public let animals: [Creature]
    /// the object ids each animal draws with: its parts in order
    public let oids: [Range<Int>]
    public let firstId: Int
    /// whether the place can hold them
    public let fits: Bool
    public private(set) var shown: Bool
    /// next to the size the place gives them, 1 as it is
    public var scale: Float = 1
    /// how far they are from one size, 0...1 either way
    public var spread: Float = 0
    /// the amount and level knobs as the options have them
    public private(set) var values: [String: Float] = [:]
    public private(set) var choices: [String: String] = [:]
    /// how many there are
    public var count: Int { animals.count }

    /// the size of one in this place
    private let usual: Float
    private let sizeAt: [Float]
    private var knobAt: [String: [Float]] = [:]
    /// what each animal was last given
    private var sizes: [Float]
    private var given: [[String: Float]]
    private var told: [[String: String]]
    private let world: () -> World

    /// who is active now
    public var active: ArraySlice<Creature> { shown && fits ? animals[...] : [] }

    /// `world` is the scene as it is now, for those that are made and those that are woken.
    /// `slot` is its species' place in `Creatures.all`: its object and body ids come from it.
    init(_ type: Creature.Type, seed: UInt64, slot: Int, kind: SceneKind, options: SpeciesOptions,
         world: @escaping () -> World) {
        let s = type.species
        species = s
        self.world = world
        let now = world()
        let room = now.room
        fits = !s.realms.isEmpty
        firstId = Troupe.firstId + max(slot, 0) * Troupe.mostAnimals
        let firstOid = Troupe.firstOid + max(slot, 0) * Troupe.slotOids
        usual = s.sizes[kind] ?? s.size
        let most = min(max(s.most, 1), Troupe.mostAnimals)
        let parts = min(max(s.parts, 1), Troupe.mostParts)
        let r = Troupe.resolve(s, options, in: kind)
        let n = min(max(r.count, 1), most)
        sizeAt = Troupe.order(0, "size")
        let born = usual
        var made: [Creature] = []
        var ids: [Range<Int>] = []
        for i in 0..<n {
            let dice = Troupe.dice(seed: seed, key: s.key, index: i)
            ids.append((firstOid + i * parts)..<(firstOid + (i + 1) * parts))
            let birth = Birth(index: i, id: firstId + i, dice: dice, size: born, world: now, kin: made, scattered: false)
            made.append(type.init(birth))
        }
        animals = made
        oids = ids
        sizes = [Float](repeating: born, count: n)
        given = [[String: Float]](repeating: [:], count: n)
        told = [[String: String]](repeating: [:], count: n)
        for (j, k) in s.knobs.enumerated() { knobAt[k.key] = Troupe.order(j + 1, k.key) }
        shown = fits && r.on
        apply(r)
        // the first of each kind begins at the start landmark of its first realm, where the place has one
        if let realm = [Realm.ground, .trees, .air].first(where: { s.realms.contains($0) }),
           let at = room.landmarks(.start(realm)).first?.at, let first = made.first {
            let to = room.fit(at, radius: first.radius)
            first.shove(to - first.pos)
        }
    }

    /// The options of a species worked out against the species' own defaults for this scene.
    static func resolve(_ s: Species, _ o: SpeciesOptions, in kind: SceneKind) -> Resolved {
        let d = s.defaults(in: kind)
        var r = Resolved(on: o.on ?? d.on ?? false, count: 1, size: 0, spread: 0, values: [:], choices: [:])
        let rawCount = o.count ?? d.count ?? 1
        r.count = min(max(rawCount, 1), min(max(s.most, 1), Troupe.mostAnimals))
        let rawSize = o.size ?? 0
        r.size = rawSize.isFinite ? clampf(rawSize, SceneOptions.sizes.lowerBound, SceneOptions.sizes.upperBound) : 0
        let rawSpread = o.spread ?? d.spread ?? 0
        r.spread = rawSpread.isFinite ? clampf(rawSpread, SceneOptions.spreads.lowerBound, SceneOptions.spreads.upperBound) : 0
        for k in s.knobs {
            switch k.kind {
            case .amount(let range):
                let v = o.knobs[k.key] ?? 0
                r.values[k.key] = v.isFinite ? clampf(v, range.lowerBound, range.upperBound) : 0
            case .level(let range, let usual):
                let v = o.knobs[k.key] ?? usual
                r.values[k.key] = v.isFinite ? clampf(v, range.lowerBound, range.upperBound) : clampf(usual, range.lowerBound, range.upperBound)
            case .choice(let words):
                let w = o.choices[k.key] ?? words.first ?? ""
                r.choices[k.key] = words.contains(w) ? w : (words.first ?? "")
            }
        }
        return r
    }

    /// Gives the animals a set of options already worked out, where that is not what they have.
    func apply(_ r: Resolved) {
        scale = 1 + r.size
        spread = r.spread
        values = r.values
        choices = r.choices
        refresh()
    }

    /// A live change of the options: size, spread and knobs, without making the animals again.
    func apply(options: SpeciesOptions, in kind: SceneKind) {
        apply(Troupe.resolve(species, options, in: kind))
    }

    func wake() {
        let now = world()
        for a in animals { a.wake(world: now) }
    }

    /// Gives each animal what the options make of it, where that is not what it has.
    private func refresh() {
        for (i, a) in animals.enumerated() {
            let size = usual * scale * (1 + spread * (sizeAt.indices.contains(i) ? sizeAt[i] : 0))
            if size != sizes[i] {
                sizes[i] = size
                a.size = size
            }
            for k in species.knobs {
                switch k.kind {
                case .amount:
                    let at = knobAt[k.key]?[i] ?? 0
                    give(a, i, k.key, (1 + values[k.key, default: 0]) * (1 + spread * at))
                case .level(let r, let usual):
                    let at = knobAt[k.key]?[i] ?? 0
                    give(a, i, k.key, clampf(values[k.key, default: usual] + spread * at, r.lowerBound, r.upperBound))
                case .choice(let words):
                    let w = choices[k.key] ?? words.first ?? ""
                    if told[i][k.key] != w {
                        told[i][k.key] = w
                        a.set(k.key, to: w)
                    }
                }
            }
        }
    }

    private func give(_ a: Creature, _ i: Int, _ key: String, _ v: Float) {
        guard given[i][key] != v else { return }
        given[i][key] = v
        a.set(key, to: v)
    }

    /// How far each of a kind is from the middle, as a share of the spread, of its size (`place` 0) or of the knob at
    /// `place` - 1: the first in the middle, the next two at the ends, so that three already span it, then the others in
    /// pairs. The largest is never the one with the most of a knob, and the pairs come in another order for each knob.
    static func order(_ place: Int, _ key: String) -> [Float] {
        var pairs: [Float] = [0.5, 0.75, 0.25]
        if place > 0 { pairs = Array(pairs[(place % 3)...] + pairs[..<(place % 3)]) }
        let signs = hash(key)
        var all: [Float] = place == 0 ? [0, 1, -1] : [0, -1, 1]
        for (i, p) in pairs.enumerated() {
            let s: Float = place == 0 || signs >> UInt64(i) & 1 == 0 ? 1 : -1
            all += [s * p, -s * p]
        }
        return all
    }

    /// The dice of one animal: its own whatever else is in the scene, from the scene's seed, its species and which one
    /// of its kind it is.
    static func dice(seed: UInt64, key: String, index: Int) -> RNG {
        RNG(mix(seed ^ mix(hash(key) &+ UInt64(index))))
    }

    /// splitmix64's finish: inputs next to each other come out far apart, where `RNG` begins alike for n and n + 1
    /// whenever n is odd
    static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    static func hash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }
}
