import MenuBarExtraAccess
import SwiftUI

@main
struct MixdocsApp: App {
    @State private var state: AppState

    init() {
        var selfTesting = false
        #if DEBUG
        TonePlayer.runIfRequested() // helper process for the routing self-test; never returns
        selfTesting = SelfTest.runIfRequested() || RoutingSelfTest.runIfRequested()
        #endif
        FontRegistry.registerBundledFonts()
        let state = AppState(passive: selfTesting)
        _state = State(initialValue: state)
        MenuBarController.state = state
        Hotkeys.register()
        #if DEBUG
        Task { @MainActor in
            PreviewWindow.showIfRequested(state: state)
            UITestHooks.runIfRequested()
        }
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MixerView()
                .environment(state)
        } label: {
            Image(systemName: "slider.vertical.3")
        }
        .menuBarExtraAccess(isPresented: Binding(
            get: { state.isMixerPresented },
            set: { state.isMixerPresented = $0 }
        ))
        .menuBarExtraStyle(.window)

        // Hidden helper window that can open Settings on request (hotkey / gear button).
        Window("Mixdocs Helper", id: "settings-opener") {
            SettingsOpener()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .environment(state)
        }
    }
}
