// Galley V2 pre-rendered pass frames: reads the split EXR passes from `tools/split_passes.py` into a CellBuffer and
// resolves its cells with the same `ModelLook` rules a live imported model uses. The contract is docs/ASSETS.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// Why a pass frame folder or header could not be read. Every case carries a message for the person reading the log.
public enum PassFrameError: Error, LocalizedError, CustomStringConvertible {
    /// the folder is missing, is not a folder, or a pass file could not be read
    case directory(String)
    /// the folder holds no frame headers
    case noFrames(String)
    /// the header is not JSON, lacks a field, or names a pass with the wrong shape
    case badHeader(String)
    /// a pass file is present but its byte count does not match the header's width, height and channels
    case sizeMismatch(String)

    public var message: String {
        switch self {
        case .directory(let m), .noFrames(let m), .badHeader(let m), .sizeMismatch(let m): return m
        }
    }

    public var errorDescription: String? { message }
    public var description: String { message }
}

/// Where a cell's light comes from: `Shade.lum` with the pass normal and a light estimated from the DiffDir pass (or
/// the engine's default sun), or the luminance of the DiffDir pass itself.
public enum PassLight: String {
    case shade
    case diffdir
}

/// One frame found in a passes folder: its header, frame number and size.
public struct PassFrameInfo {
    public let headerURL: URL
    public let directory: URL
    /// the header's file name without its extension, for example `0001`
    public let name: String
    /// the frame number, from the header's `frame` field or a numeric file name
    public let frameNumber: Int?
    public let width: Int
    public let height: Int

    struct Entry {
        let file: String
        let channels: Int
    }
    /// canonical pass name (`Depth`, `Normal`, `IndexOB`, `DiffCol`, `DiffDir`, `galley_mask`) to file and channels
    let entries: [String: Entry]
}

/// One frame's split passes, in row-major order with row 0 at the top of the picture. Colour passes are three
/// interleaved floats a pixel; `depth` and `index` are one float a pixel.
public struct PassFrame {
    public let info: PassFrameInfo
    public let width: Int
    public let height: Int
    public let depth: [Float]
    public let normal: [Float]
    public let index: [Float]
    public let diffCol: [Float]
    public let diffDir: [Float]
    /// the AOV `galley_mask`, three floats a pixel, when the frame has it
    public let mask: [Float]?

    /// The sky behind the cells, the same dark blue-black gradient the test place uses.
    public static let skyBackdrop = Backdrop(top: Ink(0x0C1424), bottom: Ink(0x05070E), vignette: 0.45)

    /// the required passes and how many channels each holds
    private static let required: [(name: String, channels: Int)] = [
        ("Depth", 1), ("Normal", 3), ("IndexOB", 1), ("DiffCol", 3), ("DiffDir", 3),
    ]
    private static let maskPass = (name: "galley_mask", channels: 3)

    // MARK: reading the folder

    /// Every frame header (`*.json`) in `directory`, sorted by frame number and then name. Throws when the folder is
    /// missing, holds no headers, or any header is malformed.
    public static func frames(in directory: URL) throws -> [PassFrameInfo] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir) else {
            throw PassFrameError.directory("passes directory not found: \(directory.path)")
        }
        guard isDir.boolValue else {
            throw PassFrameError.directory("passes path is not a directory: \(directory.path)")
        }
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])
        } catch {
            throw PassFrameError.directory("cannot list passes directory \(directory.path): \(error.localizedDescription)")
        }
        let headers = contents
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !headers.isEmpty else {
            throw PassFrameError.noFrames("no pass frame headers (*.json) in \(directory.path)")
        }
        var out: [PassFrameInfo] = []
        out.reserveCapacity(headers.count)
        for header in headers {
            out.append(try parseHeader(header, in: directory))
        }
        out.sort { a, b in
            let an = a.frameNumber ?? Int.max, bn = b.frameNumber ?? Int.max
            if an != bn { return an < bn }
            return a.name < b.name
        }
        return out
    }

    /// Reads the header of one frame, checking its fields and that the required passes are present.
    private static func parseHeader(_ header: URL, in directory: URL) throws -> PassFrameInfo {
        let stem = header.deletingPathExtension().lastPathComponent
        func bad(_ why: String) -> PassFrameError {
            PassFrameError.badHeader("bad pass header \(header.lastPathComponent): \(why)")
        }
        let data: Data
        do {
            data = try Data(contentsOf: header)
        } catch {
            throw bad("cannot read: \(error.localizedDescription)")
        }
        guard let any = try? JSONSerialization.jsonObject(with: data), let json = any as? [String: Any] else {
            throw bad("not a JSON object")
        }
        guard let wNum = json["width"] as? NSNumber, let hNum = json["height"] as? NSNumber else {
            throw bad("missing width or height")
        }
        let wd = wNum.doubleValue, hd = hNum.doubleValue
        guard wd.isFinite, hd.isFinite, wd == wd.rounded(.down), hd == hd.rounded(.down),
              wd >= 1, hd >= 1, wd <= 32768, hd <= 32768 else {
            throw bad("width and height must be whole numbers from 1 to 32768")
        }
        let width = Int(wd), height = Int(hd)
        guard let rawPasses = json["passes"] as? [String: Any] else {
            throw bad("missing passes")
        }
        var entries: [String: PassFrameInfo.Entry] = [:]
        for (rawName, rawValue) in rawPasses {
            guard let value = rawValue as? [String: Any],
                  let file = value["file"] as? String, !file.isEmpty,
                  let chNum = value["channels"] as? NSNumber else {
                throw bad("pass '\(rawName)' needs a file name and a channel count")
            }
            guard !file.hasPrefix("/"), !file.split(separator: "/").contains("..") else {
                throw bad("pass '\(rawName)' has an unsafe file name '\(file)'")
            }
            let channels = chNum.intValue
            guard chNum.doubleValue == Double(channels), channels >= 1, channels <= 4 else {
                throw bad("pass '\(rawName)' has an invalid channel count")
            }
            guard let canonical = canonicalPass(rawName) else { continue }
            guard entries[canonical] == nil else {
                throw bad("pass '\(canonical)' is given twice")
            }
            entries[canonical] = PassFrameInfo.Entry(file: file, channels: channels)
        }
        for need in required {
            guard let e = entries[need.name] else {
                throw bad("missing required pass '\(need.name)'")
            }
            guard e.channels == need.channels else {
                throw bad("pass '\(need.name)' has \(e.channels) channel(s), expected \(need.channels)")
            }
        }
        if let e = entries[maskPass.name], e.channels != maskPass.channels {
            throw bad("pass '\(maskPass.name)' has \(e.channels) channel(s), expected \(maskPass.channels)")
        }
        var number: Int? = nil
        if let fNum = json["frame"] as? NSNumber {
            let fd = fNum.doubleValue
            if fd.isFinite, fd == fd.rounded(.down), fd >= 0, fd <= Double(Int.max / 2) { number = Int(fd) }
        }
        if number == nil, !stem.isEmpty, stem.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(stem) {
            number = n
        }
        return PassFrameInfo(headerURL: header, directory: directory, name: stem, frameNumber: number,
                             width: width, height: height, entries: entries)
    }

    /// Maps a pass name as written in a header (its own or a Blender layer name) to the canonical one.
    private static func canonicalPass(_ raw: String) -> String? {
        let s = raw.lowercased().replacingOccurrences(of: " ", with: "_")
        if s == "depth" || s.hasSuffix(".depth") || s.contains("depth") { return "Depth" }
        if s.contains("galley_mask") { return "galley_mask" }
        if s.contains("normal") { return "Normal" }
        if s.contains("indexob") || s.contains("object_index") || s.contains("objectindex") { return "IndexOB" }
        if s.contains("diffcol") || s.contains("diffuse_color") || s.contains("diffusecolor") { return "DiffCol" }
        if s.contains("diffdir") || s.contains("diffuse_direct") || s.contains("diffusedirect") { return "DiffDir" }
        return nil
    }

    /// The frame `number` of a listing, or the first frame when `number` is nil.
    public static func select(frame number: Int?, in frames: [PassFrameInfo]) throws -> PassFrameInfo {
        guard !frames.isEmpty else {
            throw PassFrameError.noFrames("no pass frames")
        }
        guard let n = number else { return frames[0] }
        if let hit = frames.first(where: { $0.frameNumber == n }) { return hit }
        let have = frames.map { $0.frameNumber.map(String.init) ?? $0.name }.joined(separator: ", ")
        throw PassFrameError.noFrames("frame \(n) not found in passes (available: \(have))")
    }

    /// Loads the first frame (or frame `number`) of a passes folder.
    public static func load(in directory: URL, frame number: Int? = nil) throws -> PassFrame {
        let infos = try frames(in: directory)
        return try load(try select(frame: number, in: infos))
    }

    /// Reads all pass files of one frame, checking each file's byte count against the header.
    public static func load(_ info: PassFrameInfo) throws -> PassFrame {
        let pixels = info.width * info.height
        func read(_ name: String) throws -> [Float]? {
            guard let entry = info.entries[name] else { return nil }
            let url = info.directory.appendingPathComponent(entry.file)
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw PassFrameError.directory("cannot read pass file for \(name) of frame \(info.name): \(url.path)")
            }
            let expected = pixels * entry.channels * 4
            guard data.count == expected else {
                throw PassFrameError.sizeMismatch(
                    "size mismatch for \(name) of frame \(info.name): expected \(expected) bytes for "
                        + "\(info.width)x\(info.height)x\(entry.channels) float32, got \(data.count)")
            }
            let count = pixels * entry.channels
            var out = [Float](repeating: 0, count: count)
            out.withUnsafeMutableBufferPointer { dst in
                data.withUnsafeBytes { src in
                    guard let base = src.baseAddress, let to = dst.baseAddress else { return }
                    memcpy(to, base, expected)
                }
            }
            // the files are little-endian float32; on a big-endian host the bytes would need swapping
            if !PassFrame.hostIsLittleEndian {
                for i in 0..<count {
                    out[i] = Float(bitPattern: out[i].bitPattern.byteSwapped)
                }
            }
            return out
        }
        guard let depth = try read("Depth"), let normal = try read("Normal"), let index = try read("IndexOB"),
              let diffCol = try read("DiffCol"), let diffDir = try read("DiffDir") else {
            throw PassFrameError.badHeader("frame \(info.name) is missing a required pass")
        }
        let mask = try read(maskPass.name)
        return PassFrame(info: info, width: info.width, height: info.height, depth: depth, normal: normal,
                         index: index, diffCol: diffCol, diffDir: diffDir, mask: mask)
    }

    private static let hostIsLittleEndian: Bool = {
        var v: UInt16 = 1
        return withUnsafeBytes(of: &v) { $0[0] == 1 }
    }()

    // MARK: filling a cell buffer

    /// The object index (part number) of one IndexOB pixel: rounded, 0 for background or a value that is not a number.
    @inline(__always) private static func objectIndex(_ v: Float) -> Int {
        guard v.isFinite else { return 0 }
        let r = Int(v.rounded())
        return min(max(r, 0), Int(UInt16.max))
    }

    @inline(__always) private static func luminance(_ c: V3) -> Float {
        guard c.x.isFinite, c.y.isFinite, c.z.isFinite else { return 0 }
        return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
    }

    @inline(__always) private static func finite(_ v: Float) -> Float {
        v.isFinite ? v : 0
    }

    @inline(__always) private static func clamp01Safe(_ v: Float) -> Float {
        v.isFinite ? clamp01(v) : 0
    }

    /// Fills `buf` from this frame for its grid: each cell takes the majority object index of its pixels, the median
    /// depth, mean normal, mean albedo, mean DiffDir and mean mask of those pixels. Object cells are `Mat.creature`
    /// with the object index as their part id; background cells stay empty so the sky backdrop shows through.
    /// `light` chooses between `Shade.lum` and the DiffDir pass's own luminance. `look` resolves each cell's glyph
    /// and colour with the shared model look rules.
    public func fill(_ buf: CellBuffer, look: ModelLook = ModelLook(), light: PassLight = .shade) {
        let cols = buf.cols, rows = buf.rows
        let n = cols * rows
        guard cols > 0, rows > 0, n > 0, width > 0, height > 0 else { return }
        let pixels = width * height
        guard depth.count >= pixels, normal.count >= pixels * 3, index.count >= pixels,
              diffCol.count >= pixels * 3, diffDir.count >= pixels * 3,
              mask == nil || (mask?.count ?? 0) >= pixels * 3 else {
            // a short buffer is treated as no frame: leave everything empty rather than reading out of bounds
            for i in 0..<n { setEmpty(buf, i) }
            return
        }

        // pixel spans of each column and row: row 0 at the top
        let xSpans: [(Int, Int)] = (0..<cols).map { c in
            let a = min(c * width / cols, width)
            let b = min(max((c + 1) * width / cols, a + 1), width)
            return (a, min(b, width))
        }
        let ySpans: [(Int, Int)] = (0..<rows).map { r in
            let a = min(r * height / rows, height)
            let b = min(max((r + 1) * height / rows, a + 1), height)
            return (a, min(b, height))
        }

        var cellOid = [Int](repeating: 0, count: n)
        var cellDepth = [Float](repeating: .greatestFiniteMagnitude, count: n)
        var cellNormal = [V3](repeating: .zero, count: n)
        var cellAlbedo = [V3](repeating: .zero, count: n)
        var cellDir = [V3](repeating: .zero, count: n)
        var cellMask = [V3](repeating: .zero, count: n)

        var depths: [Float] = []
        var indices: [Int] = []

        for r in 0..<rows {
            let (y0, y1) = ySpans[r]
            for c in 0..<cols {
                let i = r * cols + c
                let (x0, x1) = xSpans[c]
                guard x0 < x1, y0 < y1 else {
                    setEmpty(buf, i)
                    continue
                }
                // majority object index (0 = background)
                indices.removeAll(keepingCapacity: true)
                for y in y0..<y1 {
                    let rowBase = y * width
                    for x in x0..<x1 {
                        indices.append(PassFrame.objectIndex(index[rowBase + x]))
                    }
                }
                guard !indices.isEmpty else {
                    setEmpty(buf, i)
                    continue
                }
                var best = 0, bestCount = -1
                // count in a small fixed array indexed by the values present: ties go to the smaller index (0 wins)
                let sorted = indices.sorted()
                var k = 0
                while k < sorted.count {
                    let v = sorted[k]
                    var e = k + 1
                    while e < sorted.count && sorted[e] == v { e += 1 }
                    let count = e - k
                    if count > bestCount {
                        bestCount = count
                        best = v
                    }
                    k = e
                }
                let keep = best
                guard keep > 0 else {
                    setEmpty(buf, i)
                    continue
                }

                // gather the pixels of the majority object
                depths.removeAll(keepingCapacity: true)
                var nSum = V3.zero
                var nCount = 0
                var albedo = V3.zero
                var dir = V3.zero
                var maskSum = V3.zero
                var count = 0
                for y in y0..<y1 {
                    let rowBase = y * width
                    for x in x0..<x1 {
                        let p = rowBase + x
                        guard PassFrame.objectIndex(index[p]) == keep else { continue }
                        let d = depth[p]
                        if d.isFinite { depths.append(d) }
                        let nx = normal[p * 3], ny = normal[p * 3 + 1], nz = normal[p * 3 + 2]
                        if nx.isFinite, ny.isFinite, nz.isFinite {
                            // Blender's world is Z up; the engine's V3 is Y up, as glTF exports it
                            let v = V3(nx, nz, -ny)
                            let l2 = simd_length_squared(v)
                            if l2 > 1e-10 {
                                nSum += v / l2.squareRoot()
                                nCount += 1
                            }
                        }
                        albedo += V3(PassFrame.finite(diffCol[p * 3]), PassFrame.finite(diffCol[p * 3 + 1]),
                                     PassFrame.finite(diffCol[p * 3 + 2]))
                        dir += V3(PassFrame.finite(diffDir[p * 3]), PassFrame.finite(diffDir[p * 3 + 1]),
                                  PassFrame.finite(diffDir[p * 3 + 2]))
                        if let m = mask {
                            maskSum += V3(PassFrame.finite(m[p * 3]), PassFrame.finite(m[p * 3 + 1]),
                                          PassFrame.finite(m[p * 3 + 2]))
                        }
                        count += 1
                    }
                }
                guard count > 0 else {
                    setEmpty(buf, i)
                    continue
                }
                let inv = 1 / Float(count)
                var medianDepth: Float = .greatestFiniteMagnitude
                if !depths.isEmpty {
                    depths.sort()
                    let mid = depths.count / 2
                    medianDepth = depths.count % 2 == 1 ? depths[mid] : (depths[mid - 1] + depths[mid]) * 0.5
                }
                let nrm = nCount > 0 ? norm(nSum, V3(0, 0, 1)) : V3(0, 0, 1)

                cellOid[i] = keep
                cellDepth[i] = medianDepth
                cellNormal[i] = nrm
                cellAlbedo[i] = albedo * inv
                cellDir[i] = dir * inv
                cellMask[i] = maskSum * inv

                buf.depth[i] = medianDepth
                buf.mat[i] = Mat.creature
                buf.oid[i] = UInt16(keep)
                buf.par[i] = cellMask[i]
                buf.lum[i] = 0
                buf.glyph[i] = 0
                buf.color[i] = .zero
            }
        }

        // the light and the eye that Shade.lum needs, taken from the frame itself
        var normalSum = V3.zero
        var objectCells = 0
        for i in 0..<n where cellOid[i] != 0 {
            normalSum += cellNormal[i]
            objectCells += 1
        }
        guard objectCells > 0 else { return }

        let camDir = norm(normalSum, V3(0, 0, 1))
        let defaultSun = lightDir
        var sunDir = defaultSun
        if light == .shade {
            var sum = V3.zero
            var weight: Float = 0
            for i in 0..<n where cellOid[i] != 0 {
                let d = PassFrame.luminance(cellDir[i])
                let a = max(PassFrame.luminance(cellAlbedo[i]), 0.15)
                let w = clampf(d / a, 0, 4)
                guard w.isFinite, w > 1e-4 else { continue }
                sum += cellNormal[i] * w
                weight += w
            }
            let len = simd_length(sum)
            if weight > 0, len.isFinite, len > 1e-4 * max(weight, 1e-6) {
                sunDir = norm(sum, defaultSun)
            }
        }
        var passCam = Camera()
        passCam.pos = camDir
        passCam.fwd = -camDir
        passCam.right = norm(simd_cross(passCam.fwd, V3(0, 1, 0)), V3(1, 0, 0))
        passCam.up = simd_cross(passCam.right, passCam.fwd)
        passCam.focal = 1
        passCam.aspect = 1
        passCam.cx = 0
        passCam.cy = 0
        passCam.hazeFrom = 1e9

        // Feature dots: one mark per connected blue region of a part, at the cell nearest the region's centre; every
        // other cell of the region renders as normal fill. `look` says which blue values are eyes, noses and mouths.
        var featureClass = [UInt8](repeating: 0, count: n)
        for i in 0..<n where cellOid[i] != 0 && buf.mat[i] == Mat.creature {
            let b = cellMask[i].z
            guard b.isFinite else { continue }
            if b >= look.eyeMin { featureClass[i] = 1 }
            else if look.noseRange.contains(b) { featureClass[i] = 2 }
            else if look.mouthRange.contains(b) { featureClass[i] = 3 }
        }
        var dotAt = [Bool](repeating: false, count: n)
        var seen = [Bool](repeating: false, count: n)
        var stack: [Int] = []
        var region: [Int] = []
        for start in 0..<n {
            let cls = featureClass[start]
            guard cls != 0, !seen[start] else { continue }
            let oid = buf.oid[start]
            region.removeAll(keepingCapacity: true)
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            seen[start] = true
            while let i = stack.popLast() {
                region.append(i)
                let c = i % cols, r = i / cols
                for (dc, dr) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let cc = c + dc, rr = r + dr
                    guard cc >= 0, rr >= 0, cc < cols, rr < rows else { continue }
                    let j = rr * cols + cc
                    guard !seen[j], featureClass[j] == cls, buf.oid[j] == oid, buf.mat[j] == Mat.creature else { continue }
                    seen[j] = true
                    stack.append(j)
                }
            }
            guard !region.isEmpty else { continue }
            var sx = 0.0, sy = 0.0
            for i in region { sx += Double(i % cols) + 0.5; sy += Double(i / cols) + 0.5 }
            let mx = sx / Double(region.count), my = sy / Double(region.count)
            var best = region[0]
            var bestD = Double.greatestFiniteMagnitude
            for i in region {
                let dx = Double(i % cols) + 0.5 - mx, dy = Double(i / cols) + 0.5 - my
                let d = dx * dx + dy * dy
                if d < bestD { bestD = d; best = i }
            }
            dotAt[best] = true
        }
        var plainLook = look
        plainLook.dotsFromMask = false
        var dotLook = look
        dotLook.dotsFromMask = true

        // resolve glyphs and colours with the shared model look
        let ids = Pen.Ids(0..<Int(UInt16.max))
        for r in 0..<rows {
            for c in 0..<cols {
                let i = r * cols + c
                guard cellOid[i] != 0, buf.mat[i] == Mat.creature else { continue }
                let cellLight: Float
                switch light {
                case .diffdir:
                    cellLight = PassFrame.clamp01Safe(PassFrame.luminance(cellDir[i]))
                case .shade:
                    cellLight = PassFrame.clamp01Safe(Shade.lum(normal: cellNormal[i], at: .zero, cam: passCam,
                                                                light: sunDir))
                }
                buf.lum[i] = cellLight
                var stroke: UInt8 = 0
                let m = cellMask[i]
                if m.x > look.stripeThreshold {
                    stroke = PassFrame.stripeGlyph(c, r, oid: buf.oid[i], cols: cols, rows: rows, buf: buf,
                                                   masks: cellMask)
                }
                let patch = Patch(buf, c, r, ids: ids)
                let rim = Shade.rim(patch, lum: cellLight, below: look.rimBelow)
                let cellLook = dotAt[i] ? dotLook : plainLook
                let (g, col) = cellLook.cell(lum: cellLight, base: cellAlbedo[i], mask: m, rim: rim, stroke: stroke)
                buf.glyph[i] = g
                buf.color[i] = V3(PassFrame.clamp01Safe(col.x), PassFrame.clamp01Safe(col.y),
                                  PassFrame.clamp01Safe(col.z))
            }
        }
    }

    @inline(__always) private func setEmpty(_ buf: CellBuffer, _ i: Int) {
        buf.depth[i] = .greatestFiniteMagnitude
        buf.mat[i] = Mat.empty
        buf.oid[i] = 0
        buf.lum[i] = 0
        buf.par[i] = .zero
        buf.glyph[i] = 0
        buf.color[i] = .zero
    }

    /// The glyph a mark runs in: the direction along the red band, the perpendicular of the red mask's gradient from
    /// neighbouring cells of the same part. Falls back to 0 (`ModelLook.stripeFallback`) where the band is flat.
    private static func stripeGlyph(_ c: Int, _ r: Int, oid: UInt16, cols: Int, rows: Int, buf: CellBuffer,
                                    masks: [V3]) -> UInt8 {
        @inline(__always) func red(_ cc: Int, _ rr: Int, _ here: Float) -> Float {
            guard cc >= 0, rr >= 0, cc < cols, rr < rows else { return here }
            let j = rr * cols + cc
            guard buf.mat[j] == Mat.creature, buf.oid[j] == oid else { return here }
            let v = masks[j].x
            return v.isFinite ? v : here
        }
        let here = masks[r * cols + c].x
        for radius in [1, 2] {
            let gx = red(c + radius, r, here) - red(c - radius, r, here)
            let gy = red(c, r + radius, here) - red(c, r - radius, here)
            if abs(gx) + abs(gy) > 1e-3 {
                let g = strokeGlyph(-gy, gx)
                if g != 0 { return g }
            }
        }
        return 0
    }

    // MARK: drawing into a canvas

    /// Fills a cell buffer of this grid and turns it into a `GlyphCanvas` the still renderer can paint, using the
    /// sky backdrop for background cells.
    public func canvas(cols: Int, rows: Int, cellAspect: Double, ramp: GlyphRamp = .ascii,
                       look: ModelLook = ModelLook(), light: PassLight = .shade) -> GlyphCanvas {
        let buf = CellBuffer(cols: cols, rows: rows)
        fill(buf, look: look, light: light)
        var canvas = GlyphCanvas(cols: cols, rows: rows, cellAspect: cellAspect, ramp: ramp.characters)
        let n = cols * rows
        for i in 0..<n {
            let g = buf.glyph[i]
            guard g >= 32 && g <= 126 else { continue }
            let c = buf.color[i]
            guard c.x.isFinite, c.y.isFinite, c.z.isFinite else { continue }
            let idx = canvas.glyphIndex(of: Character(UnicodeScalar(g)))
            guard idx > 0 else { continue }
            canvas.put(x: i % cols, y: i / cols, glyph: idx,
                       ink: Ink(r: clamp01(c.x), g: clamp01(c.y), b: clamp01(c.z)),
                       density: WildScene.inkWeight(g))
        }
        return canvas
    }
}
