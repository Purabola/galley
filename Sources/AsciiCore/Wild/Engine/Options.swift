// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation

/// What one scene has of a species, as the user has set it. A nil is the species' own default for that scene.
public struct SpeciesOptions: Codable, Equatable {
    /// whether the species is there at all
    public var on: Bool?
    /// how many, 1...`Species.most`
    public var count: Int?
    /// next to the size the scene gives: 0 the usual, -0.5 half, 1 twice; -0.95...2
    public var size: Float?
    /// how far they are from one another either way: 0 alike, 0.5 the most; 0...0.5
    public var spread: Float?
    /// by the knob's key: an amount knob next to the usual, a level knob as it is
    public var knobs: [String: Float]
    /// by the knob's key: the word chosen of a choice knob
    public var choices: [String: String]

    public init(on: Bool? = nil, count: Int? = nil, size: Float? = nil, spread: Float? = nil,
                knobs: [String: Float] = [:], choices: [String: String] = [:]) {
        self.on = on
        self.count = count
        self.size = size
        self.spread = spread
        self.knobs = knobs
        self.choices = choices
    }

    private enum CodingKeys: String, CodingKey {
        case on, count, size, spread, knobs, choices
    }

    /// Reads what is there and leaves the rest at nil: a missing key, or one of the wrong kind, is the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? nil
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? nil
        size = (try? c.decodeIfPresent(Float.self, forKey: .size)) ?? nil
        spread = (try? c.decodeIfPresent(Float.self, forKey: .spread)) ?? nil
        knobs = ((try? c.decodeIfPresent([String: Float].self, forKey: .knobs)) ?? nil) ?? [:]
        choices = ((try? c.decodeIfPresent([String: String].self, forKey: .choices)) ?? nil) ?? [:]
    }
}

/// What one scene has of its own; each scene keeps its own.
public struct SceneOptions: Codable, Equatable {
    /// OLED drift: 0 off, or 0.5...10 characters the eye flies either way; see `SceneOptions.drifts`
    public var drift: Float
    /// the species by key: only those the user has set away from the default
    public var species: [String: SpeciesOptions]
    /// the dice of the scene; nil is the host's default
    public var seed: UInt64?

    /// what a species' `size` may be: -0.5 half, 1 twice
    public static let sizes: ClosedRange<Float> = -0.95...2
    /// what a species' `spread` may be
    public static let spreads: ClosedRange<Float> = 0...0.5
    /// what `drift` may be when it is not 0
    public static let drifts: ClosedRange<Float> = 0.5...10

    public init(drift: Float = 0, species: [String: SpeciesOptions] = [:], seed: UInt64? = nil) {
        self.drift = drift
        self.species = species
        self.seed = seed
    }

    private enum CodingKeys: String, CodingKey {
        case drift, species, seed
    }

    /// Reads what is there and leaves the rest at their defaults: a missing key, or one of the wrong kind, is the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        drift = ((try? c.decodeIfPresent(Float.self, forKey: .drift)) ?? nil) ?? 0
        species = ((try? c.decodeIfPresent([String: SpeciesOptions].self, forKey: .species)) ?? nil) ?? [:]
        seed = (try? c.decodeIfPresent(UInt64.self, forKey: .seed)) ?? nil
    }
}
