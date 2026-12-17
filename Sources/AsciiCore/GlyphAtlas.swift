import Foundation
import AppKit
import CoreText
import CoreGraphics

public struct GlyphRamp {
    public let name: String
    public let characters: [Character]

    public init(name: String, string: String) {
        self.name = name
        self.characters = Array(string)
    }

    /// Dense punctuation, ordered light to heavy. The default engraving look.
    public static let engraving = GlyphRamp(
        name: "Engraving",
        string: " .'`^\",:;Il!i><~+_-?][}{1)(|\\/tfjrxnuvczXYUJCLQ0OZmwqpdbkhao*#MW&8%B@$"
    )

    public static let raster = GlyphRamp(name: "Raster", string: " .:-=+*#%@")
    public static let blocks = GlyphRamp(name: "Blocks", string: " \u{2591}\u{2592}\u{2593}\u{2588}")

    /// The 95 printable ASCII characters, space (32) to `~` (126) in code order. The V2 wild
    /// engine's ramp: glyph index (1-based) = code − 31.
    public static let ascii = GlyphRamp(
        name: "ASCII",
        string: String((32...126).map { Character(UnicodeScalar(UInt8($0))) })
    )

    public static let all: [GlyphRamp] = [.engraving, .raster, .blocks, .ascii]

    public static func named(_ name: String) -> GlyphRamp? {
        all.first { $0.name.lowercased() == name.lowercased() }
    }
}

/// A horizontal strip of glyph masks, one cell per character, rendered once at
/// startup. The live renderer samples this from the GPU; the still renderer
/// samples it on the CPU.
public final class GlyphAtlas {
    public let cellW: Int
    public let cellH: Int
    public let width: Int
    public let height: Int
    public let glyphs: [Character]
    /// Grayscale mask, row-major with y = 0 at the top.
    public let mask: [UInt8]
    public let fontName: String

    public init(ramp: GlyphRamp = .engraving, pointSize: CGFloat = 13, scale: CGFloat = 2) {
        var font = NSFont.monospacedSystemFont(ofSize: pointSize * scale, weight: .regular)
        var name = "SF Mono"
        if let preferred = NSFont(name: "SFMono-Regular", size: pointSize * scale) {
            font = preferred
            name = "SF Mono"
        }
        let ctFont = font as CTFont

        // At 6 pt and below the ascii ramp's regular strokes break up into faint dots. Draw its
        // glyphs in SF Mono Bold, on the exact regular metrics, layout and baseline.
        let drawBold = pointSize <= 6 && ramp.characters == GlyphRamp.ascii.characters
        var drawFont = font
        if drawBold {
            drawFont = NSFont.monospacedSystemFont(ofSize: pointSize * scale, weight: .bold)
            if let preferred = NSFont(name: "SFMono-Bold", size: pointSize * scale) {
                drawFont = preferred
            }
            name = "SF Mono Bold"
        }
        let drawCTFont = drawFont as CTFont

        let ascent = CTFontGetAscent(ctFont)
        let descent = CTFontGetDescent(ctFont)
        let leading = CTFontGetLeading(ctFont)

        var advance = CGSize.zero
        var m: [CGGlyph] = [CGGlyph(0)]
        var chars: [UniChar] = Array("M".utf16)
        CTFontGetGlyphsForCharacters(ctFont, &chars, &m, 1)
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &m, &advance, 1)

        self.cellW = max(2, Int(ceil(advance.width)) + 1)
        self.cellH = max(2, Int(ceil(ascent + descent + leading)))
        self.glyphs = ramp.characters
        self.fontName = name

        let count = ramp.characters.count
        self.width = cellW * count
        self.height = cellH

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            fatalError("could not create glyph atlas context")
        }

        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(false)
        ctx.setAllowsFontSubpixelQuantization(false)

        for (i, ch) in ramp.characters.enumerated() {
            var unit = Array(String(ch).utf16)
            var glyph = [CGGlyph](repeating: 0, count: unit.count)
            guard CTFontGetGlyphsForCharacters(drawCTFont, &unit, &glyph, unit.count) else { continue }
            var pos = CGPoint(x: CGFloat(i * cellW), y: CGFloat(descent))
            if drawBold {
                // Keep bold ink inside its own cell.
                ctx.saveGState()
                ctx.clip(to: CGRect(x: CGFloat(i * cellW), y: 0, width: CGFloat(cellW), height: CGFloat(cellH)))
                CTFontDrawGlyphs(drawCTFont, &glyph, &pos, 1, ctx)
                ctx.restoreGState()
            } else {
                CTFontDrawGlyphs(drawCTFont, &glyph, &pos, 1, ctx)
            }
        }

        guard let data = ctx.data else {
            fatalError("glyph atlas has no backing data")
        }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height)

        // Only the CG drawing coordinates are bottom-left; the backing store is
        // already row-major with row 0 at the top of the image, which is the
        // order both renderers read. Reversing the rows here would store the
        // mask bottom-up and turn every glyph upside down.
        let coverage = UnsafeBufferPointer(start: bytes, count: width * height)
        // At 4 pt on Retina a stem often straddles two pixels and neither gets
        // much ink. Strengthen partial coverage without growing the outlines
        // or filling the gaps. Apply once, to the shared CPU and Metal atlas.
        if drawBold && scale >= 2 && pointSize < 6 {
            let weight = min(1, Float((6 - pointSize) / 2))
            self.mask = coverage.map { a in
                let x = Float(a) / 255
                return UInt8(min(255, (255 * x * (1 + weight * (1 - x))).rounded()))
            }
        } else {
            self.mask = Array(coverage)
        }
    }

    /// Mask value for a glyph index (1-based) at a cell-local pixel.
    @inline(__always)
    public func maskValue(glyphIndex: Int, x: Int, y: Int) -> UInt8 {
        guard glyphIndex > 0, glyphIndex <= glyphs.count else { return 0 }
        guard x >= 0, x < cellW, y >= 0, y < cellH else { return 0 }
        return mask[y * width + (glyphIndex - 1) * cellW + x]
    }
}
