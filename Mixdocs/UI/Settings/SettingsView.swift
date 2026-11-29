import SwiftUI

struct SettingsView: View {
    enum Tab: Hashable { case general, shortcuts, themes, about }
    @State private var tab: Tab = {
        #if DEBUG
        // `-debugSettingsTab shortcuts` opens a specific tab (UI checks).
        switch UserDefaults.standard.string(forKey: "debugSettingsTab") {
        case "shortcuts": return .shortcuts
        case "themes": return .themes
        case "about": return .about
        default: return .general
        }
        #else
        return .general
        #endif
    }()

    var body: some View {
        TabView(selection: $tab) {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(Tab.general)
            HotkeysTab()
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
                .tag(Tab.shortcuts)
            ThemesTab()
                .tabItem { Label("Themes", systemImage: "paintpalette") }
                .tag(Tab.themes)
            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(Tab.about)
        }
        .frame(width: 460)
    }
}
