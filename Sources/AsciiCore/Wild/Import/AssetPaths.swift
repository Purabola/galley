// Galley V2 import: where asset files are looked for. A packaged build (Galley.app, its GalleyAgent, Galley.saver)
// carries `assets/export/...` in its bundle's `Contents/Resources`; command-line tools and `swift run` fall back to
// the repository the sources were compiled from.
import Foundation

private final class AssetBundleMarker {}

enum AssetPaths {
    /// Roots that may hold `assets/export/...` (and, in the repository only, `Tests/Fixtures/...`), most specific first:
    /// the bundle that holds this code (the .saver when hosted by the screen saver engine, else the app), the main
    /// bundle, `../Resources` next to the running executable (GalleyAgent sits in `Galley.app/Contents/MacOS`), and
    /// last the repository root from this file's compile-time path.
    static let roots: [URL] = {
        var out: [URL] = []
        func add(_ url: URL?) {
            guard let url = url?.standardizedFileURL, !out.contains(url) else { return }
            out.append(url)
        }
        add(Bundle(for: AssetBundleMarker.self).resourceURL)
        add(Bundle.main.resourceURL)
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            add(exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources"))
        }
        add(repoRoot)
        return out
    }()

    /// The repository root, from this file's place in it (`Sources/AsciiCore/Wild/Import/AssetPaths.swift`).
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Import
            .deletingLastPathComponent() // Wild
            .deletingLastPathComponent() // AsciiCore
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repository root
    }

    /// The first existing file among `relativePaths`, tried in order under each root in turn.
    static func find(_ relativePaths: [String]) -> URL? {
        let fm = FileManager.default
        for root in roots {
            for rel in relativePaths {
                let url = root.appendingPathComponent(rel)
                if fm.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}
