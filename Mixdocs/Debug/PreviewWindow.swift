#if DEBUG
import AppKit
import SwiftUI

/// `--preview-window` shows the mixer in a regular window (handy for screenshots / UI checks,
/// since a MenuBarExtra can't be opened programmatically).
@MainActor
enum PreviewWindow {
    private static var window: NSWindow?

    static func showIfRequested(state: AppState) {
        guard CommandLine.arguments.contains("--preview-window") else { return }
        if let i = CommandLine.arguments.firstIndex(of: "--theme"), i + 1 < CommandLine.arguments.count {
            state.themeID = CommandLine.arguments[i + 1]
        }
        let host = NSHostingController(rootView: MixerView().environment(state))
        let window = NSWindow(contentViewController: host)
        window.title = "Mixdocs Preview"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.setContentSize(host.view.fittingSize)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Self.window = window
        dumpStateIfRequested(state: state)

        // `--snapshot <png>`: render the window's content to a file after a short delay.
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                snapshot(to: path)
            }
        }
    }

    /// `--dump-state <json>`: records apps and VU levels, then drives the volume of the app named
    /// by `--drive <name>` through AppState (0.25, mute, 1.0) and records levels again.
    static func dumpStateIfRequested(state: AppState) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--dump-state"), i + 1 < args.count else { return }
        let path = args[i + 1]
        let driveName = args.firstIndex(of: "--drive").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        Task { @MainActor in
            var out: [String: Any] = ["permission": "\(state.permission.status)", "canProcess": state.canProcess]
            @MainActor func sample(_ label: String) async {
                var maxLevels: [String: Float] = [:]
                for _ in 0..<20 {
                    for app in state.apps { maxLevels[app.name] = max(maxLevels[app.name] ?? 0, app.level) }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                out[label] = state.apps.map { app in
                    "\(app.name) [\(app.id)] playing=\(app.isPlaying) vol=\(app.volume) muted=\(app.muted) peak=\(String(format: "%.3f", maxLevels[app.name] ?? 0)) target=\(app.target.bundleIDs)+\(app.target.processObjects)"
                }
            }
            try? await Task.sleep(for: .seconds(2))
            await sample("1_initial")
            out["monitorInitial"] = state.debugMonitor
            if args.contains("--wait-for-new") {
                // An external process starts playing meanwhile — tests dynamic detection.
                try? await Task.sleep(for: .seconds(4))
                await sample("1b_later")
                out["monitor"] = state.debugMonitor
                out["rawPlaying"] = ((try? CoreAudioSystem.processObjects()) ?? []).filter { $0.processIsRunningOutput }.map { "\($0.processBundleID)/\($0.processPID)" }
            }
            if let driveName, let app = state.apps.first(where: { $0.name == driveName }) {
                state.setVolume(app, 0.25); try? await Task.sleep(for: .milliseconds(500)); await sample("2_vol25")
                state.toggleMute(app); try? await Task.sleep(for: .milliseconds(500)); await sample("3_muted")
                state.toggleMute(app); state.setVolume(app, 1); try? await Task.sleep(for: .milliseconds(500)); await sample("4_back100")
            }
            let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
            FileManager.default.createFile(atPath: path, contents: data)
            NSApp.terminate(nil)
        }
    }

    static func snapshot(to path: String) {
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
