// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// A slow flight of the eye over what the place built, for screens that keep what stands still on them (OLED): it
/// goes sideways and up and down, looking the same way, on two sums of slow sines whose periods never come round
/// together. A stub for the interfaces; the engine task fills it in.
struct Flight {
    /// how far it goes either way: about this many characters at the middle of the place; 0 stays put
    var chars: Float = 0

    init() {}

    /// Its own dice, from the seed: nobody else draws from them.
    init(seed: UInt64) {
        _ = seed
    }

    /// How far the eye is moved at `t`. `perUnit`: how many columns what is at the middle of the place moves for each
    /// unit the eye does; `across`, `down`, `up`: the most the place lets it go each way, in units.
    func offset(_ t: Float, perUnit: Float, across: Float = .infinity, down: Float, up: Float) -> V3 {
        _ = (t, perUnit, across, down, up)
        return .zero
    }
}

/// How a scene is described to the options, the settings file and the menus: what `Species` is for an animal. Each
/// habitat says it of itself, in `place`.
struct Place {
    /// its `SceneKind`, as it is written: "jungle"
    let key: String
    /// its name in a menu, "Jungle"
    let title: String
    /// one sentence for a tooltip and the settings file
    let about: String
    /// whether the place is offered in menus; the test place is not
    let listed: Bool
    /// what about the place itself the user can turn
    let knobs: [Species.Knob]

    init(key: String, title: String, about: String, listed: Bool = true, knobs: [Species.Knob] = []) {
        self.key = key
        self.title = title
        self.about = about
        self.listed = listed
        self.knobs = knobs
    }
}

/// The character grid a scene is drawn into.
struct Grid {
    let cols: Int
    let rows: Int
    let cellAspect: Float
    /// Cells along a line for each one at the default character size. What a place measures in cells
    /// takes this many times more of them, to look the same.
    var density: Float = 1

    init(cols: Int, rows: Int, cellAspect: Float, density: Float = 1) {
        self.cols = max(cols, 1)
        self.rows = max(rows, 1)
        self.cellAspect = cellAspect.isFinite && cellAspect > 0 ? cellAspect : 2
        self.density = density.isFinite && density > 0 ? density : 1
    }

    /// width over height of the whole picture
    var aspect: Float { Float(cols) / (Float(rows) * cellAspect) }
}

/// A place animals can be put in: its ground, its trees, its air, its eye and its light.
protocol Habitat: AnyObject {
    /// what the options, the settings file and the menus are told of it
    static var place: Place { get }
    /// where the animals may be, and what is there for them, as the place describes it
    var room: Room { get }
    var cam: Camera { get set }
    /// The eye of the first frame. What is laid on the world a cell at a time (grain, leaves, marks) is laid out by
    /// the cells it sees and stays where it was laid as the eye sways.
    var firstEye: Camera { get set }
    /// how the eye flies over the place, on top of its own sway
    var flight: Flight { get set }
    /// the way the light comes from: a unit vector towards the sun or the moon
    var light: V3 { get }
    /// which scene this is
    var kind: SceneKind { get }
    /// the hour and day outside
    func setClock(_ clock: Clock)
    func step(dt: Float, t: Float)
    func look(_ t: Float)
    /// One of its `place.knobs` that is a number has been turned, or is as it was saved: its value as it is.
    func set(_ knob: String, to value: Float)
    /// The same for a knob that is a choice: the word chosen.
    func set(_ knob: String, to word: String)
    /// Draws everything. `cast` draws the animals as an eye sees them, into the picture or into a map of the place's
    /// own.
    func draw(_ buf: CellBuffer, t: Float, cast: (CellBuffer, Camera) -> Void)
    /// The character and colour of a cell that is ground, sky or something of this place. True if it is a character
    /// of an object.
    func resolve(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float) -> Bool
    /// After every cell has its character: light that falls on whole surfaces and the sky behind the cells, per cell.
    func finish(_ buf: CellBuffer, backdrop: inout [V3], t: Float)
    /// the sky gradient behind the cells
    var backdrop: Backdrop { get }
    var glowStrength: Float { get }
}

extension Habitat {
    func set(_ knob: String, to value: Float) {}
    func set(_ knob: String, to word: String) {}
    func finish(_ buf: CellBuffer, backdrop: inout [V3], t: Float) {}
    var glowStrength: Float { 0.34 }
}
