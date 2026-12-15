// Ported from ASCII Reef 1.9.0 (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) a0s. See THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The shared shading recipe, taken from ASCII Reef's clownfish: one light term that makes the side turned to the eye
/// brightest and rounds the form, a short ramp of glyphs indexed by that light, a rim where a part turns away from the
/// light or lies on another part, and a colour that sinks with the light.
public enum Shade {
    /// The light of a surface point: `min(ambient + sun × max(0, n·light) + facing × f², 1) × (0.45 + 0.55 × fog(z))`,
    /// where `f = max(0, n·normalize(cam.pos - p))` and `z` is the point's projected depth. The defaults are the
    /// clownfish's own weights: ambient 0.3, sun 0.5, facing 0.3. A value that is not a number comes out as 0.
    @inline(__always)
    public static func lum(normal n: V3, at p: V3, cam: Camera, light: V3,
                           ambient: Float = 0.3, sun: Float = 0.5, facing: Float = 0.3) -> Float {
        let toCam = norm(cam.pos - p)
        let f = max(0, simd_dot(n, toCam))
        let lit = ambient + sun * max(0, simd_dot(n, light)) + facing * f * f
        let z = cam.project(p).z
        let v = min(lit, 1) * (0.45 + 0.55 * cam.fog(z))
        return v.isFinite ? clamp01(v) : 0
    }

    /// The rim glyph of a cell: the part's outline where the form turns away from the light (`lum < below`), and
    /// always between two parts of the same animal. nil where the cell is not on a rim that shows one.
    @inline(__always)
    public static func rim(_ patch: Patch, lum: Float, below: Float = 0.5, round: Bool = true) -> UInt8? {
        let e = patch.rim()
        guard e.edge else { return nil }
        guard lum < below || patch.rimMeetsPart() else { return nil }
        return rimGlyph(e.gx, e.gy, round: round)
    }

    /// The colour of a cell of light `lum`: the material's base colour times `floor + k × lum`.
    @inline(__always)
    public static func color(_ base: V3, lum: Float, floor: Float = 0.36, k: Float = 0.7) -> V3 {
        base * (floor + k * (lum.isFinite ? lum : 0))
    }

    /// True on `count` evenly spaced bands of `duty` (0...1) along a coordinate `u` in 0...1, each band starting at
    /// the beginning of its period: for wide markings such as stripes. `wobble` wavers the band edges by up to that
    /// share of a period, clamped to ±0.25 so that the bands cannot fold over one another.
    public static func band(_ u: Float, count: Float, duty: Float, wobble: Float = 0) -> Bool {
        guard u.isFinite, count.isFinite, count > 0, duty.isFinite else { return false }
        let d = clamp01(duty)
        guard d > 0 else { return false }
        let phase = u * count
        guard phase.isFinite else { return false }
        let w = wobble.isFinite ? clampf(wobble, -0.25, 0.25) : 0
        let p = phase + w * sin(phase * TAU)
        let frac = p - p.rounded(.down)
        return frac < d
    }
}

/// A short ramp of glyphs, light to heavy, indexed by light with a gamma so that the light end gets more of the
/// cells. The clownfish indexes its ramp as `min(Int(pow(clamp01(lum), gamma) * n), n - 1)`.
public struct Ramp {
    private let glyphs: [UInt8]
    private let gamma: Float

    /// `glyphs` from the lightest to the heaviest character; `gamma` below 1 gives the lighter end more of the ramp.
    /// A gamma that is not a positive number is taken as the usual 0.85.
    public init(_ glyphs: String, gamma: Float = 0.85) {
        self.glyphs = Array(glyphs.utf8)
        self.gamma = gamma.isFinite && gamma > 0 ? gamma : 0.85
    }

    /// How many glyphs the ramp holds.
    public var count: Int { glyphs.count }

    /// The glyph for light `lum`: `min(Int(pow(clamp01(lum), gamma) * n), n - 1)`. Zero, a number that is not one, or
    /// too little light gives the first glyph; an empty ramp gives 0.
    public func glyph(_ lum: Float) -> UInt8 {
        guard !glyphs.isEmpty else { return 0 }
        let n = glyphs.count
        let scaled = pow(clamp01(lum), gamma) * Float(n)
        guard scaled.isFinite else { return glyphs[n - 1] }
        return glyphs[min(Int(scaled), n - 1)]
    }
}
