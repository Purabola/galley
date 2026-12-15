// Galley V2 import: the glTF 2.0 binary container. Splits a `.glb` file into its JSON chunk and its binary buffer.
// Every malformed input throws AssetError with a message naming what is wrong; nothing here traps.
import Foundation

/// Reads a glTF 2.0 binary file into its JSON chunk and its binary buffer.
public enum GLB {
    /// "glTF" in little-endian bytes.
    static let magic: UInt32 = 0x4654_6C67
    /// "JSON"
    static let jsonChunk: UInt32 = 0x4E4F_534A
    /// "BIN\0"
    static let binChunk: UInt32 = 0x004E_4942

    public static func load(_ url: URL) throws -> (json: [String: Any], bin: Data) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AssetError.file("cannot read '\(url.lastPathComponent)': \(error.localizedDescription)")
        }
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else {
            throw AssetError.format("'\(url.lastPathComponent)' is too short for a GLB header (\(bytes.count) bytes)")
        }
        let fileMagic = readU32(bytes, 0)
        guard fileMagic == magic else {
            let shown = String(bytes: bytes[0..<min(4, bytes.count)], encoding: .ascii) ?? "?"
            throw AssetError.format("'\(url.lastPathComponent)' has a bad magic '\(shown)', not a GLB file")
        }
        let version = readU32(bytes, 4)
        guard version == 2 else {
            throw AssetError.format("'\(url.lastPathComponent)' is GLB version \(version); only glTF 2.0 is supported")
        }
        let declared = Int(readU32(bytes, 8))
        guard declared >= 12 else {
            throw AssetError.format("'\(url.lastPathComponent)' declares a GLB length of \(declared) bytes, smaller than its header")
        }
        guard declared <= bytes.count else {
            throw AssetError.format("'\(url.lastPathComponent)' is truncated: GLB length is \(declared) bytes but the file has \(bytes.count)")
        }

        var offset = 12
        var jsonBytes: [UInt8]? = nil
        var bin = Data()
        var first = true
        while offset < declared {
            guard declared - offset >= 8 else {
                throw AssetError.format("'\(url.lastPathComponent)' is truncated: partial chunk header at byte \(offset)")
            }
            let chunkLength = Int(readU32(bytes, offset))
            let chunkType = readU32(bytes, offset + 4)
            let payloadStart = offset + 8
            guard chunkLength <= declared - payloadStart else {
                throw AssetError.format("'\(url.lastPathComponent)' is truncated: chunk at byte \(offset) claims \(chunkLength) bytes, past the \(declared)-byte file")
            }
            if first {
                guard chunkType == jsonChunk else {
                    throw AssetError.format("'\(url.lastPathComponent)': the first GLB chunk is not JSON")
                }
                first = false
            }
            if chunkType == jsonChunk && jsonBytes == nil {
                jsonBytes = Array(bytes[payloadStart..<(payloadStart + chunkLength)])
            } else if chunkType == binChunk && bin.isEmpty {
                bin = Data(bytes[payloadStart..<(payloadStart + chunkLength)])
            }
            offset = payloadStart + chunkLength
        }
        guard let jsonData = jsonBytes else {
            throw AssetError.format("'\(url.lastPathComponent)' has no JSON chunk")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: Data(jsonData), options: [])
        } catch {
            throw AssetError.format("'\(url.lastPathComponent)' has invalid JSON: \(error.localizedDescription)")
        }
        guard let json = parsed as? [String: Any] else {
            throw AssetError.format("'\(url.lastPathComponent)': the glTF JSON root is not an object")
        }
        return (json, bin)
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }
}
