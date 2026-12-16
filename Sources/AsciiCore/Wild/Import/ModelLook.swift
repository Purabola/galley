// Galley V2 import types: the shared look rules for imported models (glTF animals and places) and for pre-rendered
// Blender pass frames. ModelCreature and PassFrame both resolve their cells through `ModelLook.cell`.
import Foundation
#if canImport(simd)
import simd
#endif

/// The three colours a species draws its hide with: the fill over most of the body, the pale areas the mask's green
/// marks (belly, cheeks, muzzle) and the dark stripe marks its red marks. A palette replaces the raw per-cell texture
/// colour, which fur streaks make muddy and dark, with a clean hue the averaged texture only tints.
public struct ModelLookPalette {
    /// the body colour over most of the animal
    public var fill: V3
    /// the colour of pale areas: the belly, cheeks, muzzle
    public var pale: V3
    /// the colour of the stripe marks
    public var stripe: V3

    public init(fill: V3, pale: V3, stripe: V3) {
        self.fill = fill
        self.pale = pale
        self.stripe = stripe
    }
}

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

    /// The species' own palette. Nil keeps the texture-driven look: the cell's `base` colour is shaded as it is, which
    /// is what `ModelPlace` and pass frames use. Set, the palette's `fill`, `pale` and `stripe` are the colours and
    /// `textureMix` blends the averaged texture into them for gentle variation only.
    public var palette: ModelLookPalette? = nil
    /// How much of the averaged texture colour goes into a palette cell's fill or pale base: 0 is pure palette, 1 is
    /// the texture alone. Kept in 0...1; the default 0.2 is a tint.
    public var textureMix: Float = 0.2

    /// The most a stripe mark's colour may be, per channel (texture-driven look only)
    public var stripeCap: V3 = rgb(90, 50, 30)
    /// the stripe mark colour is the base colour times this, clamped to `stripeCap` (texture-driven look only)
    public var stripeGain: Float = 0.28
    /// the glyph of a mark when the caller has no direction for it
    public var stripeFallback: UInt8 = ch("|")
    /// Draw a mark as solid fill, not as a stroke. A stroke (`|`, `/`, `-`) is one thin line in its cell, so a band
    /// of strokes reads as a crack in the coat; a fill glyph from the heavy end of `fill` reads as a painted band.
    /// Off by default (strokes), on for coats with broad marks such as the tiger's stripes.
    public var stripeAsFill: Bool = false
    /// with `stripeAsFill`, the mark's glyph is `fill.glyph(stripeFillFloor + (1 - stripeFillFloor) * lum)`
    public var stripeFillFloor: Float = 0.6
    /// with `stripeAsFill`, the palette's stripe colour is multiplied by this: a filled band needs a darker colour
    /// than a thin stroke to stand apart from the fill, since both are dense glyphs
    public var stripeFillGain: Float = 0.55

    /// pale areas keep more of their light, as white fur does: `Shade.color(base, lum, floor: paleFloor, k: paleK)`
    /// (texture-driven look only)
    public var paleFloor: Float = 0.62
    public var paleK: Float = 0.45

    public var eyeGlyph: UInt8 = ch("o")
    public var eyeColor: V3 = rgb(242, 196, 67)
    /// Draw each eye as a multi-cell feature, not one dot. On, every cell whose mask blue is at or above `eyeMin`
    /// draws as iris (`irisGlyph`, `irisColor` shaded a little by light), and the region's centre dot keeps
    /// `eyeGlyph` and `eyeColor`, which become the pupil. The dark rim round the eye comes from the mask's red. Off by
    /// default (the single dot), on for the tiger, whose eyes are big enough at 6 pt to show iris and pupil.
    public var eyeCells: Bool = false
    public var irisGlyph: UInt8 = ch("@")
    public var irisColor: V3 = rgb(242, 196, 67)
    /// with `eyeCells`, the iris colour is `irisColor * (irisShade + (1 - irisShade) * lum)`
    public var irisShade: Float = 0.75
    public var noseGlyph: UInt8 = ch("v")
    public var noseGain: Float = 0.6
    public var mouthGlyph: UInt8 = ch("=")
    public var mouthGain: Float = 0.35

    /// the rim colour is `Shade.color(base, lum, floor: rimFloor, k: rimK)`, darker than the fill
    /// (texture-driven look only)
    public var rimFloor: Float = 0.3
    public var rimK: Float = 0.6

    /// A part outline between parts of the same animal shows only where the part in front stands in front of the one
    /// beside it by more than this share of the animal's size, so that seams where parts meet (a leg joining the body,
    /// the head joining the neck) draw no outline and a near leg over the body does.
    public var partGap: Float = 0.04

    /// The weights of `Shade.lum` for a model creature's light: ambient, sun and the facing term that makes the side
    /// turned to the eye brightest. The shaded tiger uses ambient 0.32, sun 0.45, facing 0.4.
    public var lumAmbient: Float = 0.3
    public var lumSun: Float = 0.5
    public var lumFacing: Float = 0.3

    public init() {}

    /// The character and colour of one cell. `lum` is its light, `base` its material colour (linear 0...1, the
    /// averaged texture colour when the caller has a palette), `mask` the red, green and blue of the mask at the
    /// cell, `rim` the rim glyph `Shade.rim` gave it or nil, and `stroke` the glyph a mark runs in (0 falls back to
    /// `stripeFallback`). Order: dots (or the iris with `eyeCells`), marks, rim, pale, fill.
    public func cell(lum: Float, base: V3, mask: V3, rim: UInt8?, stroke: UInt8 = 0) -> (glyph: UInt8, color: V3) {
        let l = lum.isFinite ? clamp01(lum) : 0
        let b = clamped(V3(base.x.isFinite ? base.x : 0, base.y.isFinite ? base.y : 0, base.z.isFinite ? base.z : 0))
        let m = V3(mask.x.isFinite ? mask.x : 0, mask.y.isFinite ? mask.y : 0, mask.z.isFinite ? mask.z : 0)

        // 1. dots: eyes, noses, mouths, only for a caller that asks for mask-driven dots
        if dotsFromMask {
            if m.z >= eyeMin { return (eyeGlyph, eyeColor) }
            if noseRange.contains(m.z) { return (noseGlyph, clamped(b * noseGain)) }
            if mouthRange.contains(m.z) { return (mouthGlyph, clamped(b * mouthGain)) }
        } else if eyeCells && m.z >= eyeMin {
            // 1b. the iris of a multi-cell eye (the pupil is the region's centre dot)
            let k = irisShade.isFinite ? clamp01(irisShade) : 0.75
            return (irisGlyph, clamped(irisColor * (k + (1 - k) * l)))
        }

        // the base colour of the area this cell is in: the palette's fill or pale, tinted by the averaged texture
        let paleArea = m.y > paleThreshold
        let areaBase: V3
        if let p = palette {
            let mix = textureMix.isFinite ? clamp01(textureMix) : 0
            areaBase = lerp(paleArea ? p.pale : p.fill, b, mix)
        } else {
            areaBase = b
        }

        // 2. markings: stripes, dark with hard contrast
        if m.x > stripeThreshold {
            let g: UInt8
            if stripeAsFill {
                let f = stripeFillFloor.isFinite ? clamp01(stripeFillFloor) : 0.6
                g = fill.glyph(f + (1 - f) * l)
            } else {
                g = stroke != 0 ? stroke : stripeFallback
            }
            if let p = palette {
                // the hand-coded tiger's stripe recipe: the stripe colour, darker in the shade, never flat black
                let gain: Float = stripeAsFill ? (stripeFillGain.isFinite ? max(0, stripeFillGain) : 1) : 1
                return (g, clamped(p.stripe * (gain * (0.7 + 0.6 * l))))
            }
            let c = clamped(b * stripeGain)
            let cap = stripeCap
            return (g, V3(min(c.x, cap.x), min(c.y, cap.y), min(c.z, cap.z)))
        }

        if let p = palette {
            // the hand-coded tiger's fur shading: white fur keeps more of its light in the shade, so pale areas read
            // as white, not grey
            let w = clamp01((areaBase.z - 0.3) / 0.5)
            // 3. rims: the outline where the form turns away from the light or a near part lies over another
            if let r = rim {
                return (r, clamped(Shade.color(areaBase, lum: l, floor: 0.3 + 0.15 * w, k: 0.6)))
            }
            // 4. pale areas, 5. the fill: one fur recipe for both, the pale base carries its own light
            _ = p
            return (fill.glyph(l), clamped(Shade.color(areaBase, lum: l, floor: 0.36 + 0.22 * w, k: 0.7 - 0.1 * w)))
        }

        // 3. rims: the outline where the form turns away from the light or meets another part
        if let r = rim {
            return (r, clamped(Shade.color(b, lum: l, floor: rimFloor, k: rimK)))
        }

        // 4. pale areas
        if paleArea {
            return (fill.glyph(l), clamped(Shade.color(b, lum: l, floor: paleFloor, k: paleK)))
        }

        // 5. the fill
        return (fill.glyph(l), clamped(Shade.color(b, lum: l)))
    }

    @inline(__always) private func clamped(_ c: V3) -> V3 {
        V3(clamp01(c.x), clamp01(c.y), clamp01(c.z))
    }
}
