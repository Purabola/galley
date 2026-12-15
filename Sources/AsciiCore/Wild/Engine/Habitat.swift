// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// How a scene is described to the options, the settings file and the menus: what `Species` is for an animal. Each
/// habitat says it of itself, in `place`.
public struct Place {
    /// its `SceneKind`, as it is written: "jungle"
    public let key: String
    /// its name in a menu, "Jungle"
    public let title: String
    /// one sentence for a tooltip and the settings file
    public let about: String
    /// whether the place is offered in menus; the test place is not
    public let listed: Bool
    /// what about the place itself the user can turn
    public let knobs: [Species.Knob]

    public init(key: String, title: String, about: String, listed: Bool = true, knobs: [Species.Knob] = []) {
        self.key = key
        self.title = title
        self.about = about
        self.listed = listed
        self.knobs = knobs
    }
}

/// The character grid a scene is drawn into.
public struct Grid {
    public let cols: Int
    public let rows: Int
    /// Cell height / cell width (about 1.8 for a text cell; the default is 2). Not width / height:
    /// `GlyphCanvas.cellAspect` is the other way up, so a host must invert it before making a grid.
    public let cellAspect: Float
    /// Cells along a line for each one at the default character size. What a place measures in cells
    /// takes this many times more of them, to look the same.
    public var density: Float = 1

    public init(cols: Int, rows: Int, cellAspect: Float, density: Float = 1) {
        self.cols = max(cols, 1)
        self.rows = max(rows, 1)
        self.cellAspect = cellAspect.isFinite && cellAspect > 0 ? cellAspect : 2
        self.density = density.isFinite && density > 0 ? density : 1
    }

    /// width over height of the whole picture
    public var aspect: Float { Float(cols) / (Float(rows) * cellAspect) }
}

/// A place animals can be put in: its ground, its trees, its air, its eye and its light.
public protocol Habitat: AnyObject {
    /// what the options, the settings file and the menus are told of it
    static var place: Place { get }
    /// A place is made for a grid and a seed; it keeps its own dice from the seed.
    init(grid: Grid, seed: UInt64)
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
    /// The character and colour of a cell that is ground, sky or something of this place, `lit` saying how much of
    /// the light reaches a point. True if it is a character of an object.
    func resolve(_ buf: CellBuffer, _ c: Int, _ r: Int, t: Float, lit: ShadowMap) -> Bool
    /// After every cell has its character: light that falls on whole surfaces and the sky behind the cells, per cell.
    func finish(_ buf: CellBuffer, backdrop: inout [V3], t: Float)
    /// the sky gradient behind the cells
    var backdrop: Backdrop { get }
    var glowStrength: Float { get }
}

public extension Habitat {
    func set(_ knob: String, to value: Float) {}
    func set(_ knob: String, to word: String) {}
    func finish(_ buf: CellBuffer, backdrop: inout [V3], t: Float) {}
    var glowStrength: Float { 0.34 }
}
