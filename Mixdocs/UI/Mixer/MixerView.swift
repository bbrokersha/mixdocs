import SwiftUI

/// Content of the menu bar window.
struct MixerView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let theme = state.theme
        content(theme)
            .padding(12)
            .frame(width: 340)
            .environment(\.theme, theme)
            .font(theme.font(13))
            .foregroundStyle(theme.colors.primaryText)
            .tint(theme.colors.accent)
            .themedWindowBackground(theme)
            .preferredColorScheme(theme.colorScheme)
            .background {
                // ⌘, opens Settings while the mixer is open.
                Button("Settings") { MenuBarController.openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
                    .hidden()
            }
            .onAppear { state.isMixerVisible = true }
            .onDisappear { state.isMixerVisible = false }
    }

    @ViewBuilder
    private func content(_ theme: Theme) -> some View {
        let stack = VStack(spacing: 10) {
            if state.showMaster {
                MasterRow().themedSection(theme)
            }
            if !state.canProcess { PermissionView() }
            AppList().themedSection(theme, padding: 8)
            OutputDeviceBar().padding(.horizontal, 4)
        }
        switch theme.background {
        case .glass: GlassEffectContainer(spacing: 10) { stack }
        case .solid: stack
        }
    }
}

private struct AppList: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme

    private let rowHeight: CGFloat = 58
    private let maxVisibleRows = 6

    var body: some View {
        if state.apps.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "speaker.zzz")
                    .font(.system(size: 22))
                    .foregroundStyle(theme.colors.secondaryText)
                Text("No apps are playing audio")
                    .font(theme.font(12))
                    .foregroundStyle(theme.colors.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        } else {
            let rows = VStack(spacing: 2) {
                ForEach(state.apps) { app in
                    AppRow(app: app).padding(.horizontal, 4)
                }
            }
            if state.apps.count > maxVisibleRows {
                ScrollView { rows }
                    .scrollIndicators(.automatic)
                    .frame(height: rowHeight * CGFloat(maxVisibleRows))
            } else {
                rows
            }
        }
    }
}
