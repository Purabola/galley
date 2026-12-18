import Foundation
import Metal
import MetalKit
import CoreGraphics
import AppKit

public struct LiveSettings: Codable, Equatable {
    public var sceneID: String
    /// Kept in the settings file for compatibility, but ignored: every plate
    /// supplies its own `glyphRamp` (V1 plates use the engraving ramp).
    public var rampName: String
    public var cellPoints: Double
    public var glow: Double
    public var speed: Double
    public var showCaption: Bool
    /// Wallpaper frame rate. The agent drops to a lower rate on battery or in
    /// Low Power Mode; the screen saver ignores this.
    public var wallpaperFPS: Double
    /// V2 per-scene options, by scene id (for example "jungle").
    public var wild: [String: SceneOptions]

    public init(
        sceneID: String = "reef",
        rampName: String = "Engraving",
        cellPoints: Double = 6,
        glow: Double = 1.0,
        speed: Double = 1.0,
        showCaption: Bool = false,
        wallpaperFPS: Double = 60,
        wild: [String: SceneOptions] = [:]
    ) {
        self.sceneID = sceneID
        self.rampName = rampName
        self.cellPoints = cellPoints
        self.glow = glow
        self.speed = speed
        self.showCaption = showCaption
        self.wallpaperFPS = wallpaperFPS
        self.wild = wild
    }

    private enum CodingKeys: String, CodingKey {
        case sceneID, rampName, cellPoints, glow, speed, showCaption, wallpaperFPS, wild
    }

    /// Decodes leniently so a settings.json written before a key existed still
    /// loads, keeping the keys it does have.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LiveSettings()
        sceneID = try c.decodeIfPresent(String.self, forKey: .sceneID) ?? defaults.sceneID
        rampName = try c.decodeIfPresent(String.self, forKey: .rampName) ?? defaults.rampName
        cellPoints = try c.decodeIfPresent(Double.self, forKey: .cellPoints) ?? defaults.cellPoints
        glow = try c.decodeIfPresent(Double.self, forKey: .glow) ?? defaults.glow
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? defaults.speed
        showCaption = try c.decodeIfPresent(Bool.self, forKey: .showCaption) ?? defaults.showCaption
        wallpaperFPS = try c.decodeIfPresent(Double.self, forKey: .wallpaperFPS) ?? defaults.wallpaperFPS
        wild = (try? c.decodeIfPresent([String: SceneOptions].self, forKey: .wild)) ?? defaults.wild
    }

    /// Glyph cell heights the app offers. Smaller cells mean a denser grid
    /// and finer detail; the scenes are drawn for any grid size.
    public static let cellRange: ClosedRange<Double> = 4...20

    /// Posted by the app after it saves settings, so a running wallpaper
    /// agent picks the change up at once. (The saver re-reads the file itself.)
    public static let changedNotification = Notification.Name("com.purab.galley.settingsChanged")

    public static func load(fallback: LiveSettings = LiveSettings()) -> LiveSettings {
        guard
            let url = SettingsStore.url,
            let data = try? Data(contentsOf: url),
            var s = try? JSONDecoder().decode(LiveSettings.self, from: data)
        else { return fallback }
        s.cellPoints = min(max(s.cellPoints, cellRange.lowerBound), cellRange.upperBound)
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
    private var blurPipeline: MTLComputePipelineState?

    public private(set) var atlas: GlyphAtlas
    public private(set) var ramp: GlyphRamp

    private var atlasTexture: MTLTexture?
    private var cellTexture: MTLTexture?
    /// Unblurred ink density, written from the CPU each frame.
    private var glowSourceTexture: MTLTexture?
    /// Ping-pong pair for the separable blur. The last vertical pass lands in
    /// `glowPongTexture`, which is what the fragment shader samples.
    private var glowPingTexture: MTLTexture?
    private var glowPongTexture: MTLTexture?

    private var cols = 0
    private var rows = 0
    private var offsetX = 0
    private var offsetY = 0
    private var cellW = 1
    private var cellH = 1

    // Reused every frame so a steady-state frame allocates nothing.
    private var canvas = GlyphCanvas(cols: 1, rows: 1, cellAspect: 1, ramp: [])
    private var cellBytes = [UInt8]()
    private var glowSource = [Float16]()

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
        // One library for both the composite shader and the glow blur, so the
        // source is compiled once at startup.
        let source = Self.shaderSource + "\n" + Self.glowBlurSource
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

        if let blur = library.makeFunction(name: "glow_blur_horizontal") {
            blurPipeline = try? device.makeComputePipelineState(function: blur)
        }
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
            pixelFormat: .rgba16Float, width: c, height: r, mipmapped: false
        )
        glowDesc.usage = [.shaderRead, .shaderWrite]
        glowSourceTexture = device.makeTexture(descriptor: glowDesc)
        glowPingTexture = device.makeTexture(descriptor: glowDesc)
        glowPongTexture = device.makeTexture(descriptor: glowDesc)

        let n = c * r
        cellBytes = [UInt8](repeating: 0, count: n * 4)
        glowSource = [Float16](repeating: 0, count: n * 4)
        canvas = GlyphCanvas(
            cols: c,
            rows: r,
            cellAspect: Double(cellW) / Double(cellH),
            ramp: ramp.characters
        )
    }

    private func prepare(
        plate: Plate,
        time: Double,
        glowScale: Double,
        width: Int,
        height: Int
    ) -> (MTLTexture, MTLTexture, LiveUniforms)? {
        guard width > 0, height > 0, atlasTexture != nil else { return nil }
        ensureTextures(width: width, height: height)
        guard let cellTexture, let glowSourceTexture, let glowPongTexture else { return nil }

        clearCanvas()
        plate.draw(time: time, canvas: &canvas)

        let n = cols * rows
        cellBytes.withUnsafeMutableBufferPointer { out in
            canvas.cells.withUnsafeBufferPointer { cells in
                for i in 0..<n {
                    let cell = cells[i]
                    let o = i * 4
                    if cell.glyph == 0 {
                        out[o] = 0
                        out[o + 1] = 0
                        out[o + 2] = 0
                        out[o + 3] = 0
                    } else {
                        out[o] = UInt8(max(0, min(255, cell.ink.r * 255)))
                        out[o + 1] = UInt8(max(0, min(255, cell.ink.g * 255)))
                        out[o + 2] = UInt8(max(0, min(255, cell.ink.b * 255)))
                        out[o + 3] = cell.glyph
                    }
                }
            }
        }
        cellBytes.withUnsafeBytes { raw in
            cellTexture.replace(
                region: MTLRegionMake2D(0, 0, cols, rows),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: cols * 4
            )
        }

        glowSource.withUnsafeMutableBufferPointer { glow in
            canvas.cells.withUnsafeBufferPointer { cells in
                for i in 0..<n {
                    let cell = cells[i]
                    let o = i * 4
                    if cell.glyph == 0 {
                        glow[o] = 0
                        glow[o + 1] = 0
                        glow[o + 2] = 0
                    } else {
                        glow[o] = Float16(cell.ink.r * cell.density + cell.glow.r)
                        glow[o + 1] = Float16(cell.ink.g * cell.density + cell.glow.g)
                        glow[o + 2] = Float16(cell.ink.b * cell.density + cell.glow.b)
                    }
                    glow[o + 3] = 1
                }
            }
        }
        glowSource.withUnsafeBytes { raw in
            glowSourceTexture.replace(
                region: MTLRegionMake2D(0, 0, cols, rows),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: cols * 8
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
        return (cellTexture, glowPongTexture, uniforms)
    }

    /// Clears the reused canvas in place. Same state as a fresh GlyphCanvas,
    /// which matters because `put` keeps the larger of two densities.
    private func clearCanvas() {
        canvas.cells.withUnsafeMutableBufferPointer { buf in
            buf.update(repeating: Cell())
        }
    }

    /// Two box-blur passes of radius 3, horizontal then vertical, on the GPU.
    /// Same kernel and same clamp-to-edge handling as the old CPU loop, so the
    /// glow reads the same. The last pass lands in `glowPongTexture`.
    private func encodeGlowBlur(into buffer: MTLCommandBuffer) {
        guard
            let blurPipeline,
            let src = glowSourceTexture,
            let ping = glowPingTexture,
            let pong = glowPongTexture,
            cols > 0, rows > 0,
            let encoder = buffer.makeComputeCommandEncoder()
        else { return }

        encoder.setComputePipelineState(blurPipeline)
        let threads = MTLSize(width: 16, height: 16, depth: 1)
        let groups = MTLSize(
            width: (cols + 15) / 16,
            height: (rows + 15) / 16,
            depth: 1
        )

        func pass(from: MTLTexture, to: MTLTexture, horizontal: Bool) {
            encoder.setTexture(from, index: 0)
            encoder.setTexture(to, index: 1)
            var horizontalFlag = horizontal ? UInt32(1) : UInt32(0)
            encoder.setBytes(&horizontalFlag, length: MemoryLayout<UInt32>.stride, index: 0)
            encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: threads)
        }

        pass(from: src, to: ping, horizontal: true)
        pass(from: ping, to: pong, horizontal: false)
        pass(from: pong, to: ping, horizontal: true)
        pass(from: ping, to: pong, horizontal: false)
        encoder.endEncoding()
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
        guard let buffer = queue.makeCommandBuffer() else { return }
        encodeGlowBlur(into: buffer)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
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
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        encodeGlowBlur(into: buffer)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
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

    private static let glowBlurSource = """
    #include <metal_stdlib>
    using namespace metal;

    // One axis of a box blur, radius 3, clamp to edge. Same kernel the CPU
    // loop used: sum 7 taps, divide by 7.
    kernel void glow_blur_horizontal(texture2d<half, access::read> src [[texture(0)]],
                                     texture2d<half, access::write> dst [[texture(1)]],
                                     constant uint &horizontal [[buffer(0)]],
                                     uint2 gid [[thread_position_in_grid]]) {
        uint w = dst.get_width();
        uint h = dst.get_height();
        if (gid.x >= w || gid.y >= h) return;
        float3 acc = float3(0.0);
        for (int i = -3; i <= 3; ++i) {
            uint2 at;
            if (horizontal != 0) {
                at = uint2(uint(clamp(int(gid.x) + i, 0, int(w) - 1)), gid.y);
            } else {
                at = uint2(gid.x, uint(clamp(int(gid.y) + i, 0, int(h) - 1)));
            }
            acc += float3(src.read(at).rgb);
        }
        dst.write(half4(half3(acc / 7.0), 1.0h), gid);
    }
    """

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
