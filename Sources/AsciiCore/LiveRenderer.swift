import Foundation
import Metal
import MetalKit
import CoreGraphics
import AppKit

public struct LiveSettings: Codable, Equatable {
    public var sceneID: String
    public var rampName: String
    public var cellPoints: Double
    public var glow: Double
    public var speed: Double
    public var showCaption: Bool

    public init(
        sceneID: String = "reef",
        rampName: String = "Engraving",
        cellPoints: Double = 12,
        glow: Double = 1.0,
        speed: Double = 1.0,
        showCaption: Bool = false
    ) {
        self.sceneID = sceneID
        self.rampName = rampName
        self.cellPoints = cellPoints
        self.glow = glow
        self.speed = speed
        self.showCaption = showCaption
    }

    public static func load() -> LiveSettings {
        guard
            let url = SettingsStore.url,
            let data = try? Data(contentsOf: url),
            let s = try? JSONDecoder().decode(LiveSettings.self, from: data)
        else { return LiveSettings() }
        return s
    }

    public func save() {
        guard let url = SettingsStore.url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

public enum SettingsStore {
    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Galley", isDirectory: true)
    }

    public static var url: URL? {
        directory.appendingPathComponent("settings.json")
    }
}

public struct LiveUniforms {
    public var bgTop: SIMD4<Float>
    public var bgBottom: SIMD4<Float>
    public var bgLight: SIMD4<Float>
    public var glowInk: SIMD4<Float>
    public var light: SIMD4<Float>
    public var grid: SIMD4<Float>
    public var target: SIMD4<Float>
}

public final class LiveRenderer {
    public let device: MTLDevice
    private let queue: MTLCommandQueue
    private var pipeline: MTLRenderPipelineState?

    public private(set) var atlas: GlyphAtlas
    public private(set) var ramp: GlyphRamp

    private var atlasTexture: MTLTexture?
    private var cellTexture: MTLTexture?
    private var glowTexture: MTLTexture?

    private var cols = 0
    private var rows = 0
    private var offsetX = 0
    private var offsetY = 0
    private var cellW = 1
    private var cellH = 1

    private var glowPixels = [Float]()

    public init?(device: MTLDevice, ramp: GlyphRamp, cellPoints: Double, scale: CGFloat) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.ramp = ramp
        self.atlas = GlyphAtlas(ramp: ramp, pointSize: cellPoints, scale: scale)
        self.cellW = atlas.cellW
        self.cellH = atlas.cellH
        buildPipeline()
        buildAtlasTexture()
    }

    public func rebuildAtlas(ramp: GlyphRamp, cellPoints: Double, scale: CGFloat) {
        self.ramp = ramp
        self.atlas = GlyphAtlas(ramp: ramp, pointSize: cellPoints, scale: scale)
        self.cellW = atlas.cellW
        self.cellH = atlas.cellH
        buildAtlasTexture()
        cols = 0
        rows = 0
    }

    private func buildAtlasTexture() {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: atlas.width,
            height: atlas.height,
            mipmapped: false
        )
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        atlas.mask.withUnsafeBytes { raw in
            tex.replace(
                region: MTLRegionMake2D(0, 0, atlas.width, atlas.height),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: atlas.width
            )
        }
        atlasTexture = tex
    }

    private func buildPipeline() {
        let source = Self.shaderSource
        guard
            let library = try? device.makeLibrary(source: source, options: nil),
            let vertex = library.makeFunction(name: "galley_vertex"),
            let fragment = library.makeFunction(name: "galley_fragment")
        else { return }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = fragment
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try? device.makeRenderPipelineState(descriptor: desc)
    }

    private func ensureTextures(width: Int, height: Int) {
        let c = max(1, width / cellW)
        let r = max(1, height / cellH)
        if c == cols && r == rows && cellTexture != nil { return }
        cols = c
        rows = r
        offsetX = (width - c * cellW) / 2
        offsetY = (height - r * cellH) / 2

        let cellDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: c, height: r, mipmapped: false
        )
        cellDesc.usage = [.shaderRead]
        cellTexture = device.makeTexture(descriptor: cellDesc)

        let glowDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float, width: c, height: r, mipmapped: false
        )
        glowDesc.usage = [.shaderRead]
        glowTexture = device.makeTexture(descriptor: glowDesc)
        glowPixels = [Float](repeating: 0, count: c * r * 4)
    }

    private func prepare(
        plate: Plate,
        time: Double,
        glowScale: Double,
        width: Int,
        height: Int
    ) -> (MTLTexture, MTLTexture, LiveUniforms)? {
        guard width > 0, height > 0, let atlasTexture else { return nil }
        ensureTextures(width: width, height: height)
        guard let cellTexture, let glowTexture else { return nil }

        var canvas = GlyphCanvas(
            cols: cols,
            rows: rows,
            cellAspect: Double(cellW) / Double(cellH),
            ramp: ramp.characters
        )
        plate.draw(time: time, canvas: &canvas)

        var cellBytes = [UInt8](repeating: 0, count: cols * rows * 4)
        for i in 0..<(cols * rows) {
            let cell = canvas.cells[i]
            if cell.glyph == 0 { continue }
            let o = i * 4
            cellBytes[o] = UInt8(max(0, min(255, cell.ink.r * 255)))
            cellBytes[o + 1] = UInt8(max(0, min(255, cell.ink.g * 255)))
            cellBytes[o + 2] = UInt8(max(0, min(255, cell.ink.b * 255)))
            cellBytes[o + 3] = cell.glyph
        }
        cellBytes.withUnsafeBytes { raw in
            cellTexture.replace(
                region: MTLRegionMake2D(0, 0, cols, rows),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: cols * 4
            )
        }

        let n = cols * rows
        if glowPixels.count != n * 4 {
            glowPixels = [Float](repeating: 0, count: n * 4)
        }
        for i in 0..<n {
            glowPixels[i * 4] = 0
            glowPixels[i * 4 + 1] = 0
            glowPixels[i * 4 + 2] = 0
            glowPixels[i * 4 + 3] = 1
        }
        for i in 0..<n {
            let cell = canvas.cells[i]
            if cell.glyph == 0 { continue }
            glowPixels[i * 4] = cell.ink.r * cell.density
            glowPixels[i * 4 + 1] = cell.ink.g * cell.density
            glowPixels[i * 4 + 2] = cell.ink.b * cell.density
        }
        blurRGB(&glowPixels, cols, rows, radius: 3, passes: 2)
        glowPixels.withUnsafeBytes { raw in
            glowTexture.replace(
                region: MTLRegionMake2D(0, 0, cols, rows),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: cols * 16
            )
        }

        let bg = plate.background
        let uniforms = LiveUniforms(
            bgTop: SIMD4(bg.top.r, bg.top.g, bg.top.b, bg.vignette),
            bgBottom: SIMD4(bg.bottom.r, bg.bottom.g, bg.bottom.b, 0),
            bgLight: SIMD4(bg.light.r, bg.light.g, bg.light.b, plate.glowStrength * Float(glowScale)),
            glowInk: SIMD4(bg.glowInk.r, bg.glowInk.g, bg.glowInk.b, 0),
            light: SIMD4(bg.lightCenter.x, bg.lightCenter.y, bg.lightRadius, 0),
            grid: SIMD4(Float(cellW), Float(cellH), Float(cols), Float(rows)),
            target: SIMD4(Float(width), Float(height), Float(offsetX), Float(offsetY))
        )
        return (cellTexture, glowTexture, uniforms)
    }

    public func draw(in view: MTKView, plate: Plate, time: Double, glowScale: Double) {
        guard
            let pipeline,
            let drawable = view.currentDrawable,
            let pass = view.currentRenderPassDescriptor,
            let atlasTexture,
            let prepared = prepare(
                plate: plate,
                time: time,
                glowScale: glowScale,
                width: Int(view.drawableSize.width),
                height: Int(view.drawableSize.height)
            )
        else { return }

        var uniforms = prepared.2
        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LiveUniforms>.stride, index: 0)
        encoder.setFragmentTexture(prepared.0, index: 0)
        encoder.setFragmentTexture(atlasTexture, index: 1)
        encoder.setFragmentTexture(prepared.1, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// Render one frame offscreen, exactly as the live view does. Used for
    /// verification and for still exports.
    public func snapshot(
        plate: Plate,
        time: Double,
        glowScale: Double,
        width: Int,
        height: Int
    ) -> CGImage? {
        guard
            let pipeline,
            let atlasTexture,
            let prepared = prepare(plate: plate, time: time, glowScale: glowScale, width: width, height: height)
        else { return nil }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .managed
        guard let target = device.makeTexture(descriptor: desc) else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        var uniforms = prepared.2
        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LiveUniforms>.stride, index: 0)
        encoder.setFragmentTexture(prepared.0, index: 0)
        encoder.setFragmentTexture(atlasTexture, index: 1)
        encoder.setFragmentTexture(prepared.1, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()

        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        bytes.withUnsafeMutableBytes { raw in
            target.getBytes(
                raw.baseAddress!,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }

        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)
            .union(.byteOrder32Little)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: info,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 bgTop;
        float4 bgBottom;
        float4 bgLight;
        float4 glowInk;
        float4 light;
        float4 grid;
        float4 target;
    };

    struct VOut { float4 pos [[position]]; };

    vertex VOut galley_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        VOut o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    fragment float4 galley_fragment(VOut in [[stage_in]],
                                    constant Uniforms &u [[buffer(0)]],
                                    texture2d<float> cells [[texture(0)]],
                                    texture2d<float> atlas [[texture(1)]],
                                    texture2d<float> glow [[texture(2)]]) {
        constexpr sampler lin(filter::linear, address::clamp_to_edge);
        float2 frag = in.pos.xy;
        float2 uv = frag / u.target.xy;

        float t = smoothstep(0.0, 0.9, uv.y);
        float3 col = mix(u.bgTop.rgb, u.bgBottom.rgb, t);

        float2 d = uv - u.light.xy;
        float gl = exp(-dot(d, d) / (0.5 * u.light.z * u.light.z));
        col += u.bgLight.rgb * gl;

        float2 vv = (uv - 0.5) * 2.0;
        float vig = max(0.0, 1.0 - u.bgTop.w * (vv.x * vv.x * 0.55 + vv.y * vv.y * 0.8));
        col *= vig;

        float2 cf = (frag - u.target.zw) / u.grid.xy;
        float3 halo = glow.sample(lin, cf / u.grid.zw).rgb;
        col += halo * 0.25 * u.bgLight.w;

        int2 ci = int2(floor(cf));
        if (ci.x >= 0 && ci.y >= 0 && ci.x < int(u.grid.z) && ci.y < int(u.grid.w)) {
            float4 c = cells.read(uint2(ci));
            int gi = int(c.a * 255.0 + 0.5);
            if (gi > 0) {
                int2 local = int2(floor(frag - u.target.zw)) - ci * int2(int(u.grid.x), int(u.grid.y));
                if (local.x >= 0 && local.x < int(u.grid.x) && local.y >= 0 && local.y < int(u.grid.y)) {
                    float a = atlas.read(uint2((gi - 1) * int(u.grid.x) + local.x, local.y)).r;
                    col = mix(col, c.rgb, a);
                }
            }
        }
        return float4(col, 1.0);
    }
    """
}

func blurRGB(_ data: inout [Float], _ w: Int, _ h: Int, radius: Int, passes: Int) {
    guard radius > 0, w > 1, h > 1 else { return }
    var tmp = [Float](repeating: 0, count: data.count)
    let inv = 1 / Float(radius * 2 + 1)
    for _ in 0..<passes {
        for y in 0..<h {
            let row = y * w
            for ch in 0..<3 {
                var acc: Float = 0
                for x in -radius...radius {
                    acc += data[(row + max(0, min(w - 1, x))) * 4 + ch]
                }
                for x in 0..<w {
                    tmp[(row + x) * 4 + ch] = acc * inv
                    let addX = min(w - 1, x + radius + 1)
                    let subX = max(0, x - radius)
                    acc += data[(row + addX) * 4 + ch] - data[(row + subX) * 4 + ch]
                }
            }
        }
        for x in 0..<w {
            for ch in 0..<3 {
                var acc: Float = 0
                for y in -radius...radius {
                    acc += tmp[(max(0, min(h - 1, y)) * w + x) * 4 + ch]
                }
                for y in 0..<h {
                    data[(y * w + x) * 4 + ch] = acc * inv
                    let addY = min(h - 1, y + radius + 1)
                    let subY = max(0, y - radius)
                    acc += tmp[(addY * w + x) * 4 + ch] - tmp[(subY * w + x) * 4 + ch]
                }
            }
        }
    }
}
