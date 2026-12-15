// Galley V2 import types: the shared look rules for imported models (glTF animals and places) and for pre-rendered
// Blender pass frames. ModelCreature and PassFrame both resolve their cells through `ModelLook.cell`.
import Foundation
#if canImport(simd)
import simd
#endif

/// How one cell of an imported model becomes a character and a colour: the lookup of the `galley_mask` texture
/// (red: dark markings, green: pale areas, blue: features) and the ramp and Shade colours around it.
/// Every field is a `var` so a species or a look of its own can override any rule.
public struct ModelLook {
    /// the fill ramp, light to heavy; never a space, so a body cell always holds a glyph
    public var fill: Ramp = Ramp(":=+x#%8")
    /// mask red above this is a stripe mark
    public var stripeThreshold: Float = 0.5
    /// mask green above this is a pale area
    public var paleThreshold: Float = 0.5
    /// `Shade.rim` shows a silhouette edge below this light; a rim between parts always shows
    public var rimBelow: Float = 0.5

    /// mask blue at or above this is an eye
    public var eyeMin: Float = 0.9
    /// mask blue in this range is a nose
    public var noseRange: ClosedRange<Float> = 0.55...0.8
    /// mask blue in this range is a mouth or lip line
    public var mouthRange: ClosedRange<Float> = 0.25...0.45
    /// Whether `cell` itself turns mask blue into a feature dot. Off by default: a blue patch is one feature, so the
    /// caller finds each connected blue region once and draws a single mark at its centre (a `pen.dot` projected at
    /// the region's UV centroid for a model creature, or the region's centre cell for a pass frame) with this on, and
    /// leaves blue out of the per-cell lookup everywhere else, so the region's other cells render as normal fill.
    public var dotsFromMask: Bool = false

    /// the most a stripe mark's colour may be, per channel
    public var stripeCap: V3 = rgb(90, 50, 30)
    /// the stripe mark colour is the base colour times this, clamped to `stripeCap`
    public var stripeGain: Float = 0.28
    /// the glyph of a mark when the caller has no direction for it
    public var stripeFallback: UInt8 = ch("|")

    /// pale areas keep more of their light, as white fur does: `Shade.color(base, lum, floor: paleFloor, k: paleK)`
    public var paleFloor: Float = 0.62
    public var paleK: Float = 0.45

    public var eyeGlyph: UInt8 = ch("o")
    public var eyeColor: V3 = rgb(242, 196, 67)
    public var noseGlyph: UInt8 = ch("v")
    public var noseGain: Float = 0.6
    public var mouthGlyph: UInt8 = ch("=")
    public var mouthGain: Float = 0.35

    /// the rim colour is `Shade.color(base, lum, floor: rimFloor, k: rimK)`, darker than the fill
    public var rimFloor: Float = 0.3
    public var rimK: Float = 0.6

    public init() {}

    /// The character and colour of one cell. `lum` is its light, `base` its material colour (linear 0...1),
    /// `mask` the red, green and blue of the mask at the cell, `rim` the rim glyph `Shade.rim` gave it or nil, and
    /// `stroke` the glyph a mark runs in (0 falls back to `stripeFallback`). Order: dots, marks, rim, pale, fill.
    public func cell(lum: Float, base: V3, mask: V3, rim: UInt8?, stroke: UInt8 = 0) -> (glyph: UInt8, color: V3) {
        let l = lum.isFinite ? clamp01(lum) : 0
        let b = V3(clamp01(base.x), clamp01(base.y), clamp01(base.z))
        let m = V3(mask.x.isFinite ? mask.x : 0, mask.y.isFinite ? mask.y : 0, mask.z.isFinite ? mask.z : 0)

        // 1. dots: eyes, noses, mouths, only for a caller that asks for mask-driven dots
        if dotsFromMask {
            if m.z >= eyeMin { return (eyeGlyph, eyeColor) }
            if noseRange.contains(m.z) { return (noseGlyph, clamped(b * noseGain)) }
            if mouthRange.contains(m.z) { return (mouthGlyph, clamped(b * mouthGain)) }
        }

        // 2. markings: stripes, dark with hard contrast
        if m.x > stripeThreshold {
            let g = stroke != 0 ? stroke : stripeFallback
            let c = clamped(b * stripeGain)
            let cap = stripeCap
            return (g, V3(min(c.x, cap.x), min(c.y, cap.y), min(c.z, cap.z)))
        }

        // 3. rims: the outline where the form turns away from the light or meets another part
        if let r = rim {
            return (r, clamped(Shade.color(b, lum: l, floor: rimFloor, k: rimK)))
        }

        // 4. pale areas
        if m.y > paleThreshold {
            return (fill.glyph(l), clamped(Shade.color(b, lum: l, floor: paleFloor, k: paleK)))
        }

        // 5. the fill
        return (fill.glyph(l), clamped(Shade.color(b, lum: l)))
    }

    @inline(__always) private func clamped(_ c: V3) -> V3 {
        V3(clamp01(c.x), clamp01(c.y), clamp01(c.z))
    }
}
