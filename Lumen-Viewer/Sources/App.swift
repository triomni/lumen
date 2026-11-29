import SwiftUI
import AppKit
import SceneKit

@main
struct LumenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = ViewerModel.shared

    init() {
        HeadlessRenderer.runIfRequested()
    }

    var body: some Scene {
        Window("Lumen", id: "main") {
            ContentView()
                .environmentObject(model)
        }
        .defaultSize(width: 1320, height: 840)
        .windowToolbarStyle(.unified)
        .commands { LumenCommands(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        MainActor.assumeIsolated { ViewerModel.shared.open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct LumenCommands: Commands {
    @ObservedObject var model: ViewerModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Öffnen …") { model.presentOpenPanel() }
                .keyboardShortcut("o")
            Menu("Zuletzt geöffnet") {
                ForEach(model.recentFiles, id: \.self) { url in
                    Button(url.lastPathComponent) { model.open(url) }
                }
                if !model.recentFiles.isEmpty {
                    Divider()
                    Button("Liste leeren") { model.clearRecents() }
                }
            }
            .disabled(model.recentFiles.isEmpty)
            Divider()
            Button("HDRI-Umgebung laden …") { model.presentHDRIPanel() }
        }
        CommandGroup(after: .saveItem) {
            Button("Schnappschuss sichern …") { model.saveSnapshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(ViewerModel.DisplayMode.allCases.enumerated()), id: \.element) { index, mode in
                Button(mode.title) { model.displayMode = mode }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
            Button("Ansicht zurücksetzen") { model.resetView() }
                .keyboardShortcut("0", modifiers: .command)
            Toggle("Drehteller", isOn: $model.turntable)
                .keyboardShortcut("t", modifiers: [.command, .option])
            Toggle("Raster", isOn: $model.showGrid)
                .keyboardShortcut("g", modifiers: [.command, .option])
            Toggle("Inspektor", isOn: $model.showInspector)
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
        }
    }
}

/// `Lumen --render <model> <out.png> [--env studio] [--mode clay] [--size 1600x1000]`
/// renders a model off-screen and exits – handy for testing loaders.
enum HeadlessRenderer {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render"), args.count > i + 2 else { return }
        MainActor.assumeIsolated {
            let model = ViewerModel.shared
            func option(_ name: String) -> String? {
                guard let k = args.firstIndex(of: name), args.count > k + 1 else { return nil }
                return args[k + 1]
            }
            if let env = option("--env"), let p = EnvironmentPreset(rawValue: env) { model.environment = p }
            if let mode = option("--mode"), let m = ViewerModel.DisplayMode(rawValue: mode) { model.displayMode = m }
            if let ev = option("--exposure"), let v = Double(ev) { model.exposure = v }
            var size = CGSize(width: 1600, height: 1000)
            if let s = option("--size") {
                let parts = s.split(separator: "x").compactMap { Double($0) }
                if parts.count == 2 { size = CGSize(width: parts[0], height: parts[1]) }
            }
            let input = URL(fileURLWithPath: args[i + 1])
            let output = URL(fileURLWithPath: args[i + 2])
            if args[i + 1] != "demo" {
                do {
                    let start = Date()
                    try model.openSynchronously(input)
                    let s = model.stats
                    print("OK \(input.lastPathComponent): format=\(model.formatName) vertices=\(s.vertices) polygons=\(s.polygons) meshes=\(s.meshes) materials=\(s.materials) textures=\(s.textures) animated=\(s.animated) size=\(model.dimensionText) zUp=\(model.zUp) time=\(String(format: "%.2f", Date().timeIntervalSince(start)))s")
                } catch {
                    print("FAIL \(input.lastPathComponent): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
                    exit(1)
                }
            }
            model.frameCamera()
            SCNTransaction.flush()
            if model.stats.animated {
                _ = model.renderImage(size: CGSize(width: 160, height: 100))
                model.refitAnimated()
                SCNTransaction.flush()
            }
            let image = model.renderImage(size: size)
            guard let data = ViewerModel.pngData(image) else { print("FAIL render"); exit(2) }
            try? data.write(to: output)
            exit(0)
        }
    }
}
