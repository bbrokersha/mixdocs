#if DEBUG
import AppKit

/// `--ui-test <json>`: exercises mixer toggling and Settings opening, records window state.
@MainActor
enum UITestHooks {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--ui-test"), i + 1 < args.count else { return }
        let path = args[i + 1]
        Task { @MainActor in
            var log: [String] = []
            @MainActor func snap(_ label: String) {
                let settings = NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true }
                log.append("\(label): mixerWindow=\(NSApp.windows.contains { $0.className.contains("MenuBarExtra") && $0.isVisible }) mixerOpen=\(MenuBarController.isMixerOpen) settingsVisible=\(settings?.isVisible ?? false) settingsKey=\(settings?.isKeyWindow ?? false) policy=\(NSApp.activationPolicy().rawValue)")
            }
            try? await Task.sleep(for: .seconds(1.5))
            log.append("windows: " + NSApp.windows.map { "\($0.className)#\($0.identifier?.rawValue ?? "-") visible=\($0.isVisible)" }.joined(separator: ", "))
            snap("start")
            MenuBarController.toggleMixer(); try? await Task.sleep(for: .seconds(1)); snap("after toggle 1")
 log.append("windows after toggle: " + NSApp.windows.map { "\($0.className) visible=\($0.isVisible)" }.joined(separator: ", "))
            MenuBarController.toggleMixer(); try? await Task.sleep(for: .seconds(1)); snap("after toggle 2")
            MenuBarController.toggleMixer(); try? await Task.sleep(for: .seconds(1)); snap("mixer reopened")
            // ⌘, inside the open mixer window.
            if let mixer = NSApp.windows.first(where: { $0.className.contains("MenuBarExtraWindow") }),
               let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: mixer.windowNumber, context: nil, characters: ",", charactersIgnoringModifiers: ",",
                                        isARepeat: false, keyCode: 43) {
                log.append("cmd-comma handled=\(mixer.performKeyEquivalent(with: e))")
            }
            try? await Task.sleep(for: .seconds(1.5)); snap("after cmd-comma")
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("Settings") == true }), let v = w.contentView?.superview ?? w.contentView,
               let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".settings.png"))
            }
            NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true }?.performClose(nil)
            try? await Task.sleep(for: .seconds(0.5))
            MenuBarController.openSettings(); try? await Task.sleep(for: .seconds(1.5)); snap("after openSettings (hotkey path)")
            NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true }?.performClose(nil)
            try? await Task.sleep(for: .seconds(0.5)); snap("after closing settings")
            FileManager.default.createFile(atPath: path, contents: log.joined(separator: "\n").data(using: .utf8))
            NSApp.terminate(nil)
        }
    }
}
#endif
