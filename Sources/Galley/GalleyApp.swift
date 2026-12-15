import SwiftUI
import AppKit
import ImageIO
import AsciiCore

@main
struct GalleyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some SwiftUI.Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 980, minHeight: 640)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Install Screen Saver…") { Actions.installSaverAndReport() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }
    }
}

func findSurface(in view: NSView) -> AsciiSceneView? {
    if let surface = view as? AsciiSceneView { return surface }
    for sub in view.subviews {
        if let found = findSurface(in: sub) { return found }
    }
    return nil
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApp.windows {
                window.isMovableByWindowBackground = true
            }
        }

        if let index = CommandLine.arguments.firstIndex(of: "--capture-ui"),
           index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let window = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first,
                   let view = window.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)

                    let scale = CGFloat(rep.pixelsWide) / max(1, view.bounds.width)
                    let size = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                    let ctx = CGContext(
                        data: nil, width: rep.pixelsWide, height: rep.pixelsHigh,
                        bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    )
                    ctx?.draw(rep.cgImage!, in: CGRect(origin: .zero, size: size))

                    if let plateView = findSurface(in: view),
                       let shot = plateView.liveSnapshot() {
                        let r = plateView.convert(plateView.bounds, to: view)
                        let rect = CGRect(
                            x: r.minX * scale,
                            y: (view.bounds.height - r.maxY) * scale,
                            width: r.width * scale,
                            height: r.height * scale
                        )
                        ctx?.draw(shot, in: rect)
                    }

                    if let out = ctx?.makeImage(),
                       let dest = CGImageDestinationCreateWithURL(
                            URL(fileURLWithPath: path) as CFURL,
                            "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(dest, out, nil)
                        CGImageDestinationFinalize(dest)
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

// MARK: - Palette

enum Ink {
    static let ground = Color(red: 0.027, green: 0.039, blue: 0.059)      // #070A0F
    static let panel = Color(red: 0.055, green: 0.071, blue: 0.094)      // #0E1218
    static let raised = Color(red: 0.078, green: 0.094, blue: 0.118)     // #14181E
    static let hairline = Color(red: 0.110, green: 0.133, blue: 0.169)   // #1C222B
    static let text = Color(red: 0.929, green: 0.910, blue: 0.871)       // #EDE8DE
    static let muted = Color(red: 0.604, green: 0.576, blue: 0.518)      // #9A9384
    static let amber = Color(red: 0.878, green: 0.439, blue: 0.227)      // #E0703A
    static let amberDim = Color(red: 0.482, green: 0.243, blue: 0.133)
}

func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
}

// MARK: - Model

final class GalleyModel: ObservableObject {
    @Published var settings: LiveSettings {
        didSet {
            guard settings != oldValue else { return }
            scheduleSave()
        }
    }
    @Published var hoveredScene: String?

    let scenes = PlateCatalog.all

    private enum WildKindCache {
        case v1
        case v2(SceneKind)
    }
    private var kindCache: [String: WildKindCache] = [:]
    private var saveTimer: Timer?
    private var lastSaveAt: TimeInterval = 0
    private var dirty = false
    private var terminateObserver: NSObjectProtocol?
    /// Sliders change settings many times a second; saves go out at most four times a second.
    private let saveInterval: TimeInterval = 0.25

    init() {
        settings = LiveSettings.load()
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.flushSave()
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    /// The scene kind of a V2 plate, or nil when the plate is a V1 scene.
    func wildKind(for sceneID: String) -> SceneKind? {
        if let cached = kindCache[sceneID] {
            switch cached {
            case .v1: return nil
            case .v2(let kind): return kind
            }
        }
        let entry: WildKindCache
        if let info = PlateCatalog.named(sceneID),
           let wild = info.make(0) as? WildPlateProtocol {
            entry = .v2(wild.scene.kind)
        } else {
            entry = .v1
        }
        kindCache[sceneID] = entry
        switch entry {
        case .v1: return nil
        case .v2(let kind): return kind
        }
    }

    /// Writes settings at once when the last save is old enough, otherwise once more
    /// when the interval has passed, so dragging a slider saves at most four times a second.
    private func scheduleSave() {
        dirty = true
        let elapsed = ProcessInfo.processInfo.systemUptime - lastSaveAt
        if elapsed >= saveInterval {
            commitSave()
        } else if saveTimer == nil {
            let timer = Timer(timeInterval: saveInterval - elapsed, repeats: false) { [weak self] _ in
                self?.saveTimer = nil
                self?.commitSave()
            }
            RunLoop.main.add(timer, forMode: .common)
            saveTimer = timer
        }
    }

    private func commitSave() {
        guard dirty else { return }
        dirty = false
        lastSaveAt = ProcessInfo.processInfo.systemUptime
        settings.save()
        DistributedNotificationCenter.default().postNotificationName(
            LiveSettings.changedNotification, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    private func flushSave() {
        saveTimer?.invalidate()
        saveTimer = nil
        commitSave()
    }

    var currentSceneTitle: String {
        PlateCatalog.named(settings.sceneID)?.title ?? "Reef"
    }

    var currentSceneSubtitle: String {
        PlateCatalog.named(settings.sceneID)?.subtitle ?? ""
    }

    func select(_ id: String) {
        settings.sceneID = id
    }
}

// MARK: - Root

struct ContentView: View {
    @StateObject private var model = GalleyModel()

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: 238)
            Rectangle().fill(Ink.hairline).frame(width: 1)
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let margin: CGFloat = 22
                    let aspect: CGFloat = 16.0 / 10.0
                    let availableW = max(80, geo.size.width - margin * 2)
                    let availableH = max(60, geo.size.height - margin * 2)
                    let w = min(availableW, availableH * aspect)
                    let h = w / aspect
                    PlateView(settings: model.settings)
                        .frame(width: w, height: h)
                        .overlay(Rectangle().stroke(Ink.hairline, lineWidth: 1))
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                StatusBar(model: model)
            }
            Rectangle().fill(Ink.hairline).frame(width: 1)
            Inspector(model: model)
                .frame(width: 286)
        }
        .background(Ink.ground)
        .foregroundStyle(Ink.text)
    }
}

struct Sidebar: View {
    @ObservedObject var model: GalleyModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("GALLEY")
                    .font(mono(13, .medium))
                    .tracking(4)
                    .foregroundStyle(Ink.text)
                Text("ASCII plates for the desktop")
                    .font(mono(10))
                    .foregroundStyle(Ink.muted)
            }
            .padding(.horizontal, 20)
            .padding(.top, 44)
            .padding(.bottom, 24)

            Rectangle().fill(Ink.hairline).frame(height: 1)

            VStack(spacing: 0) {
                ForEach(Array(model.scenes.enumerated()), id: \.element.id) { index, type in
                    SceneRow(
                        index: index + 1,
                        title: type.title,
                        subtitle: type.subtitle,
                        selected: model.settings.sceneID == type.id
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { model.select(type.id) }
                    .onHover { inside in
                        model.hoveredScene = inside ? type.id : nil
                    }
                }
            }
            .padding(.top, 8)

            Spacer()

            VStack(alignment: .leading, spacing: 8) {
                Rectangle().fill(Ink.hairline).frame(height: 1)
                Text("SEED 0412")
                    .font(mono(9))
                    .tracking(1.4)
                    .foregroundStyle(Ink.muted.opacity(0.7))
                    .padding(.top, 12)
                Text("Every plate is drawn, not filmed.")
                    .font(mono(9))
                    .foregroundStyle(Ink.muted.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(Ink.panel)
    }
}

struct SceneRow: View {
    let index: Int
    let title: String
    let subtitle: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(selected ? Ink.amber : Color.clear)
                .frame(width: 2)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(String(format: "%02d", index))
                    .font(mono(10))
                    .foregroundStyle(selected ? Ink.amber : Ink.muted.opacity(0.6))
                    .frame(width: 18, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(mono(13, selected ? .medium : .regular))
                        .foregroundStyle(selected ? Ink.text : Ink.text.opacity(0.82))
                    Text(subtitle)
                        .font(mono(9))
                        .foregroundStyle(Ink.muted.opacity(0.75))
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(height: 58)
        .background(selected ? Ink.raised : Color.clear)
    }
}

struct PlateView: NSViewRepresentable {
    let settings: LiveSettings

    func makeNSView(context: Context) -> AsciiSceneView {
        let info = PlateCatalog.named(settings.sceneID) ?? PlateCatalog.fallback
        let plate = info.make(0x5EED_0001)
        let view = AsciiSceneView(frame: .zero, plate: plate, settings: settings)
        view.layer?.cornerRadius = 0
        return view
    }

    func updateNSView(_ nsView: AsciiSceneView, context: Context) {
        nsView.apply(settings: settings)
    }
}

struct StatusBar: View {
    @ObservedObject var model: GalleyModel

    var body: some View {
        HStack(spacing: 18) {
            Text(model.currentSceneTitle.uppercased())
                .font(mono(10, .medium))
                .tracking(1.6)
                .foregroundStyle(Ink.text.opacity(0.8))
            Text(model.currentSceneSubtitle.uppercased())
                .font(mono(10))
                .foregroundStyle(Ink.muted)
            Spacer()
            Circle()
                .fill(Ink.amber)
                .frame(width: 5, height: 5)
            Text("LIVE")
                .font(mono(9, .medium))
                .tracking(2)
                .foregroundStyle(Ink.muted)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Ink.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(Ink.hairline).frame(height: 1)
        }
    }
}

struct Inspector: View {
    @ObservedObject var model: GalleyModel

    /// The slider runs fine-to-the-right, the opposite of cell height.
    private var detailBinding: Binding<Double> {
        let r = LiveSettings.cellRange
        return Binding(
            get: { r.upperBound + r.lowerBound - model.settings.cellPoints },
            set: { model.settings.cellPoints = r.upperBound + r.lowerBound - $0 }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let info = PlateCatalog.named(model.settings.sceneID),
                   let kind = model.wildKind(for: info.id) {
                    WildOptionsView(model: model, sceneID: info.id, kind: kind)
                }

                SectionHead("TYPE")
                FieldRow("Detail", value: "\(Int(model.settings.cellPoints)) pt glyphs") {
                    // Right = finer: smaller glyph cells, so more of them fit.
                    Slider(value: detailBinding, in: LiveSettings.cellRange, step: 1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("Coarse").font(mono(9)).foregroundStyle(Ink.muted)
                    } maximumValueLabel: {
                        Text("Fine").font(mono(9)).foregroundStyle(Ink.muted)
                    }
                    .tint(Ink.amber)
                }

                SectionHead("LIGHT")
                FieldRow("Glow", value: String(format: "%.2f", model.settings.glow)) {
                    Slider(value: $model.settings.glow, in: 0...2.5)
                        .tint(Ink.amber)
                }
                FieldRow("Motion", value: String(format: "%.1f×", model.settings.speed)) {
                    Slider(value: $model.settings.speed, in: 0.2...3)
                        .tint(Ink.amber)
                }

                SectionHead("SYSTEM")
                VStack(alignment: .leading, spacing: 10) {
                    Text("Screen saver")
                        .font(mono(10))
                        .foregroundStyle(Ink.muted)
                    Button {
                        Actions.installSaverAndReport()
                    } label: {
                        Text("Install screen saver")
                            .font(mono(11, .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Ink.amber)
                            .foregroundStyle(Ink.ground)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Actions.startWallpaperAgent()
                    } label: {
                        Text("Run as wallpaper")
                            .font(mono(11))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.clear)
                            .foregroundStyle(Ink.text)
                            .overlay(Rectangle().stroke(Ink.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        Actions.exportStillAndSet()
                    } label: {
                        Text("Freeze frame as wallpaper")
                            .font(mono(10))
                            .foregroundStyle(Ink.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)

                Spacer(minLength: 40)
            }
        }
        .background(Ink.panel)
    }
}

struct SectionHead: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Ink.hairline).frame(height: 1)
            Text(title)
                .font(mono(9, .medium))
                .tracking(2.2)
                .foregroundStyle(Ink.muted)
                .padding(.top, 18)
                .padding(.bottom, 14)
                .padding(.horizontal, 20)
        }
    }
}

struct FieldRow<Content: View>: View {
    let label: String
    let value: String?
    @ViewBuilder var content: Content

    init(_ label: String, value: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.value = value
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .font(mono(10))
                    .foregroundStyle(Ink.text.opacity(0.72))
                Spacer()
                if let value {
                    Text(value)
                        .font(mono(10))
                        .foregroundStyle(Ink.muted)
                }
            }
            content
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
    }
}
