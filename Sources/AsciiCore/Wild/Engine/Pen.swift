// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation

/// What an animal draws itself with: surfaces, threads and dots, each in one of its parts. It writes no character and
/// no colour: `Creature.cell` chooses them afterwards from what was kept in each cell.
public struct Pen {
    /// the eye it is drawn for: the one the picture is seen with, or another eye the scene casts with
    public let cam: Camera
    private let buf: CellBuffer
    private let ids: Ids
    private let log: Log?

    init(_ buf: CellBuffer, _ cam: Camera, ids: Ids, log: Log? = nil) {
        self.buf = buf
        self.cam = cam
        self.ids = ids
        self.log = log
    }

    /// Whether this pen draws into a map of the light rather than a picture. A map keeps the depth alone, of the far
    /// side of what casts a shadow; a picture keeps colours and the side facing the eye.
    public var isShadowMap: Bool { buf.undersides || buf.depthOnly }

    /// A triangle of points projected with `cam`. `part` is one of `Species.parts`, from 0: each part gets a rim of
    /// its own where it lies on another.
    @inline(__always) public func surface(_ a: Vtx, _ b: Vtx, _ c: Vtx, part: Int = 0) {
        buf.tri(a, b, c, mat: Mat.creature, oid: ids.oid(part))
        log?.marks.append(.surface(a, b, c, part: part))
    }

    /// A line thinner than a cell between two projected points, its light going from `lumA` to `lumB`: it keeps a
    /// limb narrower than a cell from breaking up.
    @inline(__always) public func thread(_ a: V3, _ b: V3, lumA: Float, lumB: Float, par: V3, part: Int = 0) {
        buf.thread(a, b, mat: Mat.creature, oid: ids.oid(part), lumA: lumA, lumB: lumB, par: par)
        log?.marks.append(.thread(a, b, lumA: lumA, lumB: lumB, par: par, part: part))
    }

    /// One cell at a projected point, for a feature smaller than a cell. It is kept a little nearer than it is, so
    /// that it shows on the surface it sits on: see `CellBuffer.dot`.
    @inline(__always) public func dot(_ s: V3, lum: Float, par: V3, part: Int = 0) {
        buf.dot(s, mat: Mat.creature, oid: ids.oid(part), lum: lum, par: par)
        log?.marks.append(.dot(s, lum: lum, par: par, part: part))
    }

    /// Everything a pen was given, in order, besides drawing it: for a tool that shows the triangles themselves.
    public final class Log {
        public enum Mark {
            case surface(Vtx, Vtx, Vtx, part: Int)
            case thread(V3, V3, lumA: Float, lumB: Float, par: V3, part: Int)
            case dot(V3, lum: Float, par: V3, part: Int)
        }
        public var marks: [Mark] = []
    }

    /// The object ids of one animal: its parts in order, in one run.
    public struct Ids {
        private let first: Int
        private let last: Int

        /// A run with nothing in it still gives every part the one object id at its start.
        public init(_ run: Range<Int>) {
            first = run.lowerBound
            last = max(run.count - 1, 0)
        }

        /// a part out of range is the nearest there is
        @inline(__always) public func oid(_ part: Int) -> UInt16 {
            UInt16(truncatingIfNeeded: first + min(max(part, 0), last))
        }

        @inline(__always) public func part(_ oid: UInt16) -> Int { Int(oid) - first }

        /// Whether this object id is one of the animal's parts: its parts are one run.
        @inline(__always) public func owns(_ oid: UInt16) -> Bool {
            let k = Int(oid) - first
            return k >= 0 && k <= last
        }
    }
}

/// One cell of an animal, as `Creature.cell` is given it: what was kept there of what it drew.
public struct Patch {
    /// where it is, in cells from the top left
    public private(set) var col: Int
    public private(set) var row: Int
    private let buf: CellBuffer
    private var i: Int
    private var ids: Pen.Ids

    init(_ buf: CellBuffer, _ col: Int, _ row: Int, ids: Pen.Ids) {
        self.buf = buf
        self.col = col
        self.row = row
        i = row * buf.cols + col
        self.ids = ids
    }

    /// the light of the surface here, interpolated: a number from 0 up
    public var lum: Float { @inline(__always) get { buf.lum[i] } }
    /// what the vertices or the thread carried, interpolated
    public var par: V3 { @inline(__always) get { buf.par[i] } }
    /// which of its parts, from 0
    public var part: Int { @inline(__always) get { ids.part(buf.oid[i]) } }

    /// Whether the cell is on the visible rim of its part, and which way the rim runs: (gx, gy) points into the part.
    @inline(__always) public func rim() -> (edge: Bool, gx: Float, gy: Float) { buf.rim(col, row) }

    /// Whether a cell beside this one is another part of the same animal (not the background and not another
    /// animal): the rim between two parts always shows, in the light as in the dark.
    @inline(__always) public func rimMeetsPart() -> Bool {
        let id = buf.oid[i]
        @inline(__always) func otherPart(_ dc: Int, _ dr: Int) -> Bool {
            let cc = col + dc, rr = row + dr
            guard cc >= 0, rr >= 0, cc < buf.cols, rr < buf.rows else { return false }
            let j = rr * buf.cols + cc
            let o = buf.oid[j]
            return buf.mat[j] == Mat.creature && o != id && ids.owns(o)
        }
        return otherPart(-1, 0) || otherPart(1, 0) || otherPart(0, -1) || otherPart(0, 1)
    }

    /// `par` of the cell this many columns and rows away where that is of this part too, else of this cell.
    @inline(__always) public func near(_ dc: Int, _ dr: Int) -> V3 {
        let cc = col + dc, rr = row + dr
        guard cc >= 0, rr >= 0, cc < buf.cols, rr < buf.rows else { return buf.par[i] }
        let j = rr * buf.cols + cc
        return buf.oid[j] == buf.oid[i] && buf.mat[j] == buf.mat[i] ? buf.par[j] : buf.par[i]
    }

    /// How far this cell's part stands in front of another part of the same animal at `dc` columns and `dr` rows, in
    /// depth along the eye's forward axis: positive when the neighbour is further from the eye than this cell, negative
    /// when the neighbour is nearer. Nil where that cell is out of the picture, this cell's own part, or not another
    /// part of this animal (the background, scenery, or another animal).
    @inline(__always) public func partFrontGap(_ dc: Int, _ dr: Int) -> Float? {
        let cc = col + dc, rr = row + dr
        guard cc >= 0, rr >= 0, cc < buf.cols, rr < buf.rows else { return nil }
        let j = rr * buf.cols + cc
        let o = buf.oid[j]
        guard buf.mat[j] == Mat.creature, o != buf.oid[i], ids.owns(o) else { return nil }
        let z = buf.depth[i], n = buf.depth[j]
        guard z.isFinite, n.isFinite else { return nil }
        return n - z
    }

    /// Whether the cell at `dc` columns and `dr` rows is outside this cell's part without being another part of the
    /// same animal: the background, scenery behind, or another animal. A side out of the picture, a neighbour of this
    /// cell's own part, another part of this animal, or something that covers it from nearer is not outside.
    @inline(__always) public func sideIsOutside(_ dc: Int, _ dr: Int) -> Bool {
        let cc = col + dc, rr = row + dr
        guard cc >= 0, rr >= 0, cc < buf.cols, rr < buf.rows else { return false }
        let j = rr * buf.cols + cc
        if buf.oid[j] == buf.oid[i] && buf.mat[j] == buf.mat[i] { return false }
        let o = buf.oid[j]
        if buf.mat[j] == Mat.creature && ids.owns(o) { return false }
        let z = buf.depth[i], n = buf.depth[j]
        if buf.mat[j] != Mat.empty && n.isFinite && z.isFinite && n < z - 0.02 { return false }
        return true
    }

    /// The one patch the scene moves from cell to cell as it goes through the picture, so that no cell makes its own.
    public struct Cursor {
        private var patch: Patch

        public init(_ buf: CellBuffer) { patch = Patch(buf, 0, 0, ids: Pen.Ids(0..<1)) }

        @inline(__always) public mutating func cell(_ owner: Creature, _ c: Int, _ r: Int, _ i: Int, ids: Pen.Ids) -> (glyph: UInt8, color: V3) {
            patch.col = c
            patch.row = r
            patch.i = i
            patch.ids = ids
            return owner.cell(patch)
        }
    }
}
