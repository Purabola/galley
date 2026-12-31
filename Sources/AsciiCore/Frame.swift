import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@inline(__always)
public func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

public struct Backdrop {
    public var top: Ink
    public var bottom: Ink
    public var light: Ink
    /// Kept for source compatibility, unused: the glow halo takes each cell's
    /// own ink colour, the same as the GPU path.
    public var glowInk: Ink
    public var lightCenter: SIMD2<Float>
    public var lightRadius: Float
    public var vignette: Float

    public init(
        top: Ink,
        bottom: Ink,
        light: Ink = .clear,
        glowInk: Ink = .clear,
        lightCenter: SIMD2<Float> = SIMD2(0.5, 0.25),
        lightRadius: Float = 0.7,
        vignette: Float = 0.55
    ) {
        self.top = top
        self.bottom = bottom
        self.light = light
        self.glowInk = glowInk
        self.lightCenter = lightCenter
        self.lightRadius = lightRadius
        self.vignette = vignette
    }

    @inline(__always)
    public func color(u: Double, v: Double) -> Ink {
        let t = smoothstep(0.0, 0.9, v)
        var c = top.mix(bottom, Float(t))

        if light.r + light.g + light.b > 0 {
            let dx = Float(u) - lightCenter.x
            let dy = Float(v) - lightCenter.y
            let d2 = dx * dx + dy * dy
            let r2 = lightRadius * lightRadius
            let g = exp(Double(-d2 / (0.5 * r2)))
            c = Ink(
                r: c.r + light.r * Float(g),
                g: c.g + light.g * Float(g),
                b: c.b + light.b * Float(g)
            )
        }

        let vx = Float(u - 0.5) * 2
        let vy = Float(v - 0.5) * 2
        let vig = max(0, 1 - vignette * (vx * vx * 0.55 + vy * vy * 0.8))
        return c.scaled(vig)
    }
}

public protocol Plate {
    static var id: String { get }
    static var title: String { get }
    static var subtitle: String { get }
    init(seed: UInt64)
    var background: Backdrop { get }
    var glowStrength: Float { get }
    /// The glyph ramp this plate draws its characters from. V2 scenes use `.ascii`.
    var glyphRamp: GlyphRamp { get }
    /// Applies per-scene options changed while the scene runs.
    func apply(options: SceneOptions)
    func draw(time: Double, canvas: inout GlyphCanvas)
}

public extension Plate {
    /// V1 plates draw from the engraving ramp.
    var glyphRamp: GlyphRamp { .engraving }
    /// V1 plates have no options to apply.
    func apply(options: SceneOptions) {}
}

public struct PlateInfo: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    /// whether the plate is offered in menus
    public let listed: Bool
    public let make: (UInt64) -> Plate

    public init(id: String, title: String, subtitle: String, listed: Bool = true, make: @escaping (UInt64) -> Plate) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.listed = listed
        self.make = make
    }
}

public enum PlateCatalog {
    /// The V1 plates first, then the listed V2 places.
    public static let all: [PlateInfo] = {
        var list: [PlateInfo] = [
            PlateInfo(id: ReefScene.id, title: ReefScene.title, subtitle: ReefScene.subtitle) { ReefScene(seed: $0) },
            PlateInfo(id: UnderstoryScene.id, title: UnderstoryScene.title, subtitle: UnderstoryScene.subtitle) { UnderstoryScene(seed: $0) },
            PlateInfo(id: RooftopScene.id, title: RooftopScene.title, subtitle: RooftopScene.subtitle) { RooftopScene(seed: $0) },
            PlateInfo(id: BlackHoleScene.id, title: BlackHoleScene.title, subtitle: BlackHoleScene.subtitle) { BlackHoleScene(seed: $0) },
        ]
        for type in Places.all where type.place.listed {
            list.append(type.plateInfo())
        }
        return list
    }()

    public static let fallback: PlateInfo = all[0]

    public static func named(_ id: String) -> PlateInfo? {
        if let s = all.first(where: { $0.id.lowercased() == id.lowercased() }) { return s }
        if let s = all.first(where: { $0.title.lowercased() == id.lowercased() }) { return s }
        // unlisted places, such as the test place, are reachable by key or title too
        for type in Places.all where !type.place.listed {
            let p = type.place
            if p.key.lowercased() == id.lowercased() || p.title.lowercased() == id.lowercased() {
                return type.plateInfo()
            }
        }
        return nil
    }
}

public struct StillRenderer {
    public let atlas: GlyphAtlas
    public let ramp: GlyphRamp

    public init(atlas: GlyphAtlas, ramp: GlyphRamp) {
        self.atlas = atlas
        self.ramp = ramp
    }

    public struct Layout {
        public let cols: Int
        public let rows: Int
        public let offsetX: Int
        public let offsetY: Int
    }

    public func layout(width: Int, height: Int) -> Layout {
        let cols = max(1, width / atlas.cellW)
        let rows = max(1, height / atlas.cellH)
        return Layout(
            cols: cols,
            rows: rows,
            offsetX: (width - cols * atlas.cellW) / 2,
            offsetY: (height - rows * atlas.cellH) / 2
        )
    }

    /// Compose one frame into an RGBA8 buffer.
    public func compose(plate: Plate, width: Int, height: Int, time: Double) -> [UInt8] {
        let lay = layout(width: width, height: height)
        var canvas = GlyphCanvas(
            cols: lay.cols,
            rows: lay.rows,
            cellAspect: Double(atlas.cellW) / Double(atlas.cellH),
            ramp: ramp.characters
        )
        plate.draw(time: time, canvas: &canvas)

        // Glow: blur the ink-weighted cell density at grid resolution.
        let gw = lay.cols
        let gh = lay.rows
        var glowR = [Float](repeating: 0, count: gw * gh)
        var glowG = glowR
        var glowB = glowR
        for i in 0..<(gw * gh) {
            let cell = canvas.cells[i]
            if cell.glyph > 0 {
                glowR[i] = cell.ink.r * cell.density + cell.glow.r
                glowG[i] = cell.ink.g * cell.density + cell.glow.g
                glowB[i] = cell.ink.b * cell.density + cell.glow.b
            }
        }
        boxBlur(&glowR, gw, gh, radius: 3, passes: 2)
        boxBlur(&glowG, gw, gh, radius: 3, passes: 2)
        boxBlur(&glowB, gw, gh, radius: 3, passes: 2)

        var out = [UInt8](repeating: 0, count: width * height * 4)
        let cw = atlas.cellW
        let ch = atlas.cellH
        let glowStrength = plate.glowStrength
        let worldAspect = Double(gw) / Double(gh) * Double(cw) / Double(ch)

        for py in 0..<height {
            let row = py - lay.offsetY
            let cellY = row / ch
            let localY = row - cellY * ch
            let insideY = row >= 0 && cellY < gh
            // pixel centre, as the GPU fragment shader sees it
            let fy = Double(py) + 0.5
            for px in 0..<width {
                let col = px - lay.offsetX
                let cellX = col / cw
                let localX = col - cellX * cw
                let inside = insideY && col >= 0 && cellX < gw

                let fx = Double(px) + 0.5
                let u = fx / Double(width)
                let v = fy / Double(height)
                var color = plate.background.color(u: u, v: v)

                // Bilinear glow sample in cell space, pixel-aligned with the
                // GPU sampler: cell coords are (pixel - offset) / cell size.
                let gx = (fx - Double(lay.offsetX)) / Double(cw) - 0.5
                let gy = (fy - Double(lay.offsetY)) / Double(ch) - 0.5
                let gi = bilinear(glowR, glowG, glowB, gw, gh, gx, gy)
                let glowK = 0.25 * glowStrength
                color = Ink(
                    r: color.r + gi.0 * glowK,
                    g: color.g + gi.1 * glowK,
                    b: color.b + gi.2 * glowK
                )

                if inside {
                    let cell = canvas.cells[cellY * gw + cellX]
                    if cell.glyph > 0 {
                        let a = atlas.maskValue(glyphIndex: Int(cell.glyph), x: localX, y: localY)
                        if a > 0 {
                            let t = Float(a) / 255.0
                            // The GPU packs each cell's ink into RGBA8, so its
                            // channels are clamped to 0...1 before blending.
                            let ink = cell.ink
                            let clamped = Ink(
                                r: max(0, min(1, ink.r)),
                                g: max(0, min(1, ink.g)),
                                b: max(0, min(1, ink.b))
                            )
                            color = color.mix(clamped, t)
                        }
                    }
                }

                let o = (py * width + px) * 4
                out[o] = UInt8(max(0, min(255, color.r * 255)))
                out[o + 1] = UInt8(max(0, min(255, color.g * 255)))
                out[o + 2] = UInt8(max(0, min(255, color.b * 255)))
                out[o + 3] = 255
            }
        }
        _ = worldAspect
        return out
    }

    public func image(plate: Plate, width: Int, height: Int, time: Double) -> CGImage? {
        let pixels = compose(plate: plate, width: width, height: height, time: time)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: info,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    public func writePNG(plate: Plate, width: Int, height: Int, time: Double, to url: URL) throws {
        guard let image = image(plate: plate, width: width, height: height, time: time) else {
            throw NSError(domain: "Galley", code: 1)
        }
        try writePNGImage(image, to: url)
    }
}

public func writePNGImage(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "Galley", code: 2)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "Galley", code: 3)
    }
}

@inline(__always)
func bilinear(_ r: [Float], _ g: [Float], _ b: [Float], _ w: Int, _ h: Int, _ x: Double, _ y: Double) -> (Float, Float, Float) {
    let x0 = Int(floor(x))
    let y0 = Int(floor(y))
    let fx = Float(x - Double(x0))
    let fy = Float(y - Double(y0))
    @inline(__always) func sample(_ arr: [Float], _ xx: Int, _ yy: Int) -> Float {
        let cx = max(0, min(w - 1, xx))
        let cy = max(0, min(h - 1, yy))
        return arr[cy * w + cx]
    }
    let r00 = sample(r, x0, y0), r10 = sample(r, x0 + 1, y0)
    let r01 = sample(r, x0, y0 + 1), r11 = sample(r, x0 + 1, y0 + 1)
    let g00 = sample(g, x0, y0), g10 = sample(g, x0 + 1, y0)
    let g01 = sample(g, x0, y0 + 1), g11 = sample(g, x0 + 1, y0 + 1)
    let b00 = sample(b, x0, y0), b10 = sample(b, x0 + 1, y0)
    let b01 = sample(b, x0, y0 + 1), b11 = sample(b, x0 + 1, y0 + 1)
    let topR = r00 + (r10 - r00) * fx, botR = r01 + (r11 - r01) * fx
    let topG = g00 + (g10 - g00) * fx, botG = g01 + (g11 - g01) * fx
    let topB = b00 + (b10 - b00) * fx, botB = b01 + (b11 - b01) * fx
    return (topR + (botR - topR) * fy, topG + (botG - topG) * fy, topB + (botB - topB) * fy)
}

func boxBlur(_ data: inout [Float], _ w: Int, _ h: Int, radius: Int, passes: Int) {
    guard radius > 0, w > 1, h > 1 else { return }
    var tmp = [Float](repeating: 0, count: data.count)
    for _ in 0..<passes {
        // horizontal
        for y in 0..<h {
            let row = y * w
            var acc: Float = 0
            let inv = 1 / Float(radius * 2 + 1)
            for x in -radius...radius {
                acc += data[row + max(0, min(w - 1, x))]
            }
            for x in 0..<w {
                tmp[row + x] = acc * inv
                let addX = min(w - 1, x + radius + 1)
                let subX = max(0, x - radius)
                acc += data[row + addX] - data[row + subX]
            }
        }
        // vertical
        for x in 0..<w {
            var acc: Float = 0
            let inv = 1 / Float(radius * 2 + 1)
            for y in -radius...radius {
                acc += tmp[max(0, min(h - 1, y)) * w + x]
            }
            for y in 0..<h {
                data[y * w + x] = acc * inv
                let addY = min(h - 1, y + radius + 1)
                let subY = max(0, y - radius)
                acc += tmp[addY * w + x] - tmp[subY * w + x]
            }
        }
    }
}
