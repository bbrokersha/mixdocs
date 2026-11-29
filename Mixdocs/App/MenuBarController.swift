import AppKit
import SwiftUI

extension Notification.Name {
    static let mixdocsOpenSettings = Notification.Name("io.github.bbrokersha.mixdocs.openSettings")
}

/// Bridges things SwiftUI's `MenuBarExtra` / `Settings` scenes don't expose:
/// toggling the menu bar window from a global hotkey, and opening Settings from a hotkey in an
/// agent (LSUIElement) app.
@MainActor
enum MenuBarController {
    /// Set at launch; presentation of the MenuBarExtra window is bound to
    /// `AppState.isMixerPresented` through MenuBarExtraAccess (works on macOS 26 and 27+).
    static weak var state: AppState?

    static var isMixerOpen: Bool { state?.isMixerPresented == true }

    static func toggleMixer() {
        guard let state else { return }
        if !state.isMixerPresented { NSApp.activate() }
        state.isMixerPresented.toggle()
    }

    static func closeMixer() {
        state?.isMixerPresented = false
    }

    static func openSettings() {
        closeMixer()
        NotificationCenter.default.post(name: .mixdocsOpenSettings, object: nil)
    }

    // MARK: - Settings window activation

    private static var settingsCloseObserver: NSObjectProtocol?

    /// Agent apps can't bring windows to the front reliably; temporarily become a regular app
    /// while Settings is open, then drop back to accessory (no Dock icon) when it closes.
    static func prepareForSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    static func settingsDidOpen() {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("Settings") == true }) else { return }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if let settingsCloseObserver { NotificationCenter.default.removeObserver(settingsCloseObserver) }
        settingsCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            Task { @MainActor in
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

/// Invisible view living in a hidden window for the app's lifetime. It owns the
/// `openSettings` environment action, which is the only supported way to open a `Settings`
/// scene on macOS 14+.
struct SettingsOpener: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .background(HiddenWindowConfigurator())
            .onReceive(NotificationCenter.default.publisher(for: .mixdocsOpenSettings)) { _ in
                MenuBarController.prepareForSettings()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    openSettings()
                    try? await Task.sleep(for: .milliseconds(80))
                    MenuBarController.settingsDidOpen()
                }
            }
    }
}

/// Makes the hosting window fully invisible and non-interactive.
private struct HiddenWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.styleMask = [.borderless]
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.isExcludedFromWindowsMenu = true
            window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces, .stationary]
            window.setFrame(NSRect(x: -10_000, y: -10_000, width: 1, height: 1), display: false)
            window.level = .init(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
